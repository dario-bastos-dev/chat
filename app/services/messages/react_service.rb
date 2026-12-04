# Reacts to a message on WhatsApp through Evolution GO on behalf of the business. WhatsApp keeps a
# single reaction per participant, so a new emoji replaces the previous one and a blank reaction
# removes it. The stored reaction only changes once WhatsApp accepted it.
class Messages::ReactService
  pattr_initialize [:message!, :reaction!, :reactor!]

  def perform
    emoji = reaction.to_s.strip
    validate!(emoji)
    return message if emoji == current_emoji

    reject!(:provider_failed) unless reacted_on_whatsapp?(emoji)

    message.record_reaction!('emoji' => emoji, 'from_me' => true, 'name' => reactor_name)
    message
  end

  private

  def validate!(emoji)
    reject!(:invalid_reaction) unless reaction.is_a?(String) && (emoji.empty? || Message.reaction_emoji?(emoji))
    reject!(:not_reactable) unless evolution_go_channel? && delivered?
  end

  def delivered?
    (message.incoming? || message.outgoing?) && !message.private? && !message.failed? &&
      !message.deleted && message.source_id.present?
  end

  def current_emoji
    message.business_reaction&.dig('emoji').to_s
  end

  def reacted_on_whatsapp?(emoji)
    channel.react_to_message(message.conversation.whatsapp_chat_id, message.source_id, emoji,
                             from_me: message.outgoing?, participant: participant_jid)
  end

  # In a group WhatsApp identifies a message by its author as well. Our own messages need no
  # participant; a member's message carries the jid recorded when it was ingested.
  def participant_jid
    return unless message.incoming? && message.conversation.contact.whatsapp_group?

    message.content_attributes['sender_jid'].presence
  end

  def evolution_go_channel?
    channel.is_a?(Channel::Whatsapp) && channel.provider == 'evolution_go'
  end

  # An agent reacting from the dashboard, or an agent bot through the API.
  def reactor_name
    reactor.try(:available_name) || reactor.name
  end

  def channel
    message.inbox.channel
  end

  def reject!(reason)
    raise CustomExceptions::MessageReactionError, { reason: reason }
  end
end
