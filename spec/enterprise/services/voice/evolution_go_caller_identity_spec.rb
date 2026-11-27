require 'rails_helper'

RSpec.describe Voice::EvolutionGoCallerIdentity do
  let(:channel) do
    create(
      :channel_whatsapp,
      provider: 'evolution_go',
      provider_config: { 'instance_token' => 'instance-token', 'instance_id' => 'instance-id', 'connected' => true },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end
  let(:inbox) { channel.inbox }

  it 'looks up the phone of a LID-only caller once, even when no message paired it' do
    allow(Channel::WhatsappLidMapping).to receive(:find_by).and_call_original

    identity = described_class.new(inbox: inbox, data: { 'CallCreator' => '27041265119351:12@lid' }).perform

    expect(identity).to eq(source_ids: ['27041265119351'],
                           contact_attributes: { name: '27041265119351', identifier: '27041265119351@lid' })
    expect(Channel::WhatsappLidMapping).to have_received(:find_by).once
  end
end
