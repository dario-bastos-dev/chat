require 'rails_helper'

RSpec.describe Voice::EvolutionGoCallWatchdogJob do
  let(:account) { create(:account) }
  let(:channel) do
    create(
      :channel_whatsapp,
      account: account,
      provider: 'evolution_go',
      provider_config: { 'instance_token' => 'instance-token', 'instance_id' => 'instance-id', 'connected' => true },
      sync_templates: false,
      validate_provider_config: false,
      provider_instance_callbacks: false
    )
  end
  let(:conversation) { create(:conversation, account: account, inbox: channel.inbox) }
  let(:call) do
    create(:call, account: account, inbox: channel.inbox, conversation: conversation, contact: conversation.contact,
                  provider: :evolution_go, direction: :outgoing, status: 'in_progress', started_at: 30.seconds.ago,
                  provider_call_id: 'CALL1')
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
  end

  def stub_active_calls(ids, status: 200)
    stub_request(:get, 'https://evogo.test/call/active')
      .to_return(status: status, body: { calls: ids.map { |id| { callId: id } } }.to_json)
  end

  it 'closes a call EvoGO no longer holds, without hanging it up' do
    stub_active_calls(%w[OTHER])
    hangup = stub_request(:post, 'https://evogo.test/call/hangup')

    described_class.perform_now(call.id)

    expect(call.reload).to have_attributes(status: 'completed', end_reason: 'call_lost')
    expect(hangup).not_to have_been_requested
  end

  describe 'a call an agent holds in the browser' do
    let(:agent) { create(:user, account: account, role: :agent) }

    before { call.update!(accepted_by_agent_id: agent.id) }

    # EvoGO was seen leaving a live, answered call out of its list.
    it 'is kept while the browser reports it, whatever EvoGO lists' do
      stub_active_calls([])
      call.update!(created_at: 2.hours.ago)

      expect { described_class.perform_now(call.id) }.to have_enqueued_job(described_class).with(call.id)
      expect(call.reload.status).to eq('in_progress')
    end

    it 'is closed once the browser went silent and EvoGO no longer holds it' do
      stub_active_calls([])
      call.update!(updated_at: 4.minutes.ago)

      described_class.perform_now(call.id)

      expect(call.reload).to have_attributes(status: 'completed', end_reason: 'call_lost')
    end

    it 'is kept when the browser went silent but EvoGO still holds it' do
      stub_active_calls(%w[CALL1])
      call.update!(updated_at: 4.minutes.ago)

      expect { described_class.perform_now(call.id) }.to have_enqueued_job(described_class).with(call.id)
      expect(call.reload.status).to eq('in_progress')
    end
  end

  it 'checks again later while EvoGO still holds the call' do
    stub_active_calls(%w[CALL1])

    expect { described_class.perform_now(call.id) }
      .to have_enqueued_job(described_class).with(call.id)
    expect(call.reload.status).to eq('in_progress')
  end

  it 'keeps checking while EvoGO cannot be asked' do
    stub_active_calls([], status: 500)

    expect { described_class.perform_now(call.id) }.to have_enqueued_job(described_class)
    expect(call.reload.status).to eq('in_progress')
  end

  it 'closes a call at once when VoIP is off on the server, which cannot hold one' do
    stub_request(:get, 'https://evogo.test/call/active').to_return(status: 501, body: '{}')

    expect { described_class.perform_now(call.id) }.not_to have_enqueued_job(described_class)
    expect(call.reload).to have_attributes(status: 'completed', end_reason: 'call_lost')
  end

  it 'gives up on a call EvoGO could not be asked about for hours' do
    stub_active_calls([], status: 500)
    call.update!(created_at: 7.hours.ago)

    described_class.perform_now(call.id)

    expect(call.reload.status).to eq('completed')
  end

  it 'stops once the call has ended' do
    call.update!(status: 'completed')
    active = stub_active_calls([])

    expect { described_class.perform_now(call.id) }.not_to have_enqueued_job(described_class)
    expect(active).not_to have_been_requested
  end
end
