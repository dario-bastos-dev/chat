# Handles EvoGO's CALL webhooks for an Evolution GO inbox: an offer rings the agents in the
# dashboard, and EvoGO's view of the pickup and the end keeps the Call record right even when no
# browser reports it. EvoGO sends whatsmeow's call events as they are, so `data` carries the Go
# field names (CallID, CallCreator, CallCreatorAlt, GroupJID, Reason).
class Voice::EvolutionGoIncomingCallService
  # The phone gives up on an unanswered call within about a minute; past that, the terminate that
  # overtook its offer is no longer waiting for one.
  TERMINATE_TOMBSTONE_TTL = 2.minutes

  pattr_initialize [:inbox!, :event!, :data!]

  def perform
    return if call_id.blank?

    case event
    when 'CallOffer' then ring
    when 'CallAccept' then accepted
    when 'CallTerminate' then terminated
    end
  end

  private

  def call_id
    data['CallID']
  end

  def call
    @call ||= Call.evolution_go.find_by(inbox_id: inbox.id, provider_call_id: call_id)
  end

  def ring
    return unless ringable?

    identity = Voice::EvolutionGoCallerIdentity.new(inbox: inbox, data: data)
    created = Voice::InboundCallBuilder.perform!(
      inbox: inbox, call_sid: call_id, provider: :evolution_go, caller: identity.perform,
      extra_meta: { 'call_creator' => identity.call_creator }
    )

    mark_conversation_ringing(created)
    broadcast_incoming(created)
    Voice::EvolutionGoCallWatchdogJob.set(wait: Voice::EvolutionGoCallWatchdogJob::CHECK_INTERVAL).perform_later(created.id)
  end

  # Calls only ring in the dashboard when an agent could take them, otherwise the phone keeps them
  # as before and nothing is declined: EvoGO answers one person, so not a group call; the inbox may
  # have inbound calls off; and a server without VoIP sends the offer but cannot answer it, where
  # an agent's failed answer would even decline the caller. Unknown VoIP still rings.
  # A retried offer finds the call it already rang for.
  def ringable?
    return false if data['GroupJID'].present? || !inbox.channel.inbound_calls_enabled?
    return false if call.present? || terminated_before_offer?

    inbox.channel.provider_service.voip_enabled? != false
  end

  # Only an outbound pickup: a received call is answered by an agent, through
  # Voice::EvolutionGoCallService#answer!.
  def accepted
    return unless call&.outgoing?

    Voice::EvolutionGoCallService.new(call: call).mark_answered!
  end

  def terminated
    return record_terminate_tombstone if call.nil?

    end_reason = accepted_on_phone? ? Voice::EvolutionGoCallService::ACCEPTED_ELSEWHERE : 'remote_end'
    Voice::EvolutionGoCallService.new(call: call).finish!(end_reason)
  end

  # EvoGO is told the call ended here when the account's phone, or another linked device, takes it.
  def accepted_on_phone?
    call.incoming? && call.ringing? && data['Reason'] == Voice::EvolutionGoCallService::ACCEPTED_ELSEWHERE
  end

  # EvoGO delivers webhooks concurrently, so a caller who hangs up at once can have the terminate
  # handled before the offer.
  def record_terminate_tombstone
    Redis::Alfred.setex(tombstone_key, '1', TERMINATE_TOMBSTONE_TTL.to_i)
  end

  def terminated_before_offer?
    Redis::Alfred.get(tombstone_key).present?
  end

  def tombstone_key
    format(Redis::Alfred::EVOLUTION_GO_CALL_TERMINATE_TOMBSTONE, call_id: call_id)
  end

  def mark_conversation_ringing(ringing_call)
    conversation = ringing_call.conversation
    conversation.update!(
      additional_attributes: (conversation.additional_attributes || {}).merge(
        'call_status' => ringing_call.display_status, 'call_direction' => ringing_call.direction_label
      )
    )
  end

  # The conversation's assignee if they can take it, else every agent of the inbox online and taking
  # calls, as with WhatsApp Cloud calls.
  def broadcast_incoming(ringing_call)
    contact = ringing_call.contact
    payload = {
      event: 'voice_call.incoming',
      data: {
        account_id: inbox.account_id, id: ringing_call.id, call_id: ringing_call.provider_call_id, provider: ringing_call.provider,
        conversation_id: ringing_call.conversation.display_id, inbox_id: inbox.id, direction: ringing_call.direction_label,
        recording_enabled: ringing_call.recording_enabled?,
        caller: { name: contact.name, phone: contact.phone_number, avatar: contact.avatar_url }
      }
    }
    Voice::RingRecipients.new(inbox: inbox, conversation: ringing_call.conversation).agents.each do |agent|
      ActionCable.server.broadcast(agent.pubsub_token, payload)
    end
  end
end
