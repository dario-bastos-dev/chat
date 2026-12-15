require 'rails_helper'

describe ConversationDrop do
  subject(:conversation_drop) { described_class.new(conversation) }

  let(:conversation) { create(:conversation) }

  describe '#recent_messages' do
    it 'names the inbox on messages sent outside the dashboard' do
      create(:message, :bot_message, conversation: conversation, account: conversation.account, content_attributes: { external_echo: true })

      expect(conversation_drop.recent_messages.last['sender']).to eq(conversation.inbox.name)
    end

    it 'names the bot on automated messages' do
      create(:message, :bot_message, conversation: conversation, account: conversation.account)

      expect(conversation_drop.recent_messages.last['sender']).to eq('Bot')
    end
  end
end
