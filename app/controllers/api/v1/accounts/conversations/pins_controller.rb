# Pins are personal: each agent keeps their own list of pinned conversations.
class Api::V1::Accounts::Conversations::PinsController < Api::V1::Accounts::Conversations::BaseController
  skip_before_action :conversation, only: [:index]

  def index
    pinned_conversation_ids = current_user_pins.select(:conversation_id)
    render json: { payload: Current.account.conversations.where(id: pinned_conversation_ids).pluck(:display_id) }
  end

  def create
    # Inserts first, so a concurrent pin of the same conversation finds the row instead of failing.
    current_user_pins.create_or_find_by!(conversation: @conversation)
    head :ok
  end

  def destroy
    current_user_pins.find_by(conversation: @conversation)&.destroy!
    head :ok
  end

  private

  def current_user_pins
    Current.user.conversation_pins.where(account: Current.account)
  end
end
