class CustomExceptions::MessageReactionError < CustomExceptions::Base
  def message
    I18n.t("errors.message_reaction.#{@data[:reason]}")
  end

  def http_status
    :unprocessable_entity
  end
end
