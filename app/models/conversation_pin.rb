# == Schema Information
#
# Table name: conversation_pins
#
#  id              :bigint           not null, primary key
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#  conversation_id :bigint           not null
#  user_id         :bigint           not null
#
# Indexes
#
#  index_conversation_pins_on_account_user_conversation  (account_id,user_id,conversation_id) UNIQUE
#  index_conversation_pins_on_conversation_id            (conversation_id)
#  index_conversation_pins_on_user_id                    (user_id)
#
class ConversationPin < ApplicationRecord
  belongs_to :account
  belongs_to :conversation
  belongs_to :user

  # One pin per user and conversation is enforced by the unique index alone: a uniqueness
  # validation would turn a concurrent pin of the same conversation into an error.
  before_validation :ensure_account_id

  private

  def ensure_account_id
    self.account_id = conversation&.account_id
  end
end
