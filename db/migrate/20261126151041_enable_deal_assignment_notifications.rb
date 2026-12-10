# Existing users get deal assignment email and push on, the same default new account users get.
# Each batch commits on its own to avoid holding locks across every user setting.
class EnableDealAssignmentNotifications < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    NotificationSetting.in_batches(of: 1000) do |batch|
      # FlagShihTzu preserves the other flags; a bulk update skips per-row callbacks.
      batch.update_all(NotificationSetting.set_flag_sql(:email_deal_assignment, true)) # rubocop:disable Rails/SkipsModelValidations
      batch.update_all(NotificationSetting.set_flag_sql(:push_deal_assignment, true)) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def down
    # Clearing the flag would also switch it off for users who chose to keep it on.
  end
end
