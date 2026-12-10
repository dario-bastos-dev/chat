module Enterprise::Campaigns::SkippedRecipientService
  def perform
    return unless campaign.tracks_lite_recipients?

    recipient = campaign.campaign_recipients.find_or_create_by!(contact_id: contact.id) do |new_recipient|
      new_recipient.account_id = campaign.account_id
      new_recipient.inbox_id = campaign.inbox_id
    end
    # A contact reached through another of its conversations was not skipped.
    return unless recipient.queued?

    recipient.mark_skipped!(I18n.t("campaigns.recipients.skipped.#{reason}", locale: campaign.account.locale))
  end
end
