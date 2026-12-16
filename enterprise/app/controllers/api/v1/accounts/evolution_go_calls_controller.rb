# Outbound calls placed through an Evolution GO inbox. The dial and hangup go through the
# backend, which holds the instance token; the audio flows between the agent's browser and EvoGO
# over the stream URL returned here.
class Api::V1::Accounts::EvolutionGoCallsController < Api::V1::Accounts::BaseController
  # EvoGO refuses a dial with these codes, and each has a reason the agent can act on.
  DIAL_ERRORS = {
    400 => 'invalid_number',
    422 => 'not_on_whatsapp',
    429 => 'too_many_invalid_numbers',
    501 => 'voip_disabled'
  }.freeze

  before_action :set_call, only: %i[accept answered heartbeat reject terminate upload_recording]
  before_action :ensure_incoming, only: %i[accept reject]
  before_action :set_conversation, only: :initiate
  before_action :ensure_calling_enabled, only: :initiate
  before_action :ensure_call_recipient, only: :initiate
  before_action :ensure_end_reason, only: :terminate
  before_action :ensure_recording_present, only: :upload_recording
  before_action :ensure_recording_enabled, only: :upload_recording
  before_action :ensure_call_message, only: :upload_recording

  rescue_from Voice::CallErrors::CallFailed, with: :render_call_error
  # 409, as with WhatsApp Cloud calls, so the browser drops its ringing card instead of retrying.
  rescue_from Voice::CallErrors::AlreadyAccepted, with: :render_call_already_accepted
  rescue_from Voice::CallErrors::CallAlreadyEnded, with: :render_call_ended

  def initiate
    response = @inbox.channel.provider_service.dial_call(call_recipient)
    provider_call_id = response.parsed_response['callId'] if response.success?
    return render_dial_error(response) if provider_call_id.blank?

    claim_conversation
    @call = create_call!(provider_call_id)
    Voice::EvolutionGoCallWatchdogJob.set(wait: Voice::EvolutionGoCallWatchdogJob::CHECK_INTERVAL).perform_later(@call.id)
    @stream_url = @inbox.channel.provider_service.call_stream_url(provider_call_id)
  end

  # A received call: the agent takes it, then opens the audio stream on the URL returned here, and
  # only then answers it (answered), so the start of the conversation reaches the stream.
  def accept
    call_service.claim!(Current.user)
    render json: {
      id: @call.id, call_id: @call.provider_call_id, status: @call.display_status,
      recording_enabled: @call.recording_enabled?,
      stream_url: @call.inbox.channel.provider_service.call_stream_url(@call.provider_call_id)
    }
  end

  # Outbound: the contact picked up. Inbound: the agent's stream is open, so EvoGO answers now.
  def answered
    @call.incoming? ? call_service.answer!(Current.user) : call_service.mark_answered!
    render json: { id: @call.id, status: @call.display_status }
  end

  # Sent by the browser that holds the audio stream, so Voice::EvolutionGoCallWatchdogJob keeps the call.
  def heartbeat
    @call.update!(updated_at: Time.current) unless @call.terminal?
    head :ok
  end

  def reject
    call_service.reject!(Current.user)
    render json: { id: @call.id, status: @call.display_status }
  end

  def terminate
    call_service.finish!(end_reason)
    render json: { id: @call.id, status: @call.display_status }
  end

  def upload_recording
    status = @call.message.with_lock { attach_recording_idempotently }
    render json: { id: @call.id, status: status }
  end

  private

  def call_service
    @call_service ||= Voice::EvolutionGoCallService.new(call: @call)
  end

  def ensure_incoming
    return if @call.incoming?

    render_could_not_create_error(I18n.t('errors.whatsapp.evolution_go.calls.not_incoming'))
  end

  def render_call_error(error)
    render_could_not_create_error(error.message)
  end

  def render_call_already_accepted
    render json: { error: I18n.t('errors.whatsapp.calls.already_accepted') }, status: :conflict
  end

  def render_call_ended
    render json: { error: I18n.t('errors.whatsapp.calls.already_ended') }, status: :conflict
  end

  def set_call
    @call = Current.account.calls.evolution_go.find(params[:id])
    authorize @call.conversation, :show?
  end

  def set_conversation
    @conversation = Current.account.conversations.find_by!(display_id: params[:conversation_id])
    authorize @conversation, :show?
    @inbox = @conversation.inbox
  end

  def ensure_calling_enabled
    return if @inbox.channel.try(:evolution_go_calling_enabled?)

    render_could_not_create_error(I18n.t('errors.whatsapp.evolution_go.calls.not_connected'))
  end

  # The conversation is anchored to the exact WhatsApp identity (phone or LID) the messages go to,
  # so the call dials that one. A group is a JID too, and EvoGO only calls one person.
  def ensure_call_recipient
    if call_recipient.blank?
      render_could_not_create_error(I18n.t('errors.whatsapp.evolution_go.missing_number'))
    elsif call_recipient.end_with?('@g.us')
      render_could_not_create_error(I18n.t('errors.whatsapp.evolution_go.calls.group_not_supported'))
    end
  end

  def ensure_end_reason
    return if Voice::EvolutionGoCallService::CLIENT_END_REASONS.include?(end_reason)

    render_could_not_create_error(I18n.t('errors.whatsapp.evolution_go.calls.invalid_end_reason'))
  end

  def ensure_recording_present
    return if params[:recording].present?

    render_could_not_create_error(I18n.t('errors.whatsapp.calls.no_recording'))
  end

  # The browser gates on this too, but a tab loaded before the setting changed still runs the old
  # decision, so storage is refused here as well.
  def ensure_recording_enabled
    return if @call.recording_enabled?

    render_could_not_create_error(I18n.t('errors.whatsapp.calls.recording_disabled'))
  end

  def ensure_call_message
    return if @call.message.present?

    render_could_not_create_error(I18n.t('errors.whatsapp.calls.no_message'))
  end

  def call_recipient
    @call_recipient ||= @conversation.contact_inbox&.source_id.to_s
  end

  def end_reason
    params[:end_reason].presence || 'agent_hangup'
  end

  def render_dial_error(response)
    Rails.logger.error "[EVOLUTION_GO CALL] Dial failed: #{response.code} - #{response.body}"
    reason = DIAL_ERRORS.fetch(response.code, 'dial_failed')
    render_could_not_create_error(I18n.t("errors.whatsapp.evolution_go.calls.#{reason}"))
  end

  # The agent who places the call takes an unassigned conversation, as with WhatsApp Cloud calls.
  def claim_conversation
    @conversation.with_lock do
      @conversation.update!(assignee: Current.user) if @conversation.assigned_entity.nil?
    end
  end

  # Linked to its message in one transaction so the message.created broadcast already carries the call.
  def create_call!(provider_call_id)
    ActiveRecord::Base.transaction do
      call = Current.account.calls.create!(
        provider: :evolution_go, inbox: @inbox, conversation: @conversation, contact: @conversation.contact,
        provider_call_id: provider_call_id, direction: :outgoing, status: 'ringing', accepted_by_agent_id: Current.user.id
      )
      message = Voice::CallMessageBuilder.new(call).perform!
      call.update!(message_id: message.id)
      call
    end
  end

  def attach_recording_idempotently
    return 'already_uploaded' if @call.message.attachments.exists?(file_type: :audio)

    @call.message.attachments.create!(account_id: @call.account_id, file_type: :audio, file: params[:recording])
    'uploaded'
  end
end
