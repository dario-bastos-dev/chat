# Serve a ordem manual do Kanban (posicao dentro da etapa) e a busca do topo da
# etapa, feita a cada negocio que entra nela.
class AddStagePositionIndexToDeals < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    add_index :deals, [:stage_id, :position], name: 'idx_deals_stage_position', algorithm: :concurrently
  end
end
