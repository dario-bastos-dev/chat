# frozen_string_literal: true

# A WhatsApp group action the agent asked for and that could not be carried out. The message says
# why in the agent's terms; for a refusal from Evolution GO itself it carries the reason it gave.
class CustomExceptions::EvolutionGoGroupError < CustomExceptions::Base
  def message
    I18n.t("errors.whatsapp.evolution_go.groups.#{@data[:reason]}", **@data.except(:reason))
  end

  def http_status
    :unprocessable_entity
  end
end
