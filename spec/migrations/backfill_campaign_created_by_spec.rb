# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261211201423_backfill_campaign_created_by.rb')

RSpec.describe BackfillCampaignCreatedBy do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_sms, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:label_entry) { { 'type' => 'Label', 'id' => create(:label, account: account).id } }

  def legacy_campaign(audience)
    create(:campaign, account: account, inbox: inbox, scheduled_at: 1.day.from_now, audience: audience)
  end

  def run_migration
    ActiveRecord::Migration.suppress_messages { described_class.new.up }
  end

  it 'gives a campaign limited to the leads of an agent to that agent' do
    campaign = legacy_campaign([label_entry, { 'type' => 'Assignee', 'id' => agent.id }])

    run_migration

    expect(campaign.reload.created_by_id).to eq(agent.id)
  end

  it 'leaves a campaign that reached every lead without an owner, since nothing tells who created it' do
    campaign = legacy_campaign([label_entry])

    run_migration

    expect(campaign.reload.created_by_id).to be_nil
  end
end
