require 'rails_helper'

RSpec.describe 'Conversation pins API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:agent) { create(:user, account: account, role: :agent) }

  before { create(:inbox_member, user: agent, inbox: inbox) }

  describe 'GET /api/v1/accounts/{account.id}/conversations/pins' do
    it 'returns unauthorized for an unauthenticated user' do
      get "/api/v1/accounts/#{account.id}/conversations/pins"

      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns the display ids of the conversations the user pinned in the account' do
      create(:conversation_pin, conversation: conversation, user: agent)
      create(:conversation_pin, conversation: create(:conversation, account: account, inbox: inbox))
      other_account = create(:account)
      create(:account_user, account: other_account, user: agent)
      create(:conversation_pin, conversation: create(:conversation, account: other_account), user: agent)

      get "/api/v1/accounts/#{account.id}/conversations/pins", headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['payload']).to eq([conversation.display_id])
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/conversations/{conversation.display_id}/pin' do
    it 'returns unauthorized for an unauthenticated user' do
      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/pin"

      expect(response).to have_http_status(:unauthorized)
    end

    # The second request takes the same path as a concurrent one: the unique index rejects its insert and it finds the pin.
    it 'pins the conversation for the current user only once' do
      2.times do
        post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/pin",
             headers: agent.create_new_auth_token, as: :json
      end

      expect(response).to have_http_status(:success)
      expect(ConversationPin.where(user: agent, conversation: conversation, account: account).count).to eq(1)
    end

    it 'does not pin a conversation from an inbox the agent cannot access' do
      hidden_conversation = create(:conversation, account: account, inbox: create(:inbox, account: account))

      post "/api/v1/accounts/#{account.id}/conversations/#{hidden_conversation.display_id}/pin",
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(ConversationPin.count).to eq(0)
    end
  end

  describe 'DELETE /api/v1/accounts/{account.id}/conversations/{conversation.display_id}/pin' do
    it 'unpins the conversation for the current user and keeps the pins of others' do
      create(:conversation_pin, conversation: conversation, user: agent)
      other_pin = create(:conversation_pin, conversation: conversation)

      delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/pin",
             headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(ConversationPin.pluck(:id)).to eq([other_pin.id])
    end

    it 'succeeds when the conversation was not pinned' do
      delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/pin",
             headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
    end
  end
end
