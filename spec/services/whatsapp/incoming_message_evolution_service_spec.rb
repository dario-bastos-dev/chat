require 'rails_helper'

describe Whatsapp::IncomingMessageEvolutionService do
  let(:channel) do
    create(
      :channel_whatsapp,
      provider: 'evolution',
      provider_config: { 'instance_name' => 'instance' },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end
  let(:inbox) { channel.inbox }
  let(:agent) { create(:user, account: inbox.account) }

  def receive_message(id:, from_me:)
    params = {
      'event' => 'messages.upsert',
      'data' => {
        'key' => { 'remoteJid' => '5511988887777@s.whatsapp.net', 'fromMe' => from_me, 'id' => id },
        'pushName' => 'Alex',
        'message' => { 'conversation' => 'hello there' },
        'messageType' => 'conversation',
        'messageTimestamp' => Time.current.to_i
      }
    }
    described_class.new(inbox: inbox, params: params).perform
    inbox.messages.find_by!(source_id: id)
  end

  it 'does not credit a message sent outside the dashboard to the conversation assignee' do
    received = receive_message(id: 'received', from_me: false)
    received.conversation.update!(assignee: agent)

    echo = receive_message(id: 'echo', from_me: true)

    expect(echo.conversation).to eq(received.conversation)
    expect(echo).to be_outgoing
    expect(echo.sender).to be_nil
    expect(echo.content_attributes['external_echo']).to be(true)
  end

  it 'credits a received message to the contact' do
    received = receive_message(id: 'received', from_me: false)

    expect(received.sender).to eq(received.conversation.contact)
    expect(received.content_attributes).not_to have_key('external_echo')
  end
end
