# Campaigns had no owner until now. One limited to the leads of an agent was created by that agent (or by
# whoever turned the limit on), so it goes to them. The others keep no owner: only administrators see them.
class BackfillCampaignCreatedBy < ActiveRecord::Migration[8.0]
  def up
    Campaign.where(created_by_id: nil).find_each do |campaign|
      owner_id = campaign.audience_assignee_id
      next if owner_id.blank?

      # Only the owner changes: no validation or callback of an old campaign should run here.
      campaign.update_columns(created_by_id: owner_id) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def down
    # The owner was empty before; the column itself goes away with the previous migration.
  end
end
