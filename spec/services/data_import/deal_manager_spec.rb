# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DataImport::DealManager do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, email: 'agent@example.com') }

  before { create(:pipeline, :with_stages, account: account) }

  describe '#build_deal' do
    let(:deal) do
      described_class.new(account).build_deal(
        { title: 'Plano anual', contact_name: 'Ana', assignee_email: agent.email }.with_indifferent_access
      )
    end

    it 'does not notify the assignee of imported deals' do
      expect { perform_enqueued_jobs { deal.save! } }.not_to(change { agent.notifications.count })
    end

    it 'notifies the assignee of the same deal created outside the import' do
      deal.skip_assignee_notification = false

      expect { perform_enqueued_jobs { deal.save! } }.to change { agent.notifications.deal_assignment.count }.by(1)
    end
  end
end
