require 'rails_helper'

RSpec.describe Whatsapp::Providers::EvolutionGoService do
  subject(:service) { described_class.new(whatsapp_channel: channel) }

  let(:channel) do
    create(
      :channel_whatsapp,
      provider: 'evolution_go',
      provider_config: { 'instance_token' => 'instance-token', 'instance_id' => 'instance-id' },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
  end

  describe '#dial_call' do
    it 'dials the WhatsApp JID with the instance token' do
      dial = stub_request(:post, 'https://evogo.test/call/dial')
             .with(body: { number: '5527999990000@s.whatsapp.net' }.to_json, headers: { 'apikey' => 'instance-token' })
             .to_return(status: 200, body: { callId: 'CALL1', state: 'calling' }.to_json)

      response = service.dial_call('5527999990000')

      expect(dial).to have_been_requested
      expect(response.parsed_response['callId']).to eq('CALL1')
    end

    it 'keeps a LID recipient addressed as a LID' do
      dial = stub_request(:post, 'https://evogo.test/call/dial')
             .with(body: { number: '27041265119351@lid' }.to_json)
             .to_return(status: 200, body: { callId: 'CALL1' }.to_json)

      service.dial_call('27041265119351@lid')

      expect(dial).to have_been_requested
    end
  end

  describe '#answer_call' do
    it 'answers the call with the instance token' do
      answer = stub_request(:post, 'https://evogo.test/call/answer')
               .with(body: { callId: 'CALL1' }.to_json, headers: { 'apikey' => 'instance-token' })
               .to_return(status: 200, body: '{}')

      expect(service.answer_call('CALL1')).to be true
      expect(answer).to have_been_requested
    end

    it 'reports a call EvoGO could not answer' do
      stub_request(:post, 'https://evogo.test/call/answer').to_return(status: 404, body: '{}')

      expect(service.answer_call('CALL1')).to be false
    end
  end

  describe '#reject_call' do
    it 'declines the call naming who placed it' do
      reject = stub_request(:post, 'https://evogo.test/call/reject')
               .with(body: { callId: 'CALL1', callCreator: '5527999990000@s.whatsapp.net' }.to_json)
               .to_return(status: 200, body: '{}')

      expect(service.reject_call('CALL1', '5527999990000@s.whatsapp.net')).to be true
      expect(reject).to have_been_requested
    end
  end

  describe '#hangup_call' do
    it 'treats a call EvoGO no longer holds as hung up' do
      stub_request(:post, 'https://evogo.test/call/hangup').to_return(status: 404, body: '{}')

      expect(service.hangup_call('CALL1')).to be true
    end

    it 'reports a hangup EvoGO refused' do
      stub_request(:post, 'https://evogo.test/call/hangup').to_return(status: 500, body: '{}')

      expect(service.hangup_call('CALL1')).to be false
    end
  end

  describe '#active_call_ids' do
    it 'lists the ids of the calls EvoGO holds' do
      stub_request(:get, 'https://evogo.test/call/active')
        .to_return(status: 200, body: { calls: [{ callId: 'CALL1', state: 'active' }, { callId: 'CALL2' }] }.to_json)

      expect(service.active_call_ids).to eq(%w[CALL1 CALL2])
    end

    it 'returns nil when EvoGO cannot be asked' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 500, body: '{}')

      expect(service.active_call_ids).to be_nil
    end

    # With CALL_VOIP_ENABLED off EvoGO only sees calls; it cannot hold one.
    it 'holds no calls when VoIP is off on the server' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 501, body: '{}')

      expect(service.active_call_ids).to eq([])
    end
  end

  describe '#voip_enabled?' do
    it 'is on when EvoGO lists its calls' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 200, body: { calls: [] }.to_json)

      expect(service.voip_enabled?).to be true
    end

    it 'is off when EvoGO answers that VoIP is off' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 501, body: '{}')

      expect(service.voip_enabled?).to be false
    end

    it 'is unknown when EvoGO cannot be asked' do
      stub_request(:get, 'https://evogo.test/call/active').to_return(status: 500, body: '{}')

      expect(service.voip_enabled?).to be_nil
    end

    # Every received call asks, and the setting only changes when the EvoGO server restarts.
    it 'asks EvoGO once for a while' do
      active = stub_request(:get, 'https://evogo.test/call/active').to_return(status: 501, body: '{}')

      2.times { service.voip_enabled? }

      expect(active).to have_been_requested.once
    end

    it 'asks again after a failure to know' do
      active = stub_request(:get, 'https://evogo.test/call/active').to_return(status: 500, body: '{}')

      2.times { service.voip_enabled? }

      expect(active).to have_been_requested.twice
    end
  end

  describe '#call_stream_url' do
    it 'signs the stream with an expiring HMAC of the instance token' do
      freeze_time do
        expires_at = 2.minutes.from_now.to_i
        signature = OpenSSL::HMAC.hexdigest('SHA256', 'instance-token', "CALL1.#{expires_at}")

        url = service.call_stream_url('CALL1')

        expect(url).to eq("wss://evogo.test/call/stream/CALL1?streamToken=#{expires_at}.#{signature}")
        expect(url).not_to include('instance-token')
      end
    end

    it 'uses the public address when the API one is internal' do
      with_modified_env EVOLUTIONGO_PUBLIC_URL: 'https://calls.example.com/' do
        expect(service.call_stream_url('CALL1')).to start_with('wss://calls.example.com/call/stream/CALL1?')
      end
    end
  end
end
