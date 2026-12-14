require 'rails_helper'

RSpec.describe 'Evolution GO Calls API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:channel) do
    create(
      :channel_whatsapp,
      account: account,
      provider: 'evolution_go',
      provider_config: { 'instance_token' => 'instance-token', 'instance_id' => 'instance-id', 'connected' => true },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end
  let(:inbox) { channel.inbox }
  let(:contact) { create(:contact, account: account, phone_number: '+5527999990000') }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5527999990000') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox) }
  let(:base_url) { "/api/v1/accounts/#{account.id}/evolution_go_calls" }

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    create(:inbox_member, user: agent, inbox: inbox)
  end

  def create_call(status: 'ringing', started_at: nil)
    call = create(:call, account: account, inbox: inbox, conversation: conversation, contact: contact, provider: :evolution_go,
                         direction: :outgoing, status: status, provider_call_id: 'CALL1', accepted_by_agent_id: agent.id,
                         started_at: started_at)
    call.update!(message_id: Voice::CallMessageBuilder.new(call).perform!.id)
    call
  end

  describe 'POST /evolution_go_calls/initiate' do
    let!(:dial) do
      stub_request(:post, 'https://evogo.test/call/dial')
        .with(body: { number: '5527999990000@s.whatsapp.net' }.to_json)
        .to_return(status: 200, body: { message: 'success', callId: 'CALL1', state: 'calling' }.to_json)
    end

    it 'dials the contact and records a ringing outgoing call with its message' do
      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(dial).to have_been_requested
      call = account.calls.evolution_go.find_by!(provider_call_id: 'CALL1')
      expect(call).to have_attributes(direction: 'outgoing', status: 'ringing', accepted_by_agent_id: agent.id)
      expect(call.message).to have_attributes(content_type: 'voice_call', message_type: 'outgoing')
      expect(call.message.content_attributes.dig('data', 'call_source')).to eq('evolution_go')
    end

    it 'returns a signed stream URL that does not carry the instance token' do
      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      body = response.parsed_body
      expect(body).to include('call_id' => 'CALL1', 'provider' => 'evolution_go', 'conversation_id' => conversation.display_id)
      expect(body['stream_url']).to start_with('wss://evogo.test/call/stream/CALL1?streamToken=')
      expect(body['stream_url']).not_to include('instance-token')
    end

    it 'assigns an unassigned conversation to the calling agent' do
      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      expect(conversation.reload.assignee).to eq(agent)
    end

    it 'starts watching the call' do
      expect do
        post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token
      end.to have_enqueued_job(Voice::EvolutionGoCallWatchdogJob)
    end

    it 'refuses an inbox whose WhatsApp is not connected' do
      channel.update!(provider_config: channel.provider_config.merge('connected' => false))

      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('errors.whatsapp.evolution_go.calls.not_connected'))
      expect(dial).not_to have_been_requested
    end

    it 'refuses a group conversation' do
      contact_inbox.update!(source_id: '120363000000000000@g.us')

      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('errors.whatsapp.evolution_go.calls.group_not_supported'))
    end

    it 'explains a dial refused because VoIP is off on the EvoGO server, and records nothing' do
      stub_request(:post, 'https://evogo.test/call/dial').to_return(status: 501, body: { error: 'voip off' }.to_json)

      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('errors.whatsapp.evolution_go.calls.voip_disabled'))
      expect(account.calls.count).to eq(0)
    end

    it 'refuses an agent without access to the conversation' do
      outsider = create(:user, account: account, role: :agent)

      post "#{base_url}/initiate", params: { conversation_id: conversation.display_id }, headers: outsider.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
      expect(dial).not_to have_been_requested
    end
  end

  describe 'POST /evolution_go_calls/:id/answered' do
    it 'marks the call in progress on the call, its message and its conversation' do
      call = create_call

      post "#{base_url}/#{call.id}/answered", headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(call.reload).to have_attributes(status: 'in_progress', started_at: be_present)
      expect(call.message.reload.content_attributes.dig('data', 'status')).to eq('in-progress')
      expect(conversation.reload.additional_attributes['call_status']).to eq('in-progress')
    end

    it 'leaves an ended call as it is' do
      call = create_call(status: 'completed')

      post "#{base_url}/#{call.id}/answered", headers: agent.create_new_auth_token

      expect(call.reload.status).to eq('completed')
    end
  end

  describe 'POST /evolution_go_calls/:id/heartbeat' do
    it 'records that the browser still holds the call' do
      call = create_call(status: 'in_progress', started_at: 10.minutes.ago)
      call.update!(updated_at: 10.minutes.ago)

      post "#{base_url}/#{call.id}/heartbeat", headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(call.reload.updated_at).to be_within(5.seconds).of(Time.current)
      expect(call.status).to eq('in_progress')
    end

    it 'leaves an ended call as it is' do
      call = create_call(status: 'completed')
      call.update!(updated_at: 10.minutes.ago)

      post "#{base_url}/#{call.id}/heartbeat", headers: agent.create_new_auth_token

      expect(call.reload.updated_at).to be < 9.minutes.ago
    end

    it 'refuses an agent without access to the conversation' do
      call = create_call(status: 'in_progress', started_at: 1.minute.ago)
      outsider = create(:user, account: account, role: :agent)

      post "#{base_url}/#{call.id}/heartbeat", headers: outsider.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /evolution_go_calls/:id/terminate' do
    let!(:hangup) { stub_request(:post, 'https://evogo.test/call/hangup').to_return(status: 200, body: '{}') }

    it 'hangs up an answered call on EvoGO and completes it with its duration' do
      call = create_call(status: 'in_progress', started_at: 42.seconds.ago)

      post "#{base_url}/#{call.id}/terminate", params: { end_reason: 'agent_hangup' }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(hangup.with(body: { callId: 'CALL1' }.to_json)).to have_been_requested
      expect(call.reload).to have_attributes(status: 'completed', end_reason: 'agent_hangup')
      expect(call.duration_seconds).to be_between(42, 44)
      expect(call.message.reload.content_attributes.dig('data', 'status')).to eq('completed')
    end

    it 'records a call that ended on the WhatsApp side before pickup as unanswered, without a hangup' do
      call = create_call

      post "#{base_url}/#{call.id}/terminate", params: { end_reason: 'remote_end' }, headers: agent.create_new_auth_token

      expect(hangup).not_to have_been_requested
      expect(call.reload).to have_attributes(status: 'no_answer', end_reason: 'remote_end')
    end

    it 'hangs up when the audio stream dropped, so the contact does not keep ringing' do
      call = create_call

      post "#{base_url}/#{call.id}/terminate", params: { end_reason: 'stream_closed' }, headers: agent.create_new_auth_token

      expect(hangup).to have_been_requested
      expect(call.reload.status).to eq('no_answer')
    end

    it 'broadcasts the end to the account' do
      call = create_call(status: 'in_progress', started_at: 5.seconds.ago)
      allow(ActionCable.server).to receive(:broadcast)

      post "#{base_url}/#{call.id}/terminate", headers: agent.create_new_auth_token

      expect(ActionCable.server).to have_received(:broadcast).with(
        "account_#{account.id}",
        hash_including(event: 'voice_call.ended', data: hash_including(id: call.id, provider: 'evolution_go', status: 'completed'))
      )
    end

    it 'does not end an already ended call twice' do
      call = create_call(status: 'completed')

      post "#{base_url}/#{call.id}/terminate", headers: agent.create_new_auth_token

      expect(hangup).not_to have_been_requested
      expect(call.reload.status).to eq('completed')
    end

    it 'refuses an end reason the browser cannot report' do
      call = create_call

      post "#{base_url}/#{call.id}/terminate", params: { end_reason: 'call_lost' }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(call.reload.status).to eq('ringing')
    end
  end

  describe 'a received call' do
    let(:other_agent) { create(:user, account: account, role: :agent) }
    let(:incoming_call) do
      call = create(:call, account: account, inbox: inbox, conversation: conversation, contact: contact, provider: :evolution_go,
                           direction: :incoming, status: 'ringing', provider_call_id: 'CALL1',
                           meta: { 'call_creator' => '5527999990000@s.whatsapp.net' })
      call.update!(message_id: Voice::CallMessageBuilder.new(call).perform!.id)
      call
    end

    before { create(:inbox_member, user: other_agent, inbox: inbox) }

    describe 'POST /evolution_go_calls/:id/accept' do
      it 'takes the call for the agent and returns its stream, without answering it yet' do
        answer = stub_request(:post, 'https://evogo.test/call/answer')

        post "#{base_url}/#{incoming_call.id}/accept", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['stream_url']).to start_with('wss://evogo.test/call/stream/CALL1?streamToken=')
        expect(incoming_call.reload).to have_attributes(status: 'ringing', accepted_by_agent_id: agent.id)
        expect(answer).not_to have_been_requested
      end

      it 'stops the call ringing for the other agents' do
        allow(ActionCable.server).to receive(:broadcast)

        post "#{base_url}/#{incoming_call.id}/accept", headers: agent.create_new_auth_token

        expect(ActionCable.server).to have_received(:broadcast).with(
          "account_#{account.id}",
          hash_including(event: 'voice_call.accepted', data: hash_including(id: incoming_call.id, accepted_by_agent_id: agent.id))
        )
      end

      it 'refuses a second agent with a conflict' do
        post "#{base_url}/#{incoming_call.id}/accept", headers: agent.create_new_auth_token

        post "#{base_url}/#{incoming_call.id}/accept", headers: other_agent.create_new_auth_token

        expect(response).to have_http_status(:conflict)
        expect(incoming_call.reload.accepted_by_agent_id).to eq(agent.id)
      end

      it 'refuses a call that already ended with a conflict' do
        incoming_call.update!(status: 'no_answer')

        post "#{base_url}/#{incoming_call.id}/accept", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:conflict)
      end

      it 'refuses an outbound call' do
        post "#{base_url}/#{create_call.id}/accept", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    describe 'POST /evolution_go_calls/:id/answered' do
      it 'answers the taken call on EvoGO and starts it' do
        answer = stub_request(:post, 'https://evogo.test/call/answer')
                 .with(body: { callId: 'CALL1' }.to_json).to_return(status: 200, body: '{}')
        incoming_call.update!(accepted_by_agent_id: agent.id)

        post "#{base_url}/#{incoming_call.id}/answered", headers: agent.create_new_auth_token

        expect(answer).to have_been_requested
        expect(incoming_call.reload).to have_attributes(status: 'in_progress', started_at: be_present)
      end

      it 'refuses an agent who did not take the call' do
        answer = stub_request(:post, 'https://evogo.test/call/answer')
        incoming_call.update!(accepted_by_agent_id: agent.id)

        post "#{base_url}/#{incoming_call.id}/answered", headers: other_agent.create_new_auth_token

        expect(response).to have_http_status(:conflict)
        expect(answer).not_to have_been_requested
      end

      it 'refuses to answer a call nobody took, without blaming another agent' do
        answer = stub_request(:post, 'https://evogo.test/call/answer')

        post "#{base_url}/#{incoming_call.id}/answered", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to eq(I18n.t('errors.whatsapp.evolution_go.calls.not_claimed'))
        expect(answer).not_to have_been_requested
        expect(incoming_call.reload.status).to eq('ringing')
      end

      it 'says so when EvoGO cannot answer, leaving the call ringing' do
        stub_request(:post, 'https://evogo.test/call/answer').to_return(status: 404, body: '{}')
        incoming_call.update!(accepted_by_agent_id: agent.id)

        post "#{base_url}/#{incoming_call.id}/answered", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to eq(I18n.t('errors.whatsapp.evolution_go.calls.answer_failed'))
        expect(incoming_call.reload.status).to eq('ringing')
      end
    end

    describe 'POST /evolution_go_calls/:id/reject' do
      it 'declines the call on EvoGO and records it as declined by the agent' do
        reject = stub_request(:post, 'https://evogo.test/call/reject')
                 .with(body: { callId: 'CALL1', callCreator: '5527999990000@s.whatsapp.net' }.to_json)
                 .to_return(status: 200, body: '{}')

        post "#{base_url}/#{incoming_call.id}/reject", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:ok)
        expect(reject).to have_been_requested
        expect(incoming_call.reload).to have_attributes(status: 'rejected', end_reason: 'agent_rejected', accepted_by_agent_id: agent.id)
      end

      it 'keeps the call ringing when EvoGO could not decline it' do
        stub_request(:post, 'https://evogo.test/call/reject').to_return(status: 500, body: '{}')

        post "#{base_url}/#{incoming_call.id}/reject", headers: agent.create_new_auth_token

        expect(response).to have_http_status(:unprocessable_entity)
        expect(incoming_call.reload.status).to eq('ringing')
      end
    end

    # The agent took the call but the stream never opened: the caller is declined rather than hung
    # up, since nobody answered.
    it 'declines a taken call whose stream dropped before the answer' do
      reject = stub_request(:post, 'https://evogo.test/call/reject').to_return(status: 200, body: '{}')
      hangup = stub_request(:post, 'https://evogo.test/call/hangup')
      incoming_call.update!(accepted_by_agent_id: agent.id)

      post "#{base_url}/#{incoming_call.id}/terminate", params: { end_reason: 'stream_closed' }, headers: agent.create_new_auth_token

      expect(reject).to have_been_requested
      expect(hangup).not_to have_been_requested
      expect(incoming_call.reload.status).to eq('no_answer')
    end
  end

  describe 'POST /evolution_go_calls/:id/upload_recording' do
    let(:recording) { fixture_file_upload(Rails.root.join('spec/assets/sample.mp3'), 'audio/mpeg') }

    it 'attaches the recording to the call message once' do
      call = create_call(status: 'completed')

      2.times { post "#{base_url}/#{call.id}/upload_recording", params: { recording: recording }, headers: agent.create_new_auth_token }

      expect(response.parsed_body['status']).to eq('already_uploaded')
      expect(call.message.attachments.where(file_type: :audio).count).to eq(1)
    end

    it 'refuses a recording when the inbox does not record calls' do
      channel.update!(provider_config: channel.provider_config.merge('recording_enabled' => false))
      call = create_call(status: 'completed')

      post "#{base_url}/#{call.id}/upload_recording", params: { recording: recording }, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(call.message.attachments.count).to eq(0)
    end
  end
end
