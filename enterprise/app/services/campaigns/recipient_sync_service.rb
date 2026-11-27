# Mirrors a WhatsApp Lite campaign message into its campaign recipient, which the campaign analytics read.
#
# Whatsapp::OneoffCampaignService writes one outgoing message per recipient, keeps a placeholder source_id
# until the provider answers, then stores the provider id or marks the message failed. Delivery receipts
# (Evolution GO) later move the message to delivered and read. The message is read as it stands when the
# job runs, so jobs that run out of order still converge; the recipient only moves forward.
class Campaigns::RecipientSyncService
  PENDING_SOURCE_ID_PREFIX = 'campaign_pending_'.freeze

  pattr_initialize [:message!]

  def perform
    return unless campaign&.tracks_lite_recipients?

    # The provider id and the first receipt land within a second, so two workers can sync this recipient
    # at once. The lock re-reads it, keeping a worker that read it earlier from moving it back to sent.
    recipient.with_lock do
      if message.failed?
        recipient.update_from_whatsapp_status!(status: 'failed', errors: [{ message: message.external_error }])
      elsif accepted_by_provider?
        record_delivery_progress
      end
    end
  end

  private

  def record_delivery_progress
    # A contact skipped in one conversation can still be reached through another one in the inbox.
    recipient.mark_sent!(message.source_id) if recipient.queued? || recipient.skipped?
    recipient.update_from_whatsapp_status!(status: message.status) unless message.sent?
  end

  def campaign
    @campaign ||= message.account.campaigns.find_by(id: message.additional_attributes['campaign_id'])
  end

  def accepted_by_provider?
    message.source_id.present? && !message.source_id.start_with?(PENDING_SOURCE_ID_PREFIX)
  end

  def recipient
    @recipient ||= begin
      conversation = message.conversation
      campaign.campaign_recipients.find_or_create_by!(contact_id: conversation.contact_id) do |new_recipient|
        new_recipient.account_id = message.account_id
        new_recipient.inbox_id = message.inbox_id
        new_recipient.contact_inbox_id = conversation.contact_inbox_id
        new_recipient.message_content = message.content
      end
    end
  end
end
