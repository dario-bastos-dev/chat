# Restarts WhatsApp campaigns left processing with nobody sending: a lost step job, or a worker restart
# that killed the sender. The new delivery run picks up after the recipients already reached, and a step
# of the old run that turns up late stops on the replaced run id. SMS campaigns are left alone: they
# keep no progress, so starting them again would resend to everyone.
class Campaigns::RestartStalledDeliveriesJob < ApplicationJob
  queue_as :scheduled_jobs

  # How long past its cadence a campaign may go without reaching a recipient: room for a slow send and
  # a busy queue. A false alarm only opens a new run, which replaces the old one without double sends.
  STALL_MARGIN = 10.minutes
  STEPPED_INBOX_TYPES = %w[Whatsapp API].freeze

  def perform
    Campaign.processing.where(updated_at: ...STALL_MARGIN.ago).includes(:inbox).find_each do |campaign|
      restart(campaign) if stalled?(campaign)
    end
  end

  private

  def stalled?(campaign)
    STEPPED_INBOX_TYPES.include?(campaign.inbox.inbox_type) &&
      campaign.account.feature_enabled?(:campaigns) &&
      campaign.updated_at < (campaign.cadence_interval.seconds + STALL_MARGIN).ago
  end

  def restart(campaign)
    # The lock reloads the campaign: a step, a pause or a stop since the scan keeps it from restarting.
    restarted = campaign.with_lock do
      next false unless campaign.processing? && stalled?(campaign)

      campaign.update!(delivery_run_id: SecureRandom.uuid)
      true
    end
    return unless restarted

    Rails.logger.info "[CAMPAIGN #{campaign.id}] Restarted a stalled delivery"
    Campaigns::SendWhatsappCampaignJob.perform_later(campaign, campaign.delivery_run_id)
  end
end
