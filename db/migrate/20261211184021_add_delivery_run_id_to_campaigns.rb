class AddDeliveryRunIdToCampaigns < ActiveRecord::Migration[8.0]
  def change
    add_column :campaigns, :delivery_run_id, :string
  end
end
