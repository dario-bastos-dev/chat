# Excluir um usuario mantem as mensagens que ele agendou: elas continuam sendo
# enviadas na conversa, sem autor, como ja acontece com as mensagens enviadas.
class AllowScheduledMessagesWithoutCreator < ActiveRecord::Migration[8.0]
  def change
    change_column_null :scheduled_messages, :created_by_id, true
  end
end
