# Closes an Evolution GO call whose browser went away without reporting the end (a crash, a lost
# network). EvoGO hangs such a call up itself once the audio stream drops, so a call it no longer
# lists has ended; without this its record would stay ringing or in progress.
class Voice::EvolutionGoCallWatchdogJob < ApplicationJob
  queue_as :low

  CHECK_INTERVAL = 1.minute
  # Bounds the rechecks while EvoGO cannot be asked; a call it still lists ends with its stream.
  UNREACHABLE_LIMIT = 6.hours

  def perform(call_id)
    call = Call.evolution_go.find_by(id: call_id)
    return if call.nil? || call.terminal?

    active_ids = call.inbox.channel.provider_service.active_call_ids
    if call_over?(call, active_ids)
      Voice::EvolutionGoCallService.new(call: call).finish!(Voice::EvolutionGoCallService::CALL_LOST)
    else
      self.class.set(wait: CHECK_INTERVAL).perform_later(call.id)
    end
  end

  private

  def call_over?(call, active_ids)
    return call.created_at < UNREACHABLE_LIMIT.ago if active_ids.nil?

    active_ids.exclude?(call.provider_call_id)
  end
end
