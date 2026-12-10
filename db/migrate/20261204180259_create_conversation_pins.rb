class CreateConversationPins < ActiveRecord::Migration[8.0]
  def change
    create_table :conversation_pins do |t|
      t.bigint :account_id, null: false
      t.bigint :user_id, null: false
      t.bigint :conversation_id, null: false
      t.timestamps
    end

    # The pinned tab and the sidebar count look up pins by account and user.
    add_index :conversation_pins, [:account_id, :user_id, :conversation_id],
              unique: true, name: 'index_conversation_pins_on_account_user_conversation'
    add_index :conversation_pins, :conversation_id
    add_index :conversation_pins, :user_id
  end
end
