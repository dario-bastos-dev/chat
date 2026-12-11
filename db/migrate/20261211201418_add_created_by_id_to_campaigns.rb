class AddCreatedByIdToCampaigns < ActiveRecord::Migration[8.0]
  def change
    add_column :campaigns, :created_by_id, :bigint
    add_index :campaigns, :created_by_id
  end
end
