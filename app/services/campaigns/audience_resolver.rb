# Resolves who a campaign reaches from its selected labels and CRM pipeline stages.
#
# Within each group one match is enough (any of the labels, any of the stages); across the groups
# both must match: label "VIP" + stage "Proposal" reaches only the VIPs with a deal in Proposal.
# An empty group does not filter, and with neither group there is no audience.
#
# A stage always belongs to the contact: the "conversations" target takes the open conversations
# of the inbox whose contact has a deal in the stage, even when the conversation is not linked to it.
class Campaigns::AudienceResolver
  pattr_initialize [:account!, :inbox_id, :target_type, :label_ids, :stage_ids]

  def self.for_campaign(campaign)
    new(
      account: campaign.account,
      inbox_id: campaign.inbox_id,
      target_type: campaign.audience_target_type,
      label_ids: campaign.audience_ids('Label'),
      stage_ids: campaign.audience_ids('Stage')
    )
  end

  def target_conversations?
    target_type == 'conversations'
  end

  def recipients
    target_conversations? ? conversations : contacts
  end

  def contacts
    filter(account.contacts, contact_column: :id)
  end

  def conversations
    filter(account.conversations.where(inbox_id: inbox_id, status: :open), contact_column: :contact_id)
  end

  private

  def filter(scope, contact_column:)
    return scope.none if label_ids.blank? && stage_ids.blank?

    # Deleted labels leave an empty title list, and tagged_with([]) returns none: the audience
    # shrinks instead of widening to every contact in the stages.
    scope = scope.tagged_with(label_titles, any: true) if label_ids.present?
    scope = scope.where(contact_column => contacts_in_stages) if stage_ids.present?
    scope
  end

  def label_titles
    account.labels.where(id: label_ids).pluck(:title)
  end

  # No deal status filter, so a stage reaches the same deals the CRM board shows in its column, won
  # and lost ones included.
  def contacts_in_stages
    account.deals.where(stage_id: stage_ids).select(:contact_id)
  end
end
