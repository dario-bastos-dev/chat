require 'rails_helper'

RSpec.describe Voice::EvolutionGoIncomingCallService do
  let(:account) { create(:account) }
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
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:offer) do
    { 'CallID' => 'CALL1', 'CallCreator' => '5527999990000@s.whatsapp.net', 'CallCreatorAlt' => '27041265119351@lid',
      'From' => '5527999990000:3@s.whatsapp.net', 'GroupJID' => '' }
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:get, 'https://evogo.test/call/active').to_return(status: 200, body: { calls: [] }.to_json)
    create(:inbox_member, user: agent, inbox: inbox)
    agent.account_users.find_by(account: account).update!(availability: :online)
    allow(ActionCable.server).to receive(:broadcast)
  end

  def handle(event, data)
    described_class.new(inbox: inbox, event: event, data: data).perform
  end

  def incoming_call
    Call.evolution_go.find_by(inbox: inbox, provider_call_id: 'CALL1')
  end

  describe 'an offer' do
    it 'records a ringing incoming call with its message, on the caller contact' do
      handle('CallOffer', offer)

      call = incoming_call
      expect(call).to have_attributes(direction: 'incoming', status: 'ringing')
      expect(call.meta['call_creator']).to eq('5527999990000@s.whatsapp.net')
      expect(call.contact).to have_attributes(phone_number: '+5527999990000', identifier: '5527999990000@s.whatsapp.net')
      expect(call.conversation.contact_inbox.source_id).to eq('5527999990000')
      expect(call.message).to have_attributes(content_type: 'voice_call', message_type: 'incoming')
      expect(call.conversation.additional_attributes['call_status']).to eq('ringing')
    end

    it 'rings the inbox agents who are online, with what the ringing card needs' do
      handle('CallOffer', offer)

      expect(ActionCable.server).to have_received(:broadcast).with(
        agent.pubsub_token,
        hash_including(event: 'voice_call.incoming',
                       data: hash_including(id: incoming_call.id, call_id: 'CALL1', provider: 'evolution_go',
                                            conversation_id: incoming_call.conversation.display_id, inbox_id: inbox.id))
      )
    end

    it 'lands on the conversation a message already opened under the phone' do
      contact = create(:contact, account: account, phone_number: '+5527999990000')
      contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5527999990000')
      conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)

      handle('CallOffer', offer)

      expect(incoming_call.conversation).to eq(conversation)
    end

    it 'finds the phone of a LID-only caller through the LID an earlier message paired' do
      contact = create(:contact, account: account, phone_number: '+5527999990000')
      contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5527999990000')
      create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
      Channel::WhatsappLidMapping.create!(account: account, inbox: inbox, contact: contact, lid: '27041265119351',
                                          phone_number: '+5527999990000')

      handle('CallOffer', offer.merge('CallCreator' => '27041265119351@lid', 'CallCreatorAlt' => '', 'From' => ''))

      expect(incoming_call.contact).to eq(contact)
      expect(incoming_call.meta['call_creator']).to eq('27041265119351@lid')
    end

    it 'does not ring again for a retried offer' do
      handle('CallOffer', offer)
      handle('CallOffer', offer)

      expect(Call.evolution_go.count).to eq(1)
      expect(ActionCable.server).to have_received(:broadcast).with(agent.pubsub_token, anything).once
    end

    it 'leaves a group call to the phone' do
      handle('CallOffer', offer.merge('GroupJID' => '120363000000000000@g.us'))

      expect(incoming_call).to be_nil
    end

    it 'leaves calls to the phone when the inbox does not take them in the dashboard' do
      channel.update!(provider_config: channel.provider_config.merge('inbound_calls_enabled' => false))

      handle('CallOffer', offer)

      expect(incoming_call).to be_nil
    end

    # Without CALL_VOIP_ENABLED EvoGO still sends the CALL webhooks, but nobody could answer in the
    # dashboard, and an agent's failed answer would decline the caller.
    it 'leaves calls to the phone when VoIP is off on the EvoGO server' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 501, body: '{}')

      handle('CallOffer', offer)

      expect(incoming_call).to be_nil
      expect(ActionCable.server).not_to have_received(:broadcast).with(agent.pubsub_token, anything)
    end

    it 'still rings when EvoGO could not say whether VoIP is on' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 500, body: '{}')

      handle('CallOffer', offer)

      expect(incoming_call).to be_present
    end

    it 'watches the call in case its end never arrives' do
      expect { handle('CallOffer', offer) }.to have_enqueued_job(Voice::EvolutionGoCallWatchdogJob)
    end
  end

  describe 'a terminate' do
    it 'records a call nobody answered as missed and stops it ringing' do
      handle('CallOffer', offer)

      handle('CallTerminate', { 'CallID' => 'CALL1', 'Reason' => 'timeout' })

      expect(incoming_call).to have_attributes(status: 'no_answer', end_reason: 'remote_end')
      expect(ActionCable.server).to have_received(:broadcast).with(
        "account_#{account.id}", hash_including(event: 'voice_call.ended')
      )
    end

    it 'records a call taken on the phone as answered there, not as missed, and stops it ringing' do
      handle('CallOffer', offer)

      handle('CallTerminate', { 'CallID' => 'CALL1', 'Reason' => 'accepted_elsewhere' })

      expect(incoming_call).to have_attributes(status: 'completed', end_reason: 'accepted_elsewhere', accepted_by_agent_id: nil)
      expect(incoming_call).not_to be_missed
      expect(incoming_call.message.content_attributes.dig('data', 'status')).to eq('completed')
      expect(ActionCable.server).to have_received(:broadcast).with(
        "account_#{account.id}", hash_including(event: 'voice_call.ended')
      )
    end

    it 'still records a call declined on the phone as missed' do
      handle('CallOffer', offer)

      handle('CallTerminate', { 'CallID' => 'CALL1', 'Reason' => 'rejected_elsewhere' })

      expect(incoming_call).to have_attributes(status: 'no_answer', end_reason: 'remote_end')
    end

    it 'keeps a call an agent is on as theirs' do
      handle('CallOffer', offer)
      incoming_call.update!(status: 'in_progress', started_at: 10.seconds.ago, accepted_by_agent: agent)

      handle('CallTerminate', { 'CallID' => 'CALL1', 'Reason' => 'accepted_elsewhere' })

      expect(incoming_call).to have_attributes(status: 'completed', end_reason: 'remote_end', accepted_by_agent_id: agent.id)
    end

    # EvoGO delivers webhooks concurrently, so a caller who hangs up at once can end the call
    # before its offer is handled.
    it 'keeps a late offer from ringing for a call that already ended' do
      handle('CallTerminate', { 'CallID' => 'CALL1' })

      handle('CallOffer', offer)

      expect(incoming_call).to be_nil
    end

    it 'completes an answered outbound call the contact hung up' do
      conversation = create(:conversation, account: account, inbox: inbox)
      call = create(:call, account: account, inbox: inbox, conversation: conversation, contact: conversation.contact,
                           provider: :evolution_go, direction: :outgoing, status: 'in_progress', started_at: 10.seconds.ago,
                           provider_call_id: 'CALL1')

      handle('CallTerminate', { 'CallID' => 'CALL1' })

      expect(call.reload).to have_attributes(status: 'completed', end_reason: 'remote_end')
    end
  end

  describe 'an accept' do
    it 'marks an outbound call answered' do
      conversation = create(:conversation, account: account, inbox: inbox)
      call = create(:call, account: account, inbox: inbox, conversation: conversation, contact: conversation.contact,
                           provider: :evolution_go, direction: :outgoing, status: 'ringing', provider_call_id: 'CALL1')

      handle('CallAccept', { 'CallID' => 'CALL1' })

      expect(call.reload.status).to eq('in_progress')
    end

    # A received call is answered through the agent's accept, never by this webhook.
    it 'leaves a received call ringing' do
      handle('CallOffer', offer)

      handle('CallAccept', { 'CallID' => 'CALL1' })

      expect(incoming_call.status).to eq('ringing')
    end
  end
end
