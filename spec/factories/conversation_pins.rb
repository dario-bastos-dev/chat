FactoryBot.define do
  factory :conversation_pin do
    conversation
    user { association :user, account: conversation.account }
  end
end
