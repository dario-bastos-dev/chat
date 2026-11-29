# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Enterprise::CampaignPolicy', type: :policy do
  subject(:campaign_policy) { CampaignPolicy }

  let(:account) { create(:account) }
  let(:campaign) { create(:campaign, account: account) }

  let(:campaign_role) { create(:custom_role, account: account, permissions: ['campaign_manage']) }
  let(:report_role) { create(:custom_role, account: account, permissions: ['report_manage']) }

  let(:campaign_agent) { create(:user) }
  let(:report_agent) { create(:user) }

  let(:campaign_agent_context) do
    account_user = create(:account_user, user: campaign_agent, account: account, role: :agent, custom_role: campaign_role)
    { user: campaign_agent, account: account, account_user: account_user }
  end
  let(:report_agent_context) do
    account_user = create(:account_user, user: report_agent, account: account, role: :agent, custom_role: report_role)
    { user: report_agent, account: account, account_user: account_user }
  end

  permissions :index?, :show?, :create?, :update?, :destroy?, :audience_estimate? do
    it { expect(campaign_policy).to permit(campaign_agent_context, campaign) }
    it { expect(campaign_policy).not_to permit(report_agent_context, campaign) }
  end
end
