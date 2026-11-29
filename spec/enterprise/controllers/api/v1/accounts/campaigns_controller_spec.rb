require 'rails_helper'

RSpec.describe 'Enterprise Campaigns API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:campaign_role) { create(:custom_role, account: account, permissions: ['campaign_manage']) }
  let(:campaign_agent) { create(:user) }
  let(:report_agent) { create(:user) }

  before do
    create(:account_user, user: campaign_agent, account: account, role: :agent, custom_role: campaign_role)
    create(:account_user, user: report_agent, account: account, role: :agent,
                          custom_role: create(:custom_role, account: account, permissions: ['report_manage']))
  end

  describe 'GET /api/v1/accounts/{account.id}/campaigns' do
    let!(:campaign) { create(:campaign, account: account, inbox: inbox, trigger_rules: { url: 'https://test.com' }) }

    it 'returns the campaigns to an agent whose custom role has campaign_manage' do
      get "/api/v1/accounts/#{account.id}/campaigns",
          headers: campaign_agent.create_new_auth_token,
          as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck('id')).to eq([campaign.display_id])
    end

    it 'returns unauthorized to an agent whose custom role lacks campaign_manage' do
      get "/api/v1/accounts/#{account.id}/campaigns",
          headers: report_agent.create_new_auth_token,
          as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/campaigns' do
    it 'creates a campaign for an agent whose custom role has campaign_manage' do
      expect do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message', trigger_rules: { url: 'https://test.com' } },
             headers: campaign_agent.create_new_auth_token,
             as: :json
      end.to change(account.campaigns, :count).by(1)

      expect(response).to have_http_status(:success)
    end
  end

  describe 'DELETE /api/v1/accounts/{account.id}/campaigns/:id' do
    let!(:campaign) { create(:campaign, account: account, inbox: inbox, trigger_rules: { url: 'https://test.com' }) }

    it 'deletes the campaign for an agent whose custom role has campaign_manage' do
      delete "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
             headers: campaign_agent.create_new_auth_token,
             as: :json

      expect(response).to have_http_status(:success)
      expect(account.campaigns.exists?(campaign.id)).to be(false)
    end
  end
end
