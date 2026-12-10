require 'rails_helper'

RSpec.describe 'Group participants API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => true },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:group_contact) { create(:contact, account: account, identifier: '120363111122223333@g.us', phone_number: nil) }
  let(:group_conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: group_contact) }
  let(:url) do
    api_v1_account_conversation_group_participants_url(account_id: account.id, conversation_id: group_conversation.display_id)
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/participant').to_return(status: 200, body: { message: 'success' }.to_json)
    stub_request(:post, 'https://evogo.test/group/info').to_return(
      status: 200,
      body: [{ data: { ParticipantVersionID: 'v2',
                       Participants: [{ JID: '5527998999017@s.whatsapp.net', PhoneNumber: '5527998999017@s.whatsapp.net' }] } }].to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'refuses an agent who cannot see the group' do
    post url, params: { participants: ['+5527998999017'] }, headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  context 'when the agent can see the group' do
    before { create(:inbox_member, inbox: channel.inbox, user: agent) }

    it 'returns who joined and who did not' do
      post url, params: { participants: ['+5527998999017', '+5511988887777'] }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body).to eq('added' => ['+5527998999017'], 'already_members' => [], 'not_added' => ['+5511988887777'])
    end

    it 'asks for at least one person' do
      post url, params: { participants: [] }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'returns not found for a conversation that is not a group' do
      conversation = create(:conversation, account: account, inbox: channel.inbox)
      private_url = api_v1_account_conversation_group_participants_url(account_id: account.id, conversation_id: conversation.display_id)

      post private_url, params: { participants: ['+5527998999017'] }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
