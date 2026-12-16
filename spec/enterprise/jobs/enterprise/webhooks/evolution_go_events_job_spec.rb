require 'rails_helper'

RSpec.describe Webhooks::EvolutionGoEventsJob do
  let(:channel) do
    create(
      :channel_whatsapp,
      provider: 'evolution_go',
      provider_config: { 'instance_token' => 'token', 'instance_id' => 'id' },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end
  let(:lock_manager) { instance_double(Redis::LockManager, lock: true, unlock: true) }
  let(:call_service) { instance_double(Voice::EvolutionGoIncomingCallService, perform: nil) }

  before do
    allow(Redis::LockManager).to receive(:new).and_return(lock_manager)
    allow(Voice::EvolutionGoIncomingCallService).to receive(:new).and_return(call_service)
  end

  it 'hands a call event to the incoming call service, locked on the call' do
    described_class.perform_now(
      'event' => 'CallOffer', 'channel_id' => channel.id, 'data' => { 'CallID' => 'CALL1', 'CallCreator' => '5527999990000@s.whatsapp.net' }
    )

    expect(Voice::EvolutionGoIncomingCallService).to have_received(:new).with(
      inbox: channel.inbox, event: 'CallOffer', data: hash_including('CallID' => 'CALL1', 'CallCreator' => '5527999990000@s.whatsapp.net')
    )
    expect(call_service).to have_received(:perform)
    expect(lock_manager).to have_received(:lock).with(format(Redis::Alfred::EVOLUTION_GO_CALL_MUTEX, inbox_id: channel.inbox.id, call_id: 'CALL1'),
                                                      anything)
  end

  it 'ignores a call event without a call id' do
    described_class.perform_now('event' => 'CallRelayLatency', 'channel_id' => channel.id, 'data' => {})

    expect(Voice::EvolutionGoIncomingCallService).not_to have_received(:new)
  end
end
