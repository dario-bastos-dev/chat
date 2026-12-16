module Enterprise::Webhooks::EvolutionGoEventsJob
  private

  # Per call, so an offer and its terminate delivered together do not race over the same call.
  def process_call_event(channel)
    data = @params[:data].is_a?(Hash) ? @params[:data] : {}
    call_id = data[:CallID]
    return if call_id.blank?

    with_lock(format(Redis::Alfred::EVOLUTION_GO_CALL_MUTEX, inbox_id: channel.inbox.id, call_id: call_id), 30.seconds) do
      Voice::EvolutionGoIncomingCallService.new(inbox: channel.inbox, event: @event.to_s, data: data.to_h.stringify_keys).perform
    end
  end
end
