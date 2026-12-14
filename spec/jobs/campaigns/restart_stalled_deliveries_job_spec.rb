require 'rails_helper'

RSpec.describe Campaigns::RestartStalledDeliveriesJob do
  let(:account) { create(:account) }
  let(:whatsapp_channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false)
  end
  let!(:campaign) { create(:campaign, account: account, inbox: whatsapp_channel.inbox, cadence_interval: 30) }
  # Anchored on the last progress the campaign recorded, so the boundary does not depend on how long setup took.
  let(:stalled_at) { campaign.reload.updated_at + 30.seconds + described_class::STALL_MARGIN + 1.second }

  before do
    account.enable_features!(:campaigns)
    campaign.update!(campaign_status: :processing, delivery_run_id: 'lost-run')
  end

  it 'opens a new delivery run for a campaign without progress for longer than its cadence and the margin' do
    travel_to(stalled_at) { described_class.perform_now }

    campaign.reload
    expect(campaign.delivery_run_id).not_to eq('lost-run')
    expect(Campaigns::SendWhatsappCampaignJob).to have_been_enqueued.with(campaign, campaign.delivery_run_id)
  end

  it 'restarts a campaign left processing by the sender that ran before delivery runs existed' do
    campaign.update!(delivery_run_id: nil)

    travel_to(stalled_at) { described_class.perform_now }

    expect(campaign.reload.delivery_run_id).to be_present
  end

  it 'leaves a campaign whose last step is within its cadence and the margin' do
    travel_to(stalled_at - 2.seconds) { described_class.perform_now }

    expect(campaign.reload.delivery_run_id).to eq('lost-run')
    expect(Campaigns::SendWhatsappCampaignJob).not_to have_been_enqueued
  end

  it 'leaves a paused campaign' do
    campaign.paused!

    travel_to(stalled_at) { described_class.perform_now }

    expect(campaign.reload.delivery_run_id).to eq('lost-run')
  end

  it 'leaves the campaign when the campaigns feature is disabled' do
    account.disable_features!(:campaigns)

    travel_to(stalled_at) { described_class.perform_now }

    expect(campaign.reload.delivery_run_id).to eq('lost-run')
  end

  it 'leaves SMS campaigns, which resend to everyone when started again' do
    sms_inbox = create(:inbox, account: account, channel: create(:channel_twilio_sms, account: account))
    sms_campaign = create(:campaign, account: account, inbox: sms_inbox)
    sms_campaign.update!(campaign_status: :processing)

    travel_to(stalled_at) { described_class.perform_now }

    expect(sms_campaign.reload.delivery_run_id).to be_nil
  end
end
