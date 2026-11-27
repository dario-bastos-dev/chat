require 'rails_helper'

RSpec.describe Notification::RemoveDuplicateNotificationJob do
  let(:user) { create(:user) }
  let(:conversation) { create(:conversation) }

  it 'enqueues the job' do
    duplicate_notification = create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)
    expect do
      described_class.perform_later(duplicate_notification)
    end.to have_enqueued_job(described_class)
      .on_queue('default')
  end

  it 'removes duplicate notifications' do
    create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)
    duplicate_notification = create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)

    described_class.perform_now(duplicate_notification)
    expect(Notification.count).to eq(1)
  end

  it 'keeps the notification of a deal that shares the conversation id' do
    deal = create(:deal, id: conversation.id, account: conversation.account)
    conversation_notification = create(:notification, user: user, primary_actor: conversation, account: conversation.account)
    deal_notification = create(:notification, user: user, notification_type: 'deal_assignment', primary_actor: deal,
                                              account: conversation.account)

    described_class.perform_now(deal_notification)

    expect(Notification.where(id: [conversation_notification.id, deal_notification.id]).count).to eq(2)
  end
end
