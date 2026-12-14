# frozen_string_literal: true

# == Schema Information
#
# Table name: deals
#
#  id                :bigint           not null, primary key
#  title             :string(500)      not null
#  status            :string(50)       default("open")
#  lost_reason       :string(255)
#  custom_attributes :jsonb            default({})
#  last_activity_at  :datetime
#  won_at            :datetime
#  lost_at           :datetime
#  position          :integer          default(0)
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  account_id        :bigint           not null
#  pipeline_id       :bigint           not null
#  stage_id          :bigint           not null
#  contact_id        :bigint           not null
#  inbox_id          :bigint
#  assignee_id       :bigint
#
# Indexes
#
#  idx_deals_by_assignee       (account_id,assignee_id,status)
#  idx_deals_by_contact        (contact_id,status)
#  idx_deals_custom_attrs_gin  (custom_attributes) USING gin
#  idx_deals_kanban_listing    (account_id,pipeline_id,stage_id,status)
#  idx_deals_open_only         (account_id,pipeline_id,stage_id) WHERE status = 'open'
#  idx_deals_stage_position    (stage_id,position)
#  index_deals_on_last_activity_at  (last_activity_at)
#  index_deals_on_status       (status)
#

class Deal < ApplicationRecord
  include Labelable
  include DealEvents
  include CustomAttributeFiles
  include DealPositioning

  STATUSES = %w[open won lost].freeze

  belongs_to :account
  belongs_to :pipeline
  belongs_to :stage
  belongs_to :contact
  belongs_to :inbox, optional: true
  belongs_to :assignee, class_name: 'User', optional: true

  has_many :deal_activities, dependent: :destroy
  has_many :conversation_deals, dependent: :destroy
  has_many :conversations, through: :conversation_deals

  validates :title, presence: true, length: { maximum: 500 }
  validates :value, numericality: { greater_than_or_equal_to: 0 }
  validates :account_id, presence: true
  validates :pipeline_id, presence: true
  validates :stage_id, presence: true
  validates :contact_id, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :lost_reason, presence: true, if: -> { status == 'lost' }

  validate :stage_belongs_to_pipeline

  before_validation :normalize_value
  before_validation :set_pipeline_from_stage
  before_validation :sync_status_with_stage_type
  before_save :set_won_or_lost_timestamp
  before_save :update_last_activity_at, if: :will_save_change_to_stage_id?

  scope :open_deals, -> { where(status: 'open') }
  scope :won_deals, -> { where(status: 'won') }
  scope :lost_deals, -> { where(status: 'lost') }
  scope :by_pipeline, ->(pipeline_id) { where(pipeline_id: pipeline_id) }
  scope :by_stage, ->(stage_id) { where(stage_id: stage_id) }
  scope :by_assignee, ->(assignee_id) { where(assignee_id: assignee_id) }
  # Ordem dos cards dentro de cada etapa do Kanban. O `id` desempata: sem ele,
  # negocios com o mesmo valor (import, automacao) podiam trocar de lugar entre
  # as paginas do "carregar mais" e aparecer duplicados ou sumir.
  # Negocio sem ultima atividade conta como o mais antigo: e o mais parado.
  SORT_ORDERS = {
    'last_activity_at_desc' => [arel_table[:last_activity_at].desc.nulls_last, { id: :desc }],
    'last_activity_at_asc' => [arel_table[:last_activity_at].asc.nulls_first, { id: :asc }],
    'created_at_desc' => [{ created_at: :desc, id: :desc }],
    'created_at_asc' => [{ created_at: :asc, id: :asc }],
    'value_desc' => [{ value: :desc, id: :desc }],
    'value_asc' => [{ value: :asc, id: :asc }],
    'manual' => [{ position: :asc, id: :asc }]
  }.freeze
  # Quem acabou de ter atividade (mensagem, mudanca de etapa) fica no topo.
  DEFAULT_SORT = 'last_activity_at_desc'

  scope :sorted_by, ->(key) { order(*SORT_ORDERS.fetch(key.to_s) { SORT_ORDERS[DEFAULT_SORT] }) }

  # Le a coluna de cache direto, como Conversation#cached_label_list_array.
  # `label_list` do acts_as_taggable_on consulta `taggings` a cada chamada, via
  # add_custom_context, mesmo com o cache preenchido — o que dava uma query por
  # negocio na listagem do Kanban.
  def cached_label_list_array
    (cached_label_list || '').split(',').map(&:strip).reject(&:blank?)
  end

  # Check if deal is rotting (no activity for X days)
  def rotting?
    return false unless stage.rotting_days.present?
    return false if last_activity_at.nil?

    last_activity_at < stage.rotting_days.days.ago
  end

  def mark_as_won!
    target_stage = pipeline.stages.find_by(stage_type: 'done')
    if target_stage.present?
      self.stage = target_stage
    end
    self.status = 'won'
    self.won_at = Time.current
    self.lost_at = nil
    self.lost_reason = nil
    save!
  end

  def mark_as_lost!(reason)
    target_stage = pipeline.stages.find_by(stage_type: 'closed')
    if target_stage.present?
      self.stage = target_stage
    end
    self.status = 'lost'
    self.lost_at = Time.current
    self.lost_reason = reason
    self.won_at = nil
    save!
  end

  def mark_as_rotting!
    return if custom_attributes['is_rotting']

    self.custom_attributes['is_rotting'] = true
    save!
    dispatch_rotting_event
  end

  # O evento `deal.stage_changed` sai do after_update_commit, que ja observa a
  # mudanca de stage_id. Despachar aqui tambem duplicava o evento e gerava duas
  # notas de atividade a cada arrasto no Kanban. A ultima atividade so muda
  # quando a etapa muda (update_last_activity_at): reordenar na mesma etapa nao
  # tira o negocio da estagnacao.
  # Sem vizinhos, quem muda de etapa vai para o topo dela (DealPositioning).
  # Na mesma etapa nao ha save: mesmo sem mudancas ele dispararia deal.updated.
  def move_to_stage!(new_stage, previous_deal: nil, next_deal: nil)
    transaction do
      update!(stage: new_stage) if new_stage.id != stage_id
      reposition_between!(previous_deal, next_deal) if previous_deal || next_deal
    end
  end

  def webhook_data
    {
      id: id,
      title: title,
      status: status,
      stage_id: stage_id,
      pipeline_id: pipeline_id,
      contact_id: contact_id,
      assignee_id: assignee_id,
      account_id: account_id,
      last_activity_at: last_activity_at&.to_i,
      created_at: created_at.to_i,
      updated_at: updated_at.to_i
    }
  end

  def push_event_data
    {
      id: id,
      title: title,
      status: status,
      stage_id: stage_id,
      contact_id: contact_id,
      assignee_id: assignee_id
    }
  end

  # Dados do negocio dentro de uma notificacao (ver Notification#primary_actor_payload).
  def notification_push_data
    {
      deal_id: id,
      title: title,
      pipeline_id: pipeline_id,
      stage_name: stage.name,
      contact: { name: contact.name, thumbnail: contact.avatar_url }
    }
  end

  private

  def stage_belongs_to_pipeline
    return unless stage.present? && pipeline.present?
    return if stage.pipeline_id == pipeline_id

    errors.add(:stage, 'must belong to the selected pipeline')
  end

  # A coluna e NOT NULL com default 0 e o campo de valor e opcional no formulario:
  # quando ele vem vazio (ou nem e enviado), o cast decimal entrega nil e o insert
  # estourava com NotNullViolation.
  def normalize_value
    self.value = 0 if value.nil?
  end

  def set_pipeline_from_stage
    return unless stage.present?

    self.pipeline_id = stage.pipeline_id
  end

  def sync_status_with_stage_type
    return unless stage.present?

    case stage.stage_type
    when 'done'
      self.status = 'won'
      self.won_at ||= Time.current
      self.lost_at = nil
      self.lost_reason = nil
    when 'closed'
      self.status = 'lost'
      self.lost_at ||= Time.current
      self.won_at = nil
      self.lost_reason = 'Movido para a etapa Perdido' if lost_reason.blank?
    when 'not_started', 'active'
      self.status = 'open'
      self.won_at = nil
      self.lost_at = nil
      self.lost_reason = nil
    end
  end

  def set_won_or_lost_timestamp
    if status_changed?
      case status
      when 'won'
        self.won_at ||= Time.current
      when 'lost'
        self.lost_at ||= Time.current
      end
    end
  end

  def update_last_activity_at
    self.last_activity_at = Time.current
  end
end
