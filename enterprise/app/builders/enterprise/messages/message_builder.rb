module Enterprise::Messages::MessageBuilder
  private

  def message_type
    return @message_type if @message_type == 'incoming' && voice_call_inbox? && @params[:content_type] == 'voice_call'

    super
  end

  # Evolution GO inboxes take calls without the voice switch, as soon as the number is connected.
  def voice_call_inbox?
    channel = @conversation.inbox.channel
    channel.try(:voice_enabled?) || channel.try(:provider) == 'evolution_go'
  end
end
