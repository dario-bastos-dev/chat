# Sends the invite link of a WhatsApp group, in a private conversation, to someone WhatsApp would not
# let the agent add directly. It is the agent who decides to send it: messaging people who do not
# have the number saved counts against it, so it is never done on its own.
class Whatsapp::EvolutionGoGroupInviteService
  pattr_initialize [:group_conversation!, :user!, :phone_number!]

  # Returns the private conversation the link went out in.
  def perform
    raise ActiveRecord::RecordNotFound unless group_conversation.contact.whatsapp_group?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :groups_disabled) unless inbox.channel.evolution_go_groups_enabled?

    link = provider.group_invite_link(group_conversation.contact.identifier)
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :api_error, error: 'missing invite link') if link.blank?

    conversation = private_conversation
    Messages::MessageBuilder.new(user, conversation, { content: invite_text(link) }).perform
    conversation
  end

  private

  def inbox
    group_conversation.inbox
  end

  def provider
    @provider ||= inbox.channel.provider_service
  end

  def private_conversation
    jid = "#{phone_number}@s.whatsapp.net"
    Whatsapp::GroupParticipantConversationService.new(
      group_conversation: group_conversation,
      participant_jid: jid,
      user: user,
      participant_details: { 'jid' => jid, 'phone' => jid }
    ).perform
  end

  # Written in the account's language: it is read by the person invited, not by the agent.
  def invite_text(link)
    I18n.t('conversations.whatsapp.group_invite_message',
           group_name: group_conversation.contact.name, link: link, locale: inbox.account.locale)
  end
end
