# Voice calls through the instance's own WhatsApp session, served by the EvoGO VoIP stack
# (CALL_VOIP_ENABLED on the EvoGO server). The audio never passes through Chatwoot: the agent's
# browser opens the call's stream straight on EvoGO, authorized by a short-lived stream token.
module Enterprise::Whatsapp::Providers::EvolutionGoService
  # EvoGO accepts stream tokens of up to 10 minutes; the browser opens the stream right after the
  # dial, so a short one leaves little use in a leaked URL.
  STREAM_TOKEN_TTL = 2.minutes

  # Returns the raw response so the caller can tell EvoGO's refusals apart (501 VoIP off,
  # 422 not on WhatsApp, 429 invalid-number breaker) and say why to the agent.
  def dial_call(recipient)
    evolution_request(
      :post,
      "#{api_base_url}/call/dial",
      headers: instance_headers,
      body: { number: format_recipient_jid(recipient) }.to_json,
      timeout: 15
    )
  end

  # Answers a received call. EvoGO starts its media on answer, so the agent's stream must be open
  # by then or the start of the conversation is lost.
  def answer_call(call_id)
    call_action('answer', call_id: call_id)
  end

  # Declines a received call that is still ringing; the caller's phone stops ringing.
  def reject_call(call_id, call_creator)
    call_action('reject', call_id: call_id, call_creator: call_creator)
  end

  # A 404 means EvoGO no longer holds the call, which is what a hangup wants.
  def hangup_call(call_id)
    response = evolution_request(
      :post,
      "#{api_base_url}/call/hangup",
      headers: instance_headers,
      body: { callId: call_id }.to_json,
      timeout: 15
    )
    return true if response.success? || response.code == 404

    Rails.logger.error "[EVOLUTION_GO CALL] Hangup failed: #{response.code} - #{response.body}"
    false
  end

  # Ids of the calls EvoGO holds in memory, or nil when it could not be asked.
  def active_call_ids
    response = evolution_request(:get, "#{api_base_url}/call/active", headers: instance_headers, timeout: 15)
    unless response.success?
      Rails.logger.error "[EVOLUTION_GO CALL] Active calls failed: #{response.code} - #{response.body}"
      return nil
    end

    Array(response.parsed_response['calls']).pluck('callId')
  end

  # The stream token is EvoGO's per-call HMAC of the instance token, so the browser gets access
  # to this call's audio and never to the instance token itself.
  def call_stream_url(call_id)
    expires_at = STREAM_TOKEN_TTL.from_now.to_i
    signature = OpenSSL::HMAC.hexdigest('SHA256', instance_token, "#{call_id}.#{expires_at}")

    "#{public_websocket_base_url}/call/stream/#{call_id}?#{{ streamToken: "#{expires_at}.#{signature}" }.to_query}"
  end

  private

  def call_action(action, call_id:, call_creator: nil)
    response = evolution_request(
      :post,
      "#{api_base_url}/call/#{action}",
      headers: instance_headers,
      body: { callId: call_id, callCreator: call_creator }.compact.to_json,
      timeout: 15
    )
    return true if response.success?

    Rails.logger.error "[EVOLUTION_GO CALL] #{action} failed: #{response.code} - #{response.body}"
    false
  end

  # Chatwoot may reach the API on an internal address (a Docker network) that the agent's browser
  # cannot, so the browser-facing address can be set apart.
  def public_websocket_base_url
    base = ENV.fetch('EVOLUTIONGO_PUBLIC_URL', nil).presence&.chomp('/') || api_base_url
    base.sub(/\Ahttp/, 'ws')
  end
end
