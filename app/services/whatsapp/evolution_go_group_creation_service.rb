# Creates a WhatsApp group on an Evolution GO inbox, with the agent's number as its admin, and opens
# the conversation it is worked from. The group is stored the way an incoming group message stores
# it (a contact and contact inbox keyed by the group jid), so the members' replies land in this same
# conversation instead of starting another one.
class Whatsapp::EvolutionGoGroupCreationService
  pattr_initialize [:inbox!, :user!, :name!, :participants!, :description, :message]

  # Returns the conversation and the numbers WhatsApp kept out of the group, who can still be sent
  # the invite link.
  def perform
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :groups_disabled) unless inbox.channel.evolution_go_groups_enabled?

    group_jid = create_group
    describe_group(group_jid)
    roster = Whatsapp::EvolutionGoGroupRoster.new(inbox: inbox, group_info: provider.fetch_group_info(group_jid) || {})
    conversation = open_conversation(group_jid, roster)
    record_activity(conversation, I18n.t('conversations.activity.whatsapp_group.created', user_name: user.name))
    record_activity(conversation, @description_error) if @description_error
    send_first_message(conversation)

    { conversation: conversation, not_added: not_added(roster) }
  end

  private

  def provider
    @provider ||= inbox.channel.provider_service
  end

  def create_group
    group_jid = provider.create_group(name, participants)
    return group_jid if group_jid.to_s.end_with?('@g.us')

    raise CustomExceptions::EvolutionGoGroupError.new(reason: :api_error, error: "unexpected group jid #{group_jid.inspect}")
  end

  # The group already exists by now, so a description WhatsApp refused is told in the conversation
  # instead of failing the whole creation.
  def describe_group(group_jid)
    return if description.blank?

    provider.set_group_description(group_jid, description)
  rescue CustomExceptions::EvolutionGoGroupError => e
    @description_error = I18n.t('conversations.activity.whatsapp_group.description_failed', error: e.message)
  end

  def open_conversation(group_jid, roster)
    contact_inbox = ContactInboxWithContactBuilder.new(
      source_id: group_jid,
      inbox: inbox,
      contact_attributes: { name: name, phone_number: nil, identifier: group_jid }
    ).perform

    ::Conversation.create!(
      account_id: inbox.account_id,
      inbox_id: inbox.id,
      contact_id: contact_inbox.contact_id,
      contact_inbox_id: contact_inbox.id,
      status: :open,
      assignee_id: user.id,
      additional_attributes: roster.known? ? roster.attributes : {}
    )
  end

  def send_first_message(conversation)
    return if message.blank?

    Messages::MessageBuilder.new(user, conversation, { content: message }).perform
  end

  # Without a roster there is nothing to tell who joined from who did not, and Evolution GO did
  # report the group as created with them.
  def not_added(roster)
    return [] unless roster.known?

    participants.reject { |number| roster.includes_phone?(number) }.map { |number| "+#{number}" }
  end

  def record_activity(conversation, content)
    ::Conversations::ActivityMessageJob.perform_later(
      conversation,
      { account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :activity, content: content }
    )
  end
end
