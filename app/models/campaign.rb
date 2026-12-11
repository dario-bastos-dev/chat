# == Schema Information
#
# Table name: campaigns
#
#  id                                 :bigint           not null, primary key
#  audience                           :jsonb
#  campaign_status                    :integer          default("active"), not null
#  campaign_type                      :integer          default("ongoing"), not null
#  description                        :text
#  enabled                            :boolean          default(TRUE)
#  message                            :text             not null
#  scheduled_at                       :datetime
#  started_at                         :datetime
#  completed_at                       :datetime
#  template_params                    :jsonb
#  title                              :string           not null
#  trigger_only_during_business_hours :boolean          default(FALSE)
#  trigger_rules                      :jsonb
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  account_id                         :bigint           not null
#  created_by_id                      :bigint
#  display_id                         :integer          not null
#  inbox_id                           :bigint           not null
#  sender_id                          :integer
#
# Indexes
#
#  index_campaigns_on_account_id       (account_id)
#  index_campaigns_on_campaign_status  (campaign_status)
#  index_campaigns_on_campaign_type    (campaign_type)
#  index_campaigns_on_created_by_id    (created_by_id)
#  index_campaigns_on_inbox_id         (inbox_id)
#  index_campaigns_on_scheduled_at     (scheduled_at)
#
class Campaign < ApplicationRecord
  include UrlHelper
  validates :account_id, presence: true
  validates :inbox_id, presence: true
  validates :title, presence: true
  validate :message_or_attachment_present
  validate :validate_campaign_inbox
  validate :validate_url
  validate :prevent_completed_campaign_from_update, on: :update
  validate :sender_must_belong_to_account
  validate :inbox_must_belong_to_account
  validates_with CampaignTargetLockValidator, on: :update

  def message_or_attachment_present
    return if message.present? || attachments.attached?

    errors.add(:message, 'must be present if no attachments are provided')
  end

  belongs_to :account
  belongs_to :inbox
  belongs_to :sender, class_name: 'User', optional: true
  # Who created the campaign: an agent only sees their own campaigns, an administrator sees them all.
  belongs_to :created_by, class_name: 'User', optional: true

  enum :campaign_type, { ongoing: 0, one_off: 1 }
  # TODO : enabled attribute is unneccessary . lets move that to the campaign status with additional statuses like draft, disabled etc.
  # paused keeps 2 and processing 3: the fork shipped these values before upstream added processing as 2.
  enum :campaign_status, { active: 0, completed: 1, paused: 2, processing: 3 }

  validates :cadence_interval, presence: true, numericality: { greater_than_or_equal_to: 1 }
  validates :pause_after, numericality: { greater_than: 0 }, allow_nil: true

  has_many :conversations, dependent: :nullify, autosave: true
  has_many_attached :attachments

  before_validation :ensure_message_not_nil
  before_validation :ensure_correct_campaign_attributes
  before_update :set_completed_at, if: :marking_completed?
  after_create_commit :load_attributes_created_by_db_triggers
  after_create_commit :dispatch_create_event
  after_update_commit :dispatch_update_event
  after_update_commit :trigger_campaign_if_resumed
  after_destroy_commit :dispatch_destroy_event
  after_commit :set_display_id, unless: :display_id?
  after_destroy_commit :invalidate_filtered_unread_count_filters

  def trigger!
    return unless one_off?
    return unless feature_enabled?
    return unless mark_processing!

    execute_campaign
  end

  def normalized_audience
    return [] if audience.blank?

    if audience.is_a?(Array)
      audience
    elsif audience.is_a?(Hash) && audience.keys.all? { |k| k.to_s =~ /\A\d+\z/ }
      audience.values
    else
      [audience]
    end
  end

  # The Target entry tells whether the campaign reaches the contacts themselves or their open conversations in the inbox.
  def audience_target_type
    normalized_audience.find { |item| item.is_a?(Hash) && item['type'] == 'Target' }&.dig('value') || 'contacts'
  end

  # Ids of the audience entries of one type: 'Label', 'Stage' (a CRM pipeline stage) or 'Assignee' (the agent who owns the leads).
  def audience_ids(type)
    normalized_audience.select { |item| item.is_a?(Hash) && item['type'] == type }.pluck('id')
  end

  def audience_assignee_id
    audience_ids('Assignee').first
  end

  # Does nothing when the audience is not limited to the leads of one agent.
  def assign_audience_to(user_id)
    return if audience_ids('Assignee').empty?

    other_entries = normalized_audience.reject { |item| item['type'] == 'Assignee' }
    self.audience = other_entries + [{ 'type' => 'Assignee', 'id' => user_id }]
  end

  def total_contacts
    return 0 if audience.blank?

    Campaigns::AudienceResolver.for_campaign(self).recipients.count
  end

  def push_event_data
    {
      id: display_id,
      display_id: display_id,
      title: title,
      description: description,
      message: message,
      sender_id: sender_id,
      created_by_id: created_by_id,
      enabled: enabled,
      campaign_status: campaign_status,
      campaign_type: campaign_type,
      scheduled_at: scheduled_at&.to_i,
      trigger_only_during_business_hours: trigger_only_during_business_hours,
      trigger_rules: trigger_rules,
      audience: audience,
      account_id: account_id,
      inbox_id: inbox_id,
      inbox: inbox.present? ? {
        id: inbox.id,
        name: inbox.name,
        channel_type: inbox.channel_type,
        inbox_type: inbox.inbox_type,
        medium: inbox.channel.try(:medium),
        provider: inbox.channel.try(:provider)
      } : nil,
      sender: sender.present? ? {
        id: sender.id,
        name: sender.name,
        available_name: sender.available_name,
        avatar_url: sender.avatar_url,
        type: 'agent'
      } : nil,
      conversations_count: conversations_count,
      total_contacts: total_contacts,
      cadence_interval: cadence_interval,
      pause_after: pause_after
    }
  end

  def conversations_count
    if one_off?
      processed_deliveries.is_a?(Array) ? processed_deliveries.size : conversations.count
    else
      conversations.count
    end
  end

  private

  def feature_enabled?
    account.feature_enabled?(:campaigns)
  end

  def mark_processing!
    # Multiple scheduler jobs can pick the same campaign; lock before flipping status to avoid duplicate sends.
    # A paused campaign is resumed from where it stopped, so it is a valid starting state too.
    # Every start opens a new delivery run, so the steps of an earlier run stop instead of sending alongside it.
    with_lock do
      next if completed? || processing? || scheduled_at > Time.current

      update!(campaign_status: :processing, started_at: started_at || Time.current, delivery_run_id: SecureRandom.uuid)
    end
  end

  def marking_completed?
    will_save_change_to_campaign_status? && completed?
  end

  def set_completed_at
    self.completed_at ||= Time.current
  end

  def ensure_message_not_nil
    self.message ||= ''
  end

  def execute_campaign
    case inbox.inbox_type
    when 'Twilio SMS'
      Twilio::OneoffSmsCampaignService.new(campaign: self).perform
    when 'Sms'
      Sms::OneoffSmsCampaignService.new(campaign: self).perform
    when 'Whatsapp', 'API'
      Campaigns::SendWhatsappCampaignJob.perform_later(self, delivery_run_id)
    end
  end

  def load_attributes_created_by_db_triggers
    obj_from_db = self.class.find(id)
    self[:display_id] = obj_from_db[:display_id]
  end

  def dispatch_create_event
    Dispatcher.dispatch(Events::Types::CAMPAIGN_CREATED, Time.zone.now, campaign: self)
  end

  def dispatch_update_event
    Dispatcher.dispatch(Events::Types::CAMPAIGN_UPDATED, Time.zone.now, campaign: self)
  end

  def dispatch_destroy_event
    Dispatcher.dispatch(Events::Types::CAMPAIGN_DELETED, Time.zone.now, campaign_data: push_event_data)
  end

  def invalidate_filtered_unread_count_filters
    filters_changed = ::Conversations::UnreadCounts::FilteredCountInvalidator.new(account).conversation_changed!
    dispatch_account_cache_invalidated if filters_changed
  end

  def dispatch_account_cache_invalidated
    Rails.configuration.dispatcher.dispatch(ACCOUNT_CACHE_INVALIDATED, Time.zone.now, account: account, cache_keys: account.cache_keys)
  end

  def set_display_id
    reload
  end

  def validate_campaign_inbox
    return unless inbox

    errors.add :inbox, 'Unsupported Inbox type' unless ['Website', 'Twilio SMS', 'Sms', 'Whatsapp', 'API'].include? inbox.inbox_type
  end

  # TO-DO we clean up with better validations when campaigns evolve into more inboxes
  def ensure_correct_campaign_attributes
    return if inbox.blank?

    if ['Twilio SMS', 'Sms', 'Whatsapp', 'API'].include?(inbox.inbox_type)
      self.campaign_type = 'one_off'
      self.scheduled_at ||= Time.now.utc
    else
      self.campaign_type = 'ongoing'
      self.scheduled_at = nil
    end
  end

  def validate_url
    return unless trigger_rules['url']

    use_http_protocol = trigger_rules['url'].starts_with?('http://') || trigger_rules['url'].starts_with?('https://')
    errors.add(:url, 'invalid') if inbox.inbox_type == 'Website' && !use_http_protocol
  end

  def inbox_must_belong_to_account
    return unless inbox

    return if inbox.account_id == account_id

    errors.add(:inbox_id, 'must belong to the same account as the campaign')
  end

  def sender_must_belong_to_account
    return unless sender

    return if account.users.exists?(id: sender.id)

    errors.add(:sender_id, 'must belong to the same account as the campaign')
  end

  def prevent_completed_campaign_from_update
    errors.add :status, 'The campaign is already completed' if completed? && !campaign_status_changed?
  end

  def trigger_campaign_if_resumed
    return unless saved_change_to_campaign_status?
    return unless active? && one_off? && scheduled_at.present? && scheduled_at <= Time.now.utc

    Campaigns::TriggerOneoffCampaignJob.perform_later(self)
  end

  # creating db triggers
  trigger.before(:insert).for_each(:row) do
    "NEW.display_id := nextval('camp_dpid_seq_' || NEW.account_id);"
  end
end
Campaign.include_mod_with('Campaign')
