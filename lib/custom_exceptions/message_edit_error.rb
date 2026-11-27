class CustomExceptions::MessageEditError < CustomExceptions::Base
  def message
    I18n.t("errors.message_edit.#{@data[:reason]}")
  end

  def http_status
    :unprocessable_entity
  end
end
