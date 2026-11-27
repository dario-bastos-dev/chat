# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AgentNotifications::DealNotificationsMailer do
  let(:class_instance) { described_class.new }
  let(:account) { create(:account) }
  let(:agent) { create(:user, email: 'agent1@example.com', account: account) }
  let(:assigner) { create(:user, account: account) }
  let(:deal) { create(:deal, account: account, assignee: agent, title: 'Plano <b>anual</b>') }

  before do
    allow(described_class).to receive(:new).and_return(class_instance)
    allow(class_instance).to receive(:smtp_config_set_or_development?).and_return(true)
  end

  describe 'deal_assignment' do
    let(:mail) { described_class.with(account: account).deal_assignment(deal, agent, assigner).deliver_now }

    it 'renders the subject' do
      expect(mail.subject).to eq(I18n.t('notifications.deal_assignment_email.subject', name: agent.available_name, title: deal.title))
    end

    it 'renders the receiver email' do
      expect(mail.to).to eq([agent.email])
    end

    it 'links to the deal in its pipeline' do
      expect(mail.body.encoded).to include("/app/accounts/#{account.id}/deals/#{deal.pipeline_id}?deal=#{deal.id}")
    end

    it 'names who assigned the deal' do
      expect(mail.body.encoded).to include(I18n.t('notifications.deal_assignment_email.intro_by', assigner: assigner.available_name))
    end

    it 'escapes the deal title' do
      expect(mail.body.encoded).to include('Plano &lt;b&gt;anual&lt;/b&gt;')
    end

    it 'renders the manage notification preferences footer link' do
      expect(mail.body.encoded).to include("/app/accounts/#{account.id}/profile/settings")
    end
  end
end
