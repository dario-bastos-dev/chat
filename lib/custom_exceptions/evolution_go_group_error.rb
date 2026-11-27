# frozen_string_literal: true

# A WhatsApp group action the agent asked for and that could not be carried out. The message says
# why in the agent's terms; for a refusal from Evolution GO itself it carries the reason it gave.
class CustomExceptions::EvolutionGoGroupError < CustomExceptions::Base
  # Groups are worked only from an Evolution GO inbox that opted in. A contact identifier is set
  # through the contacts API, so a group-looking conversation can sit on any other inbox too.
  def self.ensure_groups_enabled!(inbox)
    raise new(reason: :groups_unsupported) unless inbox.whatsapp? && inbox.channel.provider == 'evolution_go'
    raise new(reason: :groups_disabled) unless inbox.channel.evolution_go_groups_enabled?
  end

  def message
    I18n.t("errors.whatsapp.evolution_go.groups.#{@data[:reason]}", **@data.except(:reason))
  end

  def http_status
    :unprocessable_entity
  end
end
