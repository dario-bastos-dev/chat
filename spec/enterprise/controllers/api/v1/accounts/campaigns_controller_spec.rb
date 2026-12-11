require 'rails_helper'

RSpec.describe 'Enterprise Campaigns API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:campaign_role) { create(:custom_role, account: account, permissions: ['campaign_manage']) }
  let(:campaign_agent) { create(:user) }
  let(:report_agent) { create(:user) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:colleague) { create(:user, account: account, role: :agent) }
  let(:website_rules) { { url: 'https://test.com' } }

  before do
    create(:account_user, user: campaign_agent, account: account, role: :agent, custom_role: campaign_role)
    create(:account_user, user: report_agent, account: account, role: :agent,
                          custom_role: create(:custom_role, account: account, permissions: ['report_manage']))
  end

  describe 'GET /api/v1/accounts/{account.id}/campaigns' do
    let!(:campaign) { create(:campaign, account: account, inbox: inbox, created_by: campaign_agent, trigger_rules: website_rules) }
    let!(:colleague_campaign) { create(:campaign, account: account, inbox: inbox, created_by: colleague, trigger_rules: website_rules) }
    let!(:ownerless_campaign) { create(:campaign, account: account, inbox: inbox, trigger_rules: website_rules) }

    it 'returns only the campaigns that an agent with campaign_manage created' do
      get "/api/v1/accounts/#{account.id}/campaigns",
          headers: campaign_agent.create_new_auth_token,
          as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck('id')).to eq([campaign.display_id])
    end

    it 'returns every campaign to an administrator, including those without a known creator' do
      get "/api/v1/accounts/#{account.id}/campaigns",
          headers: administrator.create_new_auth_token,
          as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck('id'))
        .to contain_exactly(campaign.display_id, colleague_campaign.display_id, ownerless_campaign.display_id)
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

    it 'records the agent who created the campaign' do
      post "/api/v1/accounts/#{account.id}/campaigns",
           params: { inbox_id: inbox.id, title: 'test', message: 'test message', trigger_rules: { url: 'https://test.com' } },
           headers: campaign_agent.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:success)
      expect(account.campaigns.last.created_by_id).to eq(campaign_agent.id)
    end
  end

  describe 'DELETE /api/v1/accounts/{account.id}/campaigns/:id' do
    let!(:campaign) { create(:campaign, account: account, inbox: inbox, created_by: campaign_agent, trigger_rules: website_rules) }

    it 'deletes the campaign for an agent whose custom role has campaign_manage' do
      delete "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
             headers: campaign_agent.create_new_auth_token,
             as: :json

      expect(response).to have_http_status(:success)
      expect(account.campaigns.exists?(campaign.id)).to be(false)
    end
  end

  describe 'a campaign created by someone else' do
    let!(:colleague_campaign) do
      create(:campaign, account: account, inbox: inbox, created_by: colleague, title: 'Colleague', trigger_rules: website_rules)
    end
    let(:campaign_path) { "/api/v1/accounts/#{account.id}/campaigns/#{colleague_campaign.display_id}" }

    it 'is not found when an agent with campaign_manage opens it' do
      get campaign_path, headers: campaign_agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'is not changed by an agent with campaign_manage' do
      patch campaign_path, params: { title: 'Taken over' }, headers: campaign_agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:not_found)
      expect(colleague_campaign.reload.title).to eq('Colleague')
    end

    it 'is not deleted by an agent with campaign_manage' do
      delete campaign_path, headers: campaign_agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:not_found)
      expect(account.campaigns.exists?(colleague_campaign.id)).to be(true)
    end

    it 'is still managed by an administrator' do
      patch campaign_path, params: { title: 'Reviewed' }, headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(colleague_campaign.reload.title).to eq('Reviewed')
    end
  end

  describe 'limiting the audience to the leads of one agent' do
    let(:inbox) { create(:channel_sms, account: account).inbox }
    let(:label) { create(:label, account: account) }
    let(:label_entry) { { 'type' => 'Label', 'id' => label.id } }
    let(:campaign) do
      create(:campaign, account: account, inbox: inbox, created_by: campaign_agent, scheduled_at: 1.day.from_now, audience: audience)
    end
    let(:audience) { [label_entry] }

    def update_audience(user, audience)
      patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
            params: { audience: audience }, headers: user.create_new_auth_token, as: :json
    end

    it 'assigns a new audience to whoever creates the campaign, not to the agent sent by the client' do
      post "/api/v1/accounts/#{account.id}/campaigns",
           params: { inbox_id: inbox.id, title: 'test', message: 'test message', scheduled_at: 1.day.from_now,
                     audience: [label_entry, { type: 'Assignee', id: administrator.id }] },
           headers: campaign_agent.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:success)
      expect(account.campaigns.last.audience).to contain_exactly(label_entry, { 'type' => 'Assignee', 'id' => campaign_agent.id })
    end

    it 'assigns the audience when it arrives as the indexed hash of a multipart form' do
      post "/api/v1/accounts/#{account.id}/campaigns",
           params: { campaign: { inbox_id: inbox.id, title: 'test', message: 'test message', scheduled_at: 1.day.from_now,
                                 audience: { '0' => { type: 'Target', value: 'contacts' }, '1' => { type: 'Assignee' } } } },
           headers: campaign_agent.create_new_auth_token

      expect(response).to have_http_status(:success)
      expect(account.campaigns.last.audience_ids('Assignee')).to eq([campaign_agent.id])
    end

    it 'assigns the audience to the editor when the campaign reached everyone before' do
      update_audience(campaign_agent, [label_entry, { type: 'Assignee' }])

      expect(response).to have_http_status(:success)
      expect(campaign.reload.audience_ids('Assignee')).to eq([campaign_agent.id])
    end

    context 'when the campaign already belongs to an agent' do
      let(:audience) { [label_entry, { 'type' => 'Assignee', 'id' => campaign_agent.id }] }

      it 'keeps the agent when someone else edits the audience' do
        update_audience(administrator, [{ type: 'Target', value: 'contacts' }, label_entry, { type: 'Assignee', id: administrator.id }])

        expect(response).to have_http_status(:success)
        expect(campaign.reload.audience_target_type).to eq('contacts')
        expect(campaign.audience_ids('Assignee')).to eq([campaign_agent.id])
      end

      it 'reaches everyone again when the limit is removed' do
        update_audience(administrator, [label_entry])

        expect(response).to have_http_status(:success)
        expect(campaign.reload.audience).to eq([label_entry])
      end
    end
  end
end
