# Closes an Evolution GO call whose browser went away without reporting the end (a crash, a lost
# network). EvoGO hangs such a call up itself once the audio stream drops; without this its record
# would stay ringing or in progress. EvoGO's list alone does not prove the end, since it can leave
# out a call still going on, and closing that one here would cut the conversation off: while the
# agent's browser reports the call, it is kept.
class Voice::EvolutionGoCallWatchdogJob < ApplicationJob
  queue_as :low

  CHECK_INTERVAL = 1.minute
  # Several of the browser's 30-second heartbeats, which a background tab may send once a minute.
  HEARTBEAT_LIMIT = 3.minutes
  # Bounds the rechecks while EvoGO cannot be asked; a call it still lists ends with its stream.
  UNREACHABLE_LIMIT = 6.hours

  def perform(call_id)
    call = Call.evolution_go.find_by(id: call_id)
    return if call.nil? || call.terminal?

    if call_over?(call)
      Voice::EvolutionGoCallService.new(call: call).finish!(Voice::EvolutionGoCallService::CALL_LOST)
    else
      self.class.set(wait: CHECK_INTERVAL).perform_later(call.id)
    end
  end

  private

  def call_over?(call)
    return false if held_by_browser?(call)

    active_ids = call.inbox.channel.provider_service.active_call_ids
    return call.created_at < UNREACHABLE_LIMIT.ago if active_ids.nil?

    active_ids.exclude?(call.provider_call_id)
  end

  # The heartbeat renews updated_at; a call no agent took yet has no browser to report it.
  def held_by_browser?(call)
    call.accepted_by_agent_id.present? && call.updated_at > HEARTBEAT_LIMIT.ago
  end
end
