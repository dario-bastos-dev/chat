require 'rails_helper'

RSpec.describe ScheduledMessages::DispatchJob do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:author) { create(:user, account: account) }

  def schedule_message(created_by: author)
    ScheduledMessage.create!(account: account, conversation: conversation, created_by: created_by,
                             title: 'Retorno', content: 'Olá!', scheduled_at: 1.minute.ago)
  end

  it 'sends the message on behalf of its author' do
    scheduled_message = schedule_message

    described_class.perform_now

    expect(scheduled_message.reload).to be_sent
    expect(conversation.messages.outgoing.last).to have_attributes(content: 'Olá!', sender: author)
  end

  # Excluir o usuario pelo Super Admin mantem o que ele agendou, sem autor.
  it 'sends the message after its author was deleted' do
    scheduled_message = schedule_message
    author.destroy!

    described_class.perform_now

    expect(scheduled_message.reload).to be_sent
    expect(conversation.messages.outgoing.last).to have_attributes(content: 'Olá!', sender: nil)
  end

  it 'requires an author to schedule a message' do
    expect { schedule_message(created_by: nil) }.to raise_error(ActiveRecord::RecordInvalid)
  end
end
