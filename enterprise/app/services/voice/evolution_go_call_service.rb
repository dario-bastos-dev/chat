# Moves an Evolution GO call through its lifecycle, in either direction. Two sources report on a
# call: the agent's browser, which holds the call's audio stream (closing it hangs the call up),
# and EvoGO's CALL webhooks (Voice::EvolutionGoIncomingCallService). Either may arrive first, so
# every transition is idempotent under the call's row lock. Voice::EvolutionGoCallWatchdogJob
# closes the calls both of them lost track of.
class Voice::EvolutionGoCallService
  # Ends the browser may report; the watchdog adds call_lost. remote_end is the call ending on the
  # WhatsApp side (the contact hung up, declined or never answered); stream_closed is the audio
  # stream dropping or never opening, which can leave the contact's phone ringing.
  CLIENT_END_REASONS = %w[agent_hangup remote_end stream_closed].freeze
  CALL_LOST = 'call_lost'.freeze
  AGENT_REJECTED = 'agent_rejected'.freeze
  # A received call taken on another device of the WhatsApp account, such as its phone.
  ACCEPTED_ELSEWHERE = 'accepted_elsewhere'.freeze
  # Ends after which EvoGO may still hold the call, so it is released there too.
  RELEASE_REASONS = %w[agent_hangup stream_closed].freeze

  pattr_initialize [:call!]

  # Takes a received call for one agent before its audio is set up, so the others stop ringing and
  # a second agent's accept is refused instead of answering the same call twice.
  def claim!(agent)
    call.with_lock do
      raise Voice::CallErrors::CallAlreadyEnded, 'Call already ended' if call.terminal?
      next if call.accepted_by_agent_id == agent.id
      raise Voice::CallErrors::AlreadyAccepted, 'Call already accepted by another agent' if call.accepted_by_agent_id.present?

      call.update!(accepted_by_agent_id: agent.id)
      call.broadcast_voice_call_event(:accepted, accepted_by_agent_id: agent.id)
    end
    call
  end

  # Answers a received call on EvoGO once the claiming agent's stream is open.
  def answer!(agent)
    raise Voice::CallErrors::CallAlreadyEnded, 'Call already ended' if call.terminal?
    raise Voice::CallErrors::CallFailed, I18n.t('errors.whatsapp.evolution_go.calls.not_claimed') if call.accepted_by_agent_id.nil?
    raise Voice::CallErrors::AlreadyAccepted, 'Call claimed by another agent' unless call.accepted_by_agent_id == agent.id
    return call if call.in_progress?

    answered_on_provider = provider_service.answer_call(call.provider_call_id)
    raise Voice::CallErrors::CallFailed, I18n.t('errors.whatsapp.evolution_go.calls.answer_failed') unless answered_on_provider

    mark_answered!
  end

  # An outbound pickup, reported by the browser's first audio frame or by EvoGO's CallAccept.
  def mark_answered!
    call.with_lock do
      next if call.in_progress? || call.terminal?

      update_call!('in_progress', started_at: Time.current)
    end
    call
  end

  def reject!(agent)
    return call if call.terminal?
    raise Voice::CallErrors::AlreadyAccepted, 'Call already answered' if call.in_progress?
    raise Voice::CallErrors::CallFailed, I18n.t('errors.whatsapp.evolution_go.calls.reject_failed') unless reject_on_provider

    call.with_lock do
      next if call.terminal?

      call.update!(accepted_by_agent_id: agent.id) if call.accepted_by_agent_id.nil?
      update_call!('rejected', end_reason: AGENT_REJECTED, meta: ended_meta)
      broadcast_end
    end
    call
  end

  # EvoGO is released before the lock so a slow EvoGO does not hold the row.
  def finish!(end_reason)
    return call if call.terminal?

    release_on_provider if RELEASE_REASONS.include?(end_reason)

    call.with_lock do
      next if call.terminal?

      close_call!(end_reason)
      broadcast_end
    end
    call
  end

  private

  # A received call still ringing is declined; anything else is hung up.
  def release_on_provider
    return reject_on_provider if call.incoming? && !call.in_progress?

    provider_service.hangup_call(call.provider_call_id)
  end

  def reject_on_provider
    provider_service.reject_call(call.provider_call_id, call.meta&.dig('call_creator'))
  end

  # An answered call is completed with its duration, which is unknown for one answered on the
  # phone; one never answered went unanswered.
  def close_call!(end_reason)
    attrs = { end_reason: end_reason, meta: ended_meta }
    if call.in_progress?
      update_call!('completed', **attrs, duration_seconds: (Time.current - call.started_at).to_i)
    elsif end_reason == ACCEPTED_ELSEWHERE
      update_call!('completed', **attrs)
    else
      update_call!('no_answer', **attrs)
    end
  end

  def ended_meta
    (call.meta || {}).merge('ended_at' => Time.zone.now.to_i)
  end

  def broadcast_end
    call.broadcast_voice_call_event(:ended, status: call.display_status, duration_seconds: call.duration_seconds)
  end

  def update_call!(status, **attrs)
    call.update!(status: status, **attrs)
    Voice::CallMessageBuilder.new(call).update_status!(status: status, agent: call.accepted_by_agent,
                                                       duration_seconds: call.duration_seconds)
    conversation = call.conversation
    conversation.update!(
      additional_attributes: (conversation.additional_attributes || {}).merge(
        'call_status' => call.display_status, 'call_direction' => call.direction_label
      )
    )
  end

  def provider_service
    call.inbox.channel.provider_service
  end
end
