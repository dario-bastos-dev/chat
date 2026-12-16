json.id @call.id
json.call_id @call.provider_call_id
json.provider @call.provider
json.status @call.display_status
json.conversation_id @conversation.display_id
json.message_id @call.message_id
json.recording_enabled @call.recording_enabled?
json.stream_url @stream_url
