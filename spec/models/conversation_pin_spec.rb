require 'rails_helper'

RSpec.describe ConversationPin do
  let(:pin) { create(:conversation_pin) }

  it 'takes the account from the conversation' do
    expect(pin.account_id).to eq(pin.conversation.account_id)
  end

  # Pinning relies on create_or_find_by!, which recovers from the index violation only;
  # a uniqueness validation would fail concurrent pins of the same conversation first.
  it 'leaves a second pin of the same conversation by the same user to the unique index' do
    expect do
      described_class.create!(conversation: pin.conversation, user: pin.user)
    end.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'lets different users pin the same conversation' do
    other_pin = create(:conversation_pin, conversation: pin.conversation)

    expect(other_pin).to be_persisted
  end
end
