# Eventos do ciclo de vida do negocio. Kanban em tempo real, automacoes,
# webhooks e notificacoes reagem a eles pelos listeners.
module DealEvents
  extend ActiveSupport::Concern
  include Events::Types

  included do
    # Ligado pelo import de CSV: centenas de negocios atribuidos de uma vez
    # viravam uma notificacao (e um push/e-mail) por negocio para cada responsavel.
    attr_accessor :skip_assignee_notification

    after_create_commit :dispatch_create_event
    after_update_commit :dispatch_update_event
    after_destroy_commit :dispatch_destroy_event
  end

  private

  def dispatch_create_event
    Rails.configuration.dispatcher.dispatch(DEAL_CREATED, Time.zone.now, deal: self)
    dispatch_assignee_changed_event if previous_changes.key?('assignee_id')
  end

  def dispatch_update_event
    # `as_json` e obrigatorio aqui: previous_changes carrega o BigDecimal de
    # `value`, e o Sidekiq recusa argumentos que nao sejam tipos nativos de
    # JSON, fazendo a atualizacao inteira estourar ao enfileirar o evento.
    Rails.configuration.dispatcher.dispatch(
      DEAL_UPDATED, Time.zone.now,
      deal: self, changed_attributes: previous_changes.as_json
    )

    # Dispatch specific events based on what changed
    dispatch_status_event if previous_changes.key?('status')
    dispatch_stage_changed_event(previous_changes['stage_id']&.first, stage_id) if previous_changes.key?('stage_id')
    dispatch_assignee_changed_event if previous_changes.key?('assignee_id')
  end

  def dispatch_destroy_event
    Rails.configuration.dispatcher.dispatch(DEAL_DELETED, Time.zone.now, deal: self)
  end

  def dispatch_status_event
    dispatch_won_event if status == 'won'
    dispatch_lost_event if status == 'lost'
  end

  def dispatch_stage_changed_event(from_stage_id, to_stage_id)
    Rails.configuration.dispatcher.dispatch(
      DEAL_STAGE_CHANGED, Time.zone.now,
      deal: self, from_stage_id: from_stage_id, to_stage_id: to_stage_id
    )
  end

  # A decisao de notificar e tomada aqui porque `Current.user` so existe na
  # requisicao: o listener roda num job, onde ele ja foi perdido.
  def dispatch_assignee_changed_event
    Rails.configuration.dispatcher.dispatch(
      DEAL_ASSIGNEE_CHANGED, Time.zone.now,
      deal: self, notifiable_assignee_change: notifiable_assignee_change?, performed_by: Current.user
    )
  end

  # Quem atribui o negocio a si mesmo (inclusive ao cria-lo) nao precisa ser avisado.
  def notifiable_assignee_change?
    return false if assignee_id.blank?
    return false if skip_assignee_notification

    Current.user&.id != assignee_id
  end

  def dispatch_won_event
    Rails.configuration.dispatcher.dispatch(
      DEAL_WON, Time.zone.now,
      deal: self, won_at: won_at
    )
  end

  def dispatch_lost_event
    Rails.configuration.dispatcher.dispatch(
      DEAL_LOST, Time.zone.now,
      deal: self, lost_reason: lost_reason
    )
  end

  def dispatch_rotting_event
    Rails.configuration.dispatcher.dispatch(
      DEAL_ROTTING, Time.zone.now,
      deal: self, days_inactive: last_activity_at.present? ? (Time.current - last_activity_at).to_i / 1.day : 0
    )
  end
end
