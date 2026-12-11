class Whatsapp::OneoffCampaignService
  # Campaigns of these inboxes are sent here, one step per recipient, rereading the campaign before each one.
  INBOX_TYPES = %w[Whatsapp API].freeze

  pattr_initialize [:campaign!]

  # Sends the campaign to one recipient and schedules the next one after the cadence, so no worker sleeps
  # between messages and a pause, a stop or a deletion takes effect before the next message. Each start or
  # resume opens a new delivery run (Campaign#mark_processing!); a step of an earlier run stops here.
  def perform(delivery_run_id:, sent_count: 0)
    validate_campaign!
    recipient = claim_next_recipient(delivery_run_id)
    return if recipient.blank?

    deliver_to(recipient)
    # update_columns skips the callback that broadcasts campaign.updated, so the card's counter would freeze
    Dispatcher.dispatch(Events::Types::CAMPAIGN_UPDATED, Time.zone.now, campaign: campaign)

    next_sent_count = sent_count + 1
    return unless continue_after_delivery?(delivery_run_id, next_sent_count)

    schedule_next_step(delivery_run_id, next_sent_count)
  end

  private

  delegate :inbox, to: :campaign
  delegate :channel, to: :inbox

  def validate_campaign_type!
    raise "Invalid campaign #{campaign.id}" unless one_off_campaign?
  end

  def one_off_campaign?
    INBOX_TYPES.include?(campaign.inbox.inbox_type) && campaign.one_off?
  end

  def validate_provider!
    return if campaign.inbox.inbox_type == 'API'

    # valid source for whatsapp campaign
  end

  def validate_feature_flag!
    raise 'WhatsApp campaigns feature not enabled' unless campaign.account.feature_enabled?(:campaigns)
  end

  def validate_campaign!
    validate_campaign_type!
    # validate_provider! # Relaxing this as we want to support other providers/inboxes
    validate_feature_flag!
  end

  def process_contact(contact)
    Rails.logger.info "Processing contact: #{contact.name} (#{contact.phone_number})"

    if contact.phone_number.blank?
      Rails.logger.info "Skipping contact #{contact.name} - no phone number"
      record_skipped_without_phone(contact)
      return
    end

    # Template params only required for WhatsApp Business (not API or Evolution/Evolution GO)
    requires_template = campaign.inbox.inbox_type != 'API' && !%w[evolution evolution_go].include?(channel.provider)
    if campaign.template_params.blank? && requires_template
      Rails.logger.error "Skipping contact #{contact.name} - no template_params found for WhatsApp Business campaign"
      return
    end

    send_whatsapp_template_message(to: contact.phone_number, contact: contact)
  end

  # The lock reloads the campaign, so a pause, a stop or an edit saved since the last step applies here.
  def claim_next_recipient(delivery_run_id)
    campaign.with_lock do
      next unless current_run?(delivery_run_id)

      recipient = pending_recipients.first
      if recipient
        # Recorded before sending: a worker that dies mid-send skips this recipient instead of messaging it twice.
        # Progress bookkeeping only: update! would run the validations and the update callbacks (broadcast,
        # resume trigger) once more for every recipient.
        reached_ids = processed_ids + [recipient.id]
        campaign.update_columns(processed_deliveries: reached_ids, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      else
        campaign.update!(campaign_status: :completed)
      end
      recipient
    end
  end

  # Ends the run here when it should: completes the campaign right after its last recipient, or pauses it
  # once pause_after is reached. True when another step should follow.
  def continue_after_delivery?(delivery_run_id, sent_count)
    campaign.with_lock do
      next false unless current_run?(delivery_run_id)

      if pending_recipients.none?
        campaign.update!(campaign_status: :completed)
        false
      elsif campaign.pause_after.present? && sent_count >= campaign.pause_after
        campaign.update!(campaign_status: :paused)
        Rails.logger.info "[CAMPAIGN #{campaign.id}] Paused after #{sent_count} deliveries"
        false
      else
        true
      end
    end
  end

  # The cadence is the shortest gap between two messages, not the exact one. Sidekiq moves due scheduled
  # jobs onto their queue every few seconds (about 2.5 s late on average), and the low queue only runs once
  # the higher-priority queues are empty, so a busy instance stretches the gap further; it never shortens it.
  def schedule_next_step(delivery_run_id, sent_count)
    Campaigns::SendWhatsappCampaignJob.set(wait: campaign.cadence_interval.seconds).perform_later(campaign, delivery_run_id, sent_count)
  end

  def current_run?(delivery_run_id)
    campaign.processing? && campaign.delivery_run_id == delivery_run_id
  end

  # In a stable order, so each step picks up after the recipients already reached.
  def pending_recipients
    audience_scope.where.not(id: processed_ids).order(:id)
  end

  def audience_scope
    audience = Campaigns::AudienceResolver.for_campaign(campaign)
    return audience.contacts unless audience.target_conversations?

    # A campaign speaks to one person, and a group jid is a usable address, so groups are kept
    # out of the audience entirely: leaving them in the scope would also count them as sent.
    # The contacts target needs no equivalent, since a group carries no phone number.
    audience.conversations.where.not(contact_id: campaign.account.contacts.whatsapp_groups)
  end

  def processed_ids
    campaign.processed_deliveries || []
  end

  def deliver_to(recipient)
    if recipient.is_a?(Conversation)
      process_conversation(recipient)
    else
      process_contact(recipient)
    end
  end

  def record_skipped_without_phone(contact)
    Campaigns::SkippedRecipientService.new(campaign: campaign, contact: contact, reason: :missing_phone_number).perform
  end

  def process_conversation(conversation)
    contact = conversation.contact
    to_phone = conversation.contact_inbox&.source_id.presence || contact.phone_number
    Rails.logger.info "Processing conversation: #{conversation.id} for contact: #{contact.name} (#{to_phone})"

    if to_phone.blank?
      Rails.logger.info "Skipping conversation #{conversation.id} - no phone number"
      record_skipped_without_phone(contact)
      return
    end

    requires_template = campaign.inbox.inbox_type != 'API' && !%w[evolution evolution_go].include?(channel.provider)
    if campaign.template_params.blank? && requires_template
      Rails.logger.error "Skipping conversation #{conversation.id} - no template_params found for WhatsApp Business campaign"
      return
    end

    send_whatsapp_template_message(to: to_phone, contact: contact, conversation: conversation)
  end

  def send_whatsapp_template_message(to:, contact:, conversation: nil)
    # API inbox type uses simple messages
    if campaign.inbox.inbox_type == 'API'
      create_api_message(contact, conversation)
      return
    end

    # Evolution / Evolution GO (WhatsApp Lite) uses simple messages, not templates
    if %w[evolution evolution_go].include?(channel.provider)
      send_lite_whatsapp_message(to: to, contact: contact, conversation: conversation)
      return
    end

    # Process Liquid variables in template_params per contact
    liquid_processor = Whatsapp::LiquidTemplateProcessorService.new(campaign: campaign, contact: contact)
    processed_template_params = liquid_processor.process_template_params(campaign.template_params)

    if processed_template_params.nil?
      Rails.logger.info "Skipping contact #{contact.name} - liquid variables resolved to blank values"
      return
    end

    # WhatsApp Business uses templates
    processor = Whatsapp::TemplateProcessorService.new(
      channel: channel,
      template_params: processed_template_params
    )

    name, namespace, lang_code, processed_parameters = processor.call

    return if name.blank?

    # Create local conversation and message so the campaign shows up in Chatwoot
    conversation = find_or_create_campaign_conversation(contact: contact, to: to, conversation: conversation)
    message = create_campaign_message(conversation: conversation, contact: contact)

    message_id = channel.send_template(to, {
                                         name: name,
                                         namespace: namespace,
                                         lang_code: lang_code,
                                         parameters: processed_parameters
                                       }, message)

    if message_id.present?
      Rails.logger.info "[WHATSAPP BUSINESS CAMPAIGN] ✅ Message sent to #{to}. ID: #{message_id}"
      message.update!(source_id: message_id)
    else
      Rails.logger.error "[WHATSAPP BUSINESS CAMPAIGN] ❌ Failed to send message to #{to}"
      message.update!(status: :failed, external_error: 'Failed to send template message via WhatsApp Business')
    end

  rescue StandardError => e
    Rails.logger.error "Failed to send WhatsApp template message to #{to}: #{e.message}"
    Rails.logger.error "Backtrace: #{e.backtrace.first(5).join("\n")}"
    # continue processing remaining contacts
    nil
  end

  # Infer Chatwoot file_type from a blob's content_type
  def infer_file_type(blob)
    explicit_type = campaign.trigger_rules&.dig('attachment_file_type')
    return explicit_type.to_sym if explicit_type.present? && %w[image audio video file].include?(explicit_type.to_s)

    content_type = blob.content_type.to_s
    case content_type
    when /\Aimage\// then :image
    when /\Aaudio\// then :audio
    when /\Avideo\// then :video
    else :file
    end
  end

  def send_lite_whatsapp_message(to:, contact:, conversation: nil)
    Rails.logger.info "[WHATSAPP LITE CAMPAIGN] Sending message to #{to} via #{channel.provider}"
    
    if conversation.nil?
      # Reuse whatever contact_inbox the contact already has here: incoming messages may have
      # created it under a LID source_id, and keying on the phone would fork a second one.
      contact_inbox = campaign.inbox.contact_inboxes.find_by(contact: contact) ||
                      ContactInbox.find_or_create_by!(
                        contact: contact,
                        inbox: campaign.inbox,
                        source_id: to.to_s.gsub(/^\+/, '')
                      )
      conversation = Conversation.where(
        contact_id: contact.id,
        inbox_id: campaign.inbox.id
      ).where.not(status: :resolved).order(created_at: :desc).first

      conversation ||= Conversation.create!(
        contact_id: contact.id,
        inbox_id: campaign.inbox.id,
        account: campaign.account,
        contact_inbox: contact_inbox
      )
    end
    
    conversation.update!(campaign: campaign)
    
    # Build message with a temporary source_id so the after_create_commit
    # SendReplyJob guard (message.source_id.present?) skips re-sending —
    # we already send directly below.
    message = conversation.messages.create!(
      account: campaign.account,
      inbox: campaign.inbox,
      message_type: :outgoing,
      content: campaign.message,
      additional_attributes: { campaign_id: campaign.id },
      source_id: "campaign_pending_#{campaign.id}_#{SecureRandom.hex(4)}"
    )
    
    if campaign.attachments.attached?
      Rails.logger.info "[WHATSAPP LITE CAMPAIGN] Campaign has attachments. Attaching to message..."
      campaign.attachments.each do |active_storage_attachment|
        blob = active_storage_attachment.blob
        next unless blob
        
        Rails.logger.info "[WHATSAPP LITE CAMPAIGN] Attaching blob #{blob.id}..."
        
        # Safely update metadata
        current_metadata = blob.metadata || {}
        blob.update_columns(metadata: current_metadata.merge(analyzed: true)) if current_metadata[:analyzed].blank?
        
        begin
          message_attachment = message.attachments.create!(
            account_id: campaign.account_id,
            file_type: infer_file_type(blob)
          )
          message_attachment.file.attach(blob)
          
          if message_attachment.file.blob
            current_message_metadata = message_attachment.file.blob.metadata || {}
            message_attachment.file.blob.update_columns(metadata: current_message_metadata.merge(analyzed: true))
          else
            Rails.logger.error "[WHATSAPP LITE CAMPAIGN] ❌ message_attachment.file.blob is nil after attach!"
          end
        rescue StandardError => e
          Rails.logger.error "[WHATSAPP LITE CAMPAIGN] ❌ Failed to attach blob #{blob.id}: #{e.message}"
        end
      end
    end

    Rails.logger.info "[WHATSAPP LITE CAMPAIGN] Reloading message..."
    # Reload to pick up the persisted attachments association
    message.reload

    Rails.logger.info "[WHATSAPP LITE CAMPAIGN] Sending via provider service..."
    # Send via Provider Service (Evolution or Evolution GO)
    phone_number = to.to_s.gsub(/^\+/, '')
    message_id = channel.provider_service.send_message(phone_number, message)

    if message_id.present?
      Rails.logger.info "[WHATSAPP LITE CAMPAIGN] ✅ Message sent to #{to}. ID: #{message_id}"
      message.update!(source_id: message_id)
    else
      Rails.logger.error "[WHATSAPP LITE CAMPAIGN] ❌ Failed to send message to #{to}"
      # Evolution GO already stored the reason it gave; only providers that return a bare nil get the generic one.
      message.update!(status: :failed, external_error: "Failed to send message via WhatsApp Lite Provider") unless message.failed?
    end
  rescue StandardError => e
    Rails.logger.error "[WHATSAPP LITE CAMPAIGN] ❌ Error sending to #{to}: #{e.message}"
    Rails.logger.error "[WHATSAPP LITE CAMPAIGN] Backtrace: #{e.backtrace.first(5).join("\n")}"
    message.update!(status: :failed, external_error: "Error: #{e.message}") if message.present?
    nil
  end

  def create_api_message(contact, conversation = nil)
    if conversation.nil?
      conversation = Conversation.where(
        contact_id: contact.id,
        inbox_id: campaign.inbox.id
      ).where.not(status: :resolved).order(created_at: :desc).first

      conversation ||= Conversation.create!(
        contact_id: contact.id,
        inbox_id: campaign.inbox.id,
        account: campaign.account
      )
    end
    conversation.update!(campaign: campaign)
    message = conversation.messages.create!(
      account: campaign.account,
      inbox: campaign.inbox,
      message_type: :outgoing,
      content: campaign.message,
      additional_attributes: { campaign_id: campaign.id },
      source_id: "campaign_pending_#{campaign.id}_#{SecureRandom.hex(4)}"
    )

    if campaign.attachments.attached?
      campaign.attachments.each do |active_storage_attachment|
        blob = active_storage_attachment.blob
        blob.update_columns(metadata: blob.metadata.merge(analyzed: true)) if blob.metadata[:analyzed].blank?
        
        message_attachment = message.attachments.create!(
          account_id: campaign.account_id,
          file_type: infer_file_type(blob)
        )
        message_attachment.file.attach(blob)
        
        message_attachment.file.blob.update_columns(metadata: message_attachment.file.blob.metadata.merge(analyzed: true))
      rescue StandardError => e
        Rails.logger.error "[WHATSAPP API CAMPAIGN] ❌ Failed to attach blob: #{e.message}"
      end
    end
  end

  def find_or_create_campaign_conversation(contact:, to:, conversation: nil)
    return conversation if conversation.present?

    contact_inbox = ContactInbox.find_or_create_by!(
      contact: contact,
      inbox: campaign.inbox,
      source_id: to.to_s.gsub(/^\+/, '')
    )

    conversation = Conversation.where(
      contact_id: contact.id,
      inbox_id: campaign.inbox.id
    ).where.not(status: :resolved).order(created_at: :desc).first

    conversation || Conversation.create!(
      contact_id: contact.id,
      inbox_id: campaign.inbox.id,
      account: campaign.account,
      contact_inbox: contact_inbox
    )
  end

  def create_campaign_message(conversation:, contact:)
    conversation.update!(campaign: campaign)

    # Resolve Liquid variables in the campaign message body for this contact
    resolved_content = Liquid::CampaignTemplateService.new(
      campaign: campaign, contact: contact
    ).call(campaign.message)

    conversation.messages.create!(
      account: campaign.account,
      inbox: campaign.inbox,
      message_type: :outgoing,
      content: resolved_content,
      additional_attributes: { campaign_id: campaign.id },
      source_id: "campaign_pending_#{campaign.id}_#{SecureRandom.hex(4)}"
    )
  end
end
