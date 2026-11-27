class Campaigns::SyncRecipientJob < ApplicationJob
  queue_as :low
  # Two workers syncing a recipient that does not exist yet both try to create it; the one that loses
  # finds it on the retry.
  retry_on ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid, wait: 1.second, attempts: 3

  def perform(message)
    Campaigns::RecipientSyncService.new(message: message).perform
  end
end
