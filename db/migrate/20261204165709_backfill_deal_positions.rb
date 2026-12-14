# Ate aqui nenhum negocio tinha posicao (todos em 0). Para a ordem manual do
# Kanban comecar igual ao que a equipe ja via, cada etapa recebe posicoes
# espacadas na ordem antiga: o negocio criado por ultimo no topo.
# Cada etapa grava na sua propria transacao para nao segurar lock do board todo.
class BackfillDealPositions < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  POSITION_GAP = 1024

  def up
    Deal.distinct.pluck(:stage_id).each do |stage_id|
      ids = Deal.where(stage_id: stage_id).order(created_at: :desc, id: :desc).pluck(:id)
      Deal.transaction do
        ids.each_with_index do |id, index|
          # Uma linha por vez: cada negocio recebe uma posicao diferente.
          Deal.where(id: id).update_all(position: index * POSITION_GAP) # rubocop:disable Rails/SkipsModelValidations
        end
      end
    end
  end

  def down
    # As posicoes antigas eram todas 0 e nao eram lidas por nada.
  end
end
