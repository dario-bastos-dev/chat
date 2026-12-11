require 'rails_helper'

RSpec.describe 'Campaign analytics API', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false)
  end
  let(:inbox) { channel.inbox }
  let(:campaign) { create(:campaign, account: account, inbox: inbox, campaign_type: :one_off, scheduled_at: 1.hour.ago) }
  let(:delivered_contact) { create(:contact, :with_phone_number, account: account) }
  let(:read_contact) { create(:contact, :with_phone_number, account: account) }
  let(:failed_contact) { create(:contact, :with_phone_number, account: account) }
  let(:skipped_contact) { create(:contact, account: account) }

  before do
    account.enable_features!(:campaigns, :campaign_analytics)
    CampaignRecipient.create!(account: account, campaign: campaign, inbox: inbox, contact: delivered_contact,
                              status: :delivered, source_id: 'wamid.delivered')
    CampaignRecipient.create!(account: account, campaign: campaign, inbox: inbox, contact: read_contact,
                              status: :read, source_id: 'wamid.read')
    CampaignRecipient.create!(account: account, campaign: campaign, inbox: inbox, contact: failed_contact, status: :failed)
    CampaignRecipient.create!(account: account, campaign: campaign, inbox: inbox, contact: skipped_contact, status: :skipped)
  end

  %w[metrics contacts].each do |endpoint|
    it "rejects #{endpoint} when campaign analytics is not enabled" do
      account.disable_features!(:campaign_analytics)

      get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/#{endpoint}",
          headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'GET /api/v1/accounts/:account_id/campaigns/:campaign_id/analytics/metrics' do
    it 'returns cumulative metrics and exact status counts' do
      get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/metrics",
          headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'audience' => 4,
        'sent' => 2,
        'delivered' => 2,
        'read' => 1,
        'failed' => 1,
        'skipped' => 1,
        'status_counts' => include('delivered' => 1, 'read' => 1, 'failed' => 1, 'skipped' => 1)
      )
    end

    it 'returns the metrics of a WhatsApp Lite campaign' do
      lite_channel = create(:channel_whatsapp, account: account, provider: 'evolution_go',
                                               provider_config: { 'instance_token' => 'token', 'instance_id' => 'id' },
                                               validate_provider_config: false, sync_templates: false,
                                               provider_instance_callbacks: false)
      lite_campaign = create(:campaign, account: account, inbox: lite_channel.inbox, scheduled_at: 1.hour.ago)
      CampaignRecipient.create!(account: account, campaign: lite_campaign, inbox: lite_channel.inbox, contact: read_contact,
                                status: :read, source_id: 'EVOGO-read')

      get "/api/v1/accounts/#{account.id}/campaigns/#{lite_campaign.display_id}/analytics/metrics",
          headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('audience' => 1, 'sent' => 1, 'delivered' => 1, 'read' => 1)
    end

    it 'requires the WhatsApp campaign feature' do
      account.disable_features!(:campaigns)

      get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/metrics",
          headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end

    it 'requires campaign access' do
      get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/metrics",
          headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end

    context 'when the agent has campaign_manage' do
      let(:campaign_role) { create(:custom_role, account: account, permissions: ['campaign_manage']) }
      let(:campaign_agent) { create(:user) }

      before { create(:account_user, user: campaign_agent, account: account, role: :agent, custom_role: campaign_role) }

      it 'returns the metrics of a campaign the agent created' do
        campaign.update!(created_by: campaign_agent)

        get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/metrics",
            headers: campaign_agent.create_new_auth_token

        expect(response).to have_http_status(:ok)
      end

      it 'does not find a campaign created by someone else' do
        campaign.update!(created_by: administrator)

        get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/metrics",
            headers: campaign_agent.create_new_auth_token

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'GET /api/v1/accounts/:account_id/campaigns/:campaign_id/analytics/contacts' do
    it 'filters and paginates recipients by exact status' do
      get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}/analytics/contacts",
          params: { status: 'read', page: 1 },
          headers: administrator.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to contain_exactly(
        include('contact' => include('id' => read_contact.id), 'status' => 'read')
      )
      expect(response.parsed_body['meta']).to include('current_page' => 1, 'total_pages' => 1, 'total_count' => 1)
    end
  end
end
