require 'rails_helper'

RSpec.describe 'Group invites API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => true },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:group_contact) { create(:contact, account: account, identifier: '120363111122223333@g.us', phone_number: nil, name: 'Obra ABC') }
  let(:group_conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: group_contact) }
  let(:url) { api_v1_account_conversation_group_invite_url(account_id: account.id, conversation_id: group_conversation.display_id) }

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/invitelink').to_return(
      status: 200, body: { message: 'success', data: 'https://chat.whatsapp.com/AbCdEf123' }.to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'refuses an agent who cannot see the group' do
    post url, params: { phone_number: '+5511988887777' }, headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  context 'when the agent can see the group' do
    before { create(:inbox_member, inbox: channel.inbox, user: agent) }

    it 'returns the private conversation the link went out in' do
      post url, params: { phone_number: '+5511988887777' }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      conversation = account.conversations.find_by(display_id: response.parsed_body['id'])
      expect(conversation.contact.phone_number).to eq('+5511988887777')
      expect(conversation.messages.outgoing.last.content).to include('https://chat.whatsapp.com/AbCdEf123')
    end

    it 'explains why a blocked contact cannot be invited' do
      create(:contact, account: account, name: 'Alex', phone_number: '+5511988887777', blocked: true)

      post url, params: { phone_number: '+5511988887777' }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to include('Alex is blocked')
    end

    it 'asks for the number' do
      post url, params: {}, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
