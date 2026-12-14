require 'rails_helper'

RSpec.describe 'Campaigns API', type: :request do
  let(:account) { create(:account) }

  describe 'GET /api/v1/accounts/{account.id}/campaigns' do
    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        get "/api/v1/accounts/#{account.id}/campaigns"

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:agent) { create(:user, account: account, role: :agent) }
      let(:administrator) { create(:user, account: account, role: :administrator) }
      let(:inbox) { create(:inbox, account: account) }
      let!(:campaign) { create(:campaign, account: account, inbox: inbox, trigger_rules: { url: 'https://test.com' }) }

      it 'returns unauthorized for agents' do
        get "/api/v1/accounts/#{account.id}/campaigns",
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns all campaigns to administrators' do
        get "/api/v1/accounts/#{account.id}/campaigns",
            headers: administrator.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:success)
        body = JSON.parse(response.body, symbolize_names: true)
        expect(body.first[:id]).to eq(campaign.display_id)
      end

      it 'reports the delivery progress of one-off campaigns as a count' do
        whatsapp_channel = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud',
                                                     validate_provider_config: false, sync_templates: false)
        create(:campaign, account: account, inbox: whatsapp_channel.inbox, processed_deliveries: [11, 12])

        get "/api/v1/accounts/#{account.id}/campaigns",
            headers: administrator.create_new_auth_token,
            as: :json

        one_off = JSON.parse(response.body, symbolize_names: true).find { |item| item[:campaign_type] == 'one_off' }
        expect(one_off[:conversations_count]).to eq(2)
        expect(one_off).not_to have_key(:processed_deliveries)
      end
    end
  end

  describe 'GET /api/v1/accounts/{account.id}/campaigns/:id' do
    let(:campaign) { create(:campaign, account: account, trigger_rules: { url: 'https://test.com' }) }

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}"

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:agent) { create(:user, account: account, role: :agent) }
      let(:administrator) { create(:user, account: account, role: :administrator) }

      it 'returns unauthorized for agents' do
        get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'shows the campaign for administrators' do
        get "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
            headers: administrator.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:success)
        expect(JSON.parse(response.body, symbolize_names: true)[:id]).to eq(campaign.display_id)
      end
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/campaigns' do
    let(:inbox) { create(:inbox, account: account) }

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
             as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:agent) { create(:user, account: account, role: :agent) }
      let(:administrator) { create(:user, account: account, role: :administrator) }

      it 'returns unauthorized for agents' do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'creates a new campaign' do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
             headers: administrator.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:success)
        expect(JSON.parse(response.body, symbolize_names: true)[:title]).to eq('test')
      end

      it 'creates a new ongoing campaign' do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message', trigger_rules: { url: 'https://test.com' } },
             headers: administrator.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:success)
        expect(JSON.parse(response.body, symbolize_names: true)[:title]).to eq('test')
      end

      it 'throws error when invalid url provided for ongoing campaign' do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'test', message: 'test message', trigger_rules: { url: 'javascript' } },
             headers: administrator.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:unprocessable_entity)
      end

      it 'creates a new oneoff campaign' do
        twilio_sms = create(:channel_twilio_sms, account: account)
        twilio_inbox = create(:inbox, channel: twilio_sms, account: account)
        label1 = create(:label, account: account)
        label2 = create(:label, account: account)
        scheduled_at = 2.days.from_now

        post "/api/v1/accounts/#{account.id}/campaigns",
             params: {
               inbox_id: twilio_inbox.id, title: 'test', message: 'test message',
               scheduled_at: scheduled_at,
               audience: [{ type: 'Label', id: label1.id }, { type: 'Label', id: label2.id }]
             },
             headers: administrator.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:success)
        response_data = JSON.parse(response.body, symbolize_names: true)
        expect(response_data[:campaign_type]).to eq('one_off')
        expect(response_data[:scheduled_at].present?).to be true
        expect(response_data[:scheduled_at]).to eq(scheduled_at.to_i)
        expect(response_data[:audience].pluck(:id)).to include(label1.id, label2.id)
      end
    end
  end

  describe 'PATCH /api/v1/accounts/{account.id}/campaigns/:id' do
    let(:inbox) { create(:inbox, account: account) }
    let!(:campaign) { create(:campaign, account: account, trigger_rules: { url: 'https://test.com' }) }

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:agent) { create(:user, account: account, role: :agent) }
      let(:administrator) { create(:user, account: account, role: :administrator) }

      it 'returns unauthorized for agents' do
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
              headers: agent.create_new_auth_token,
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'updates the campaign' do
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { inbox_id: inbox.id, title: 'test', message: 'test message' },
              headers: administrator.create_new_auth_token,
              as: :json

        expect(response).to have_http_status(:success)
        expect(JSON.parse(response.body, symbolize_names: true)[:title]).to eq('test')
      end
    end
  end

  describe 'updating a one-off campaign' do
    let(:administrator) { create(:user, account: account, role: :administrator) }
    let(:channel) { create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false) }
    let(:inbox) { create(:inbox, channel: channel, account: account) }
    let(:campaign) { create(:campaign, account: account, inbox: inbox, campaign_status: status) }

    %w[processing completed].each do |campaign_status|
      context "when #{campaign_status}" do
        let(:status) { campaign_status }

        it 'rejects edits after sending has started' do
          original_title = campaign.title
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { title: 'Changed after sending' }, headers: administrator.create_new_auth_token, as: :json

          expect(response).to have_http_status(:unprocessable_entity)
          expect(campaign.reload.title).to eq(original_title)
        end
      end
    end

    context 'when active' do
      let(:status) { 'active' }

      it 'allows editing before sending starts' do
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { title: 'Updated before sending' }, headers: administrator.create_new_auth_token, as: :json

        expect(response).to have_http_status(:success)
        expect(campaign.reload.title).to eq('Updated before sending')
      end
    end

    context 'when paused' do
      let(:status) { 'paused' }

      it 'resumes sending' do
        campaign

        expect do
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { campaign_status: 'active' }, headers: administrator.create_new_auth_token, as: :json
        end.to have_enqueued_job(Campaigns::TriggerOneoffCampaignJob).with(campaign).once

        expect(response).to have_http_status(:success)
        expect(campaign.reload).to be_active
      end

      it 'stops the campaign without sending again' do
        campaign

        expect do
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { campaign_status: 'completed' }, headers: administrator.create_new_auth_token, as: :json
        end.not_to have_enqueued_job(Campaigns::TriggerOneoffCampaignJob)

        expect(response).to have_http_status(:success)
        expect(campaign.reload).to be_completed
      end

      it 'allows editing and stays paused' do
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { title: 'Updated while paused' }, headers: administrator.create_new_auth_token, as: :json

        expect(response).to have_http_status(:success)
        expect(campaign.reload).to have_attributes(title: 'Updated while paused', campaign_status: 'paused')
      end

      %w[processing unknown].each do |requested_status|
        it "rejects #{requested_status} as the requested status" do
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { campaign_status: requested_status }, headers: administrator.create_new_auth_token, as: :json

          expect(response).to have_http_status(:unprocessable_entity)
          expect(campaign.reload).to be_paused
        end
      end
    end

    context 'when processing' do
      let(:status) { 'processing' }

      %w[paused completed].each do |requested_status|
        it "accepts #{requested_status}, which the next delivery step honours" do
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { campaign_status: requested_status }, headers: administrator.create_new_auth_token, as: :json

          expect(response).to have_http_status(:success)
          expect(campaign.reload.campaign_status).to eq(requested_status)
        end
      end

      context 'when the campaign is an SMS one' do
        let(:inbox) { create(:inbox, account: account, channel: create(:channel_twilio_sms, account: account)) }

        it 'rejects a pause, since the SMS sender does not reread the campaign while sending' do
          patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
                params: { campaign_status: 'paused' }, headers: administrator.create_new_auth_token, as: :json

          expect(response).to have_http_status(:unprocessable_entity)
          expect(campaign.reload).to be_processing
        end
      end

      it 'rejects a pause that also edits the campaign' do
        original_title = campaign.title
        patch "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
              params: { campaign_status: 'paused', title: 'Changed while sending' }, headers: administrator.create_new_auth_token, as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(campaign.reload).to have_attributes(title: original_title, campaign_status: 'processing')
      end
    end
  end

  describe 'creating a campaign with an attachment' do
    let(:administrator) { create(:user, account: account, role: :administrator) }
    let(:channel) { create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false) }
    let(:inbox) { create(:inbox, channel: channel, account: account) }
    let(:file) { fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png') }

    def create_campaign
      post "/api/v1/accounts/#{account.id}/campaigns",
           params: { campaign: { inbox_id: inbox.id, title: 'Promo', message: 'Hello', attachments: [file] } },
           headers: administrator.create_new_auth_token
    end

    it 'stores the uploaded file with the campaign' do
      create_campaign

      expect(response).to have_http_status(:success)
      expect(Campaign.last.attachments.map { |attachment| attachment.filename.to_s }).to eq(['avatar.png'])
    end

    it 'rejects the campaign when the file cannot be uploaded, instead of sending it without the file' do
      allow(ActiveStorage::Blob).to receive(:create_and_upload!).and_raise(StandardError, 'storage unavailable')

      expect { create_campaign }.not_to change(Campaign, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(Campaigns::TriggerOneoffCampaignJob).not_to have_been_enqueued
    end
  end

  describe 'creating a campaign with a requested status' do
    let(:administrator) { create(:user, account: account, role: :administrator) }
    let(:channel) { create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false) }
    let(:inbox) { create(:inbox, channel: channel, account: account) }

    it 'rejects a campaign that claims to be sending already' do
      expect do
        post "/api/v1/accounts/#{account.id}/campaigns",
             params: { inbox_id: inbox.id, title: 'Promo', message: 'Hello', campaign_status: 'processing' },
             headers: administrator.create_new_auth_token, as: :json
      end.not_to change(Campaign, :count)

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'an unavailable campaign' do
    let(:administrator) { create(:user, account: account, role: :administrator) }

    it 'returns not found for reads and edits instead of a server error' do
      get "/api/v1/accounts/#{account.id}/campaigns/999999999", headers: administrator.create_new_auth_token
      expect(response).to have_http_status(:not_found)

      patch "/api/v1/accounts/#{account.id}/campaigns/999999999",
            params: { title: 'Unauthorized edit' }, headers: administrator.create_new_auth_token, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE /api/v1/accounts/{account.id}/campaigns/:id' do
    let(:inbox) { create(:inbox, account: account) }
    let!(:campaign) { create(:campaign, account: account, trigger_rules: { url: 'https://test.com' }) }

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        delete "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
               as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:agent) { create(:user, account: account, role: :agent) }
      let(:administrator) { create(:user, account: account, role: :administrator) }

      it 'return unauthorized if agent' do
        delete "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
               headers: agent.create_new_auth_token,
               as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'delete campaign if admin' do
        delete "/api/v1/accounts/#{account.id}/campaigns/#{campaign.display_id}",
               headers: administrator.create_new_auth_token,
               as: :json

        expect(response).to have_http_status(:success)
        expect(Campaign.exists?(campaign.display_id)).to be false
      end
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/campaigns/audience_estimate' do
    let(:agent) { create(:user, account: account, role: :agent) }
    let(:administrator) { create(:user, account: account, role: :administrator) }
    let(:inbox) { create(:inbox, account: account) }
    let(:vip) { create(:label, account: account) }
    let(:pipeline) { create(:pipeline, account: account) }
    let(:proposal) { create(:stage, pipeline: pipeline, position: 1) }
    let(:negotiation) { create(:stage, pipeline: pipeline, position: 2) }

    before do
      vip_in_proposal = create(:contact, account: account)
      vip_in_proposal.update_labels([vip.title])
      create(:deal, account: account, contact: vip_in_proposal, pipeline: pipeline, stage: proposal)
      create(:deal, account: account, pipeline: pipeline, stage: proposal)
      create(:deal, account: account, pipeline: pipeline, stage: negotiation)
    end

    def estimate(user, params)
      post "/api/v1/accounts/#{account.id}/campaigns/audience_estimate",
           headers: user.create_new_auth_token,
           params: params,
           as: :json
    end

    it 'returns unauthorized for agents' do
      estimate(agent, stage_ids: [proposal.id])

      expect(response).to have_http_status(:unauthorized)
    end

    it 'counts the contacts with a deal in the selected stages' do
      # The campaign forms send the empty label list along with the stages.
      estimate(administrator, target_type: 'contacts', label_ids: [], stage_ids: [proposal.id])

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['count']).to eq(2)
    end

    it 'counts only the contacts matching both the labels and the stages' do
      estimate(administrator, target_type: 'contacts', label_ids: [vip.id], stage_ids: [proposal.id, negotiation.id])

      expect(response.parsed_body['count']).to eq(1)
    end

    it 'counts nobody when the audience is empty' do
      estimate(administrator, inbox_id: inbox.id, target_type: 'contacts')

      expect(response.parsed_body['count']).to eq(0)
    end

    it 'rejects ids that are not sent as a list' do
      estimate(administrator, target_type: 'contacts', label_ids: vip.id.to_s)

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'rejects a list of stages that holds something other than ids' do
      estimate(administrator, target_type: 'contacts', stage_ids: [{ id: proposal.id }])

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'counts only the leads of the agent when the audience is limited to one' do
      create(:deal, account: account, pipeline: pipeline, stage: proposal, assignee: agent)

      estimate(administrator, target_type: 'contacts', stage_ids: [proposal.id], assignee_id: agent.id)

      expect(response.parsed_body['count']).to eq(1)
    end

    it 'rejects a malformed agent instead of counting the leads of everyone' do
      estimate(administrator, target_type: 'contacts', stage_ids: [proposal.id], assignee_id: [agent.id])

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
