# Edits the text of a message already delivered on WhatsApp through Evolution GO. The stored text
# only changes once WhatsApp accepted the edit, so the dashboard never shows a version the contact
# did not receive.
class Messages::EditService
  # WhatsApp rejects edits sent later than this after the original message.
  EDIT_WINDOW = 15.minutes

  pattr_initialize [:message!, :content!]

  def perform
    new_content = content.to_s.strip
    validate!(new_content)
    return message if new_content == message.content

    reject!(:provider_failed) unless edited_on_whatsapp?(new_content)

    message.apply_edit!(new_content)
    message
  end

  private

  def validate!(new_content)
    reject!(:blank_content) if new_content.blank?
    reject!(:not_editable) unless evolution_go_channel? && delivered_by_us? && plain_text?
    reject!(:window_expired) if message.created_at < EDIT_WINDOW.ago
  end

  def delivered_by_us?
    message.outgoing? && !message.private? && !message.failed? && message.source_id.present?
  end

  def plain_text?
    message.content_type == 'text' && !message.deleted && message.attachments.empty?
  end

  def edited_on_whatsapp?(new_content)
    channel.edit_message(message.conversation.whatsapp_chat_id, message.source_id, rendered(new_content))
  end

  def evolution_go_channel?
    channel.is_a?(Channel::Whatsapp) && channel.provider == 'evolution_go'
  end

  # The edit replaces the text WhatsApp shows, so it goes through the same markdown conversion as the send.
  def rendered(new_content)
    Messages::MarkdownRendererService.new(new_content, message.inbox.channel_type, channel).render
  end

  def channel
    message.inbox.channel
  end

  def reject!(reason)
    raise CustomExceptions::MessageEditError, { reason: reason }
  end
end
