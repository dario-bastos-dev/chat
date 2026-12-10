require 'rails_helper'

RSpec.describe 'WhatsApp groups API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:groups_enabled) { true }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => groups_enabled },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:url) { api_v1_account_inbox_whatsapp_groups_url(account_id: account.id, inbox_id: channel.inbox.id) }
  let(:params) { { name: 'Obra ABC', participants: ['+55 27 99899-9017'], message: 'Bem-vindos!' } }

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/create').to_return(
      status: 200, body: { message: 'success', data: { jid: '120363111122223333@g.us' } }.to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
    stub_request(:post, 'https://evogo.test/group/info').to_return(
      status: 200,
      body: [{ data: { Name: 'Obra ABC', ParticipantVersionID: 'v1',
                       Participants: [{ JID: '5527998999017@s.whatsapp.net', PhoneNumber: '5527998999017@s.whatsapp.net' }] } }].to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'returns unauthorized without a session' do
    post url, params: params, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  it 'refuses an agent who is not a member of the inbox' do
    post url, params: params, headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  context 'when the agent is a member of the inbox' do
    before { create(:inbox_member, inbox: channel.inbox, user: agent) }

    it 'creates the group and returns its conversation' do
      post url, params: params, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['not_added']).to eq([])
      conversation = account.conversations.find_by(display_id: response.parsed_body['id'])
      expect(conversation.contact.identifier).to eq('120363111122223333@g.us')
      expect(conversation.messages.outgoing.last.content).to eq('Bem-vindos!')
    end

    it 'sends WhatsApp only the digits of each number' do
      post url, params: params, headers: agent.create_new_auth_token, as: :json

      expect(WebMock).to(have_requested(:post, 'https://evogo.test/group/create').with do |req|
        JSON.parse(req.body)['participants'] == ['5527998999017']
      end)
    end

    it 'asks for a name' do
      post url, params: params.merge(name: '  '), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq('Give the group a name.')
    end

    it 'refuses a name longer than WhatsApp takes' do
      post url, params: params.merge(name: 'a' * 101), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'asks for at least one person' do
      post url, params: params.merge(participants: []), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq('Add at least one person to the group.')
    end

    it 'names a number that is not a full international number' do
      post url, params: params.merge(participants: ['99899']), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to include('99899')
      expect(WebMock).not_to have_requested(:post, 'https://evogo.test/group/create')
    end

    it 'refuses more people than one request should add' do
      numbers = Array.new(51) { |index| "55279990#{index.to_s.rjust(5, '0')}" }

      post url, params: params.merge(participants: numbers), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'refuses an inbox that is not Evolution GO, instead of failing' do
      widget_inbox = create(:inbox, account: account)
      create(:inbox_member, inbox: widget_inbox, user: agent)
      widget_url = api_v1_account_inbox_whatsapp_groups_url(account_id: account.id, inbox_id: widget_inbox.id)

      post widget_url, params: params, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq('WhatsApp groups are only available on Evolution GO inboxes.')
    end

    context 'when the inbox has groups turned off' do
      let(:groups_enabled) { false }

      it 'explains that they have to be turned on first' do
        post url, params: params, headers: agent.create_new_auth_token, as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['message']).to include('Groups are turned off')
      end
    end
  end
end
