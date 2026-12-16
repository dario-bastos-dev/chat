require 'rails_helper'

describe Whatsapp::UpdateMessageEvolutionService do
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
  let(:contact) { create(:contact, account: inbox.account, phone_number: '+5511988887777') }
  let(:contact_inbox) { create(:contact_inbox, inbox: inbox, contact: contact, source_id: '5511988887777') }
  let(:evolution) { instance_double(Whatsapp::Providers::EvolutionService) }

  before do
    create(:conversation, account: inbox.account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                          assignee: create(:user, account: inbox.account))
    allow(Whatsapp::Providers::EvolutionService).to receive(:new).and_return(evolution)
    allow(evolution).to receive(:get_base64_from_media_message).and_return(
      'data' => { 'base64' => Base64.strict_encode64(Rails.root.join('spec/assets/avatar.png').binread), 'mimetype' => 'image/png' }
    )
  end

  it 'does not credit media sent outside the dashboard to the conversation assignee' do
    params = {
      'event' => 'messages.update',
      'data' => { 'keyId' => 'media-1', 'remoteJid' => '5511988887777@s.whatsapp.net', 'fromMe' => true, 'status' => 'DELIVERY_ACK' }
    }
    described_class.new(inbox: inbox, params: params).perform

    message = inbox.messages.find_by!(source_id: 'media-1')
    expect(message).to be_outgoing
    expect(message.sender).to be_nil
    expect(message.content_attributes['external_echo']).to be(true)
  end
end
