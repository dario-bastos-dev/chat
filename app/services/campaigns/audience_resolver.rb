# Resolves who a campaign reaches from its selected labels and CRM pipeline stages.
#
# Within each group one match is enough (any of the labels, any of the stages); across the groups
# both must match: label "VIP" + stage "Proposal" reaches only the VIPs with a deal in Proposal.
# An empty group does not filter, and with neither group there is no audience.
#
# A stage always belongs to the contact: the "conversations" target takes the open conversations
# of the inbox whose contact has a deal in the stage, even when the conversation is not linked to it.
#
# An assignee narrows that audience to the leads of one agent and never makes an audience on its own.
# A contact has no owner, so the lead belongs to whoever is assigned to its deal, for both targets:
# the same deal must be in the selected stages, or be open when no stage is selected.
class Campaigns::AudienceResolver
  pattr_initialize [:account!, :inbox_id, :target_type, :label_ids, :stage_ids, :assignee_id]

  def self.for_campaign(campaign)
    new(
      account: campaign.account,
      inbox_id: campaign.inbox_id,
      target_type: campaign.audience_target_type,
      label_ids: campaign.audience_ids('Label'),
      stage_ids: campaign.audience_ids('Stage'),
      assignee_id: campaign.audience_assignee_id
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
    scope = scope.where(contact_column => deals.select(:contact_id)) if stage_ids.present? || assignee_id.present?
    scope
  end

  def label_titles
    account.labels.where(id: label_ids).pluck(:title)
  end

  # A stage has no deal status filter, so it reaches the same deals the CRM board shows in its
  # column, won and lost ones included.
  def deals
    scope = stage_ids.present? ? account.deals.where(stage_id: stage_ids) : account.deals.open_deals
    scope = scope.where(assignee_id: assignee_id) if assignee_id.present?
    scope
  end
end
