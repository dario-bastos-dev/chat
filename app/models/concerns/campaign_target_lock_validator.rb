# processed_deliveries holds contact ids or conversation ids, depending on the campaign target. Switching the
# target after a delivery would compare the reached ids against the other kind of record: the people already
# reached would get the campaign again, and the progress would count the wrong records.
class CampaignTargetLockValidator < ActiveModel::Validator
  def validate(campaign)
    return if campaign.processed_deliveries_in_database.blank?
    return unless campaign.will_save_change_to_audience?
    return if saved_target_type(campaign) == campaign.audience_target_type

    campaign.errors.add(:audience, 'cannot switch between contacts and conversations after the campaign started sending')
  end

  private

  # A blank campaign reads the stored audience with the same normalization as the campaign itself.
  def saved_target_type(campaign)
    Campaign.new(audience: campaign.audience_in_database).audience_target_type
  end
end
