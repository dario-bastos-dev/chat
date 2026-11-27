require 'rails_helper'

describe Whatsapp::EvolutionGoGroupCreationService do
  subject(:service) do
    described_class.new(inbox: inbox, user: agent, name: 'Obra ABC', participants: participants,
                        description: description, message: message)
  end

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, name: 'Dana') }
  let(:groups_enabled) { true }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => groups_enabled },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:inbox) { channel.inbox }
  let(:group_jid) { '120363111122223333@g.us' }
  let(:participants) { %w[5527998999017 5511988887777] }
  let(:description) { nil }
  let(:message) { nil }
  # 5511988887777 kept their privacy settings: WhatsApp left them out.
  let(:roster) do
    [
      { JID: '5527999990000@s.whatsapp.net', PhoneNumber: '5527999990000@s.whatsapp.net', IsAdmin: true, IsSuperAdmin: true },
      { JID: '2704@lid', LID: '2704@lid', PhoneNumber: '5527998999017@s.whatsapp.net', IsAdmin: false }
    ]
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/create').to_return(
      status: 200, body: { message: 'success', data: { jid: group_jid, name: 'Obra ABC', added: [], failed: [] } }.to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
    stub_request(:post, 'https://evogo.test/group/info').to_return(
      status: 200,
      body: [{ data: { Name: 'Obra ABC', ParticipantCount: 2, ParticipantVersionID: 'v1', MemberAddMode: 'admin_add',
                       Participants: roster } }].to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'creates the group with the numbers the agent picked' do
    service.perform

    expect(WebMock).to(have_requested(:post, 'https://evogo.test/group/create').with do |req|
      JSON.parse(req.body) == { 'groupName' => 'Obra ABC', 'participants' => participants }
    end)
  end

  it 'opens the group conversation assigned to the agent' do
    conversation = service.perform[:conversation]

    expect(conversation.contact.identifier).to eq(group_jid)
    expect(conversation.contact.name).to eq('Obra ABC')
    expect(conversation.contact_inbox.source_id).to eq(group_jid)
    expect(conversation.assignee).to eq(agent)
    expect(conversation).to be_open
  end

  it 'keeps the members WhatsApp reported for the new group' do
    attributes = service.perform[:conversation].additional_attributes

    expect(attributes['group_participants'].pluck('jid')).to eq(%w[5527999990000@s.whatsapp.net 2704@lid])
    expect(attributes['group_participants_version']).to eq('v1')
    expect(attributes['group_member_add_mode']).to eq('admin_add')
  end

  it 'reports who WhatsApp kept out of the group' do
    expect(service.perform[:not_added]).to eq(['+5511988887777'])
  end

  context 'when WhatsApp knows a Brazilian mobile without its ninth digit' do
    let(:roster) do
      [{ JID: '2704@lid', LID: '2704@lid', PhoneNumber: '552798999017@s.whatsapp.net', IsAdmin: false }]
    end

    it 'still counts that number as added' do
      expect(service.perform[:not_added]).to eq(['+5511988887777'])
    end
  end

  it 'records who created the group' do
    conversation = service.perform[:conversation]
    perform_enqueued_jobs

    expect(conversation.messages.activity.pluck(:content)).to include('Dana created this group')
  end

  context 'when the agent wrote a first message' do
    let(:message) { 'Bem-vindos!' }

    it 'sends it to the group' do
      conversation = service.perform[:conversation]

      expect(conversation.messages.outgoing.last.content).to eq('Bem-vindos!')
      expect(conversation.messages.outgoing.last.sender).to eq(agent)
    end
  end

  context 'when the agent wrote a description' do
    let(:description) { 'Acompanhamento da obra' }

    it 'sets it on the group' do
      stub_request(:post, 'https://evogo.test/group/description').to_return(status: 200, body: { message: 'success' }.to_json)

      service.perform

      expect(WebMock).to(have_requested(:post, 'https://evogo.test/group/description').with do |req|
        JSON.parse(req.body) == { 'groupJid' => group_jid, 'description' => 'Acompanhamento da obra' }
      end)
    end

    it 'still opens the conversation when WhatsApp refuses it, and says so there' do
      stub_request(:post, 'https://evogo.test/group/description').to_return(status: 500, body: { error: 'not allowed' }.to_json)

      conversation = service.perform[:conversation]
      perform_enqueued_jobs

      expect(conversation.messages.activity.pluck(:content))
        .to include('The group description could not be set: WhatsApp refused the request: not allowed')
    end
  end

  it 'lands a reply from the group in the conversation it opened' do
    conversation = service.perform[:conversation]
    params = {
      'event' => 'Message',
      'data' => { 'Info' => { 'ID' => "wamid-#{SecureRandom.hex(4)}", 'IsFromMe' => false, 'IsGroup' => true, 'Chat' => group_jid,
                              'Sender' => '2704@lid', 'SenderAlt' => '5527998999017@s.whatsapp.net', 'PushName' => 'Alex',
                              'Timestamp' => '2026-11-27T10:00:00-03:00', 'Type' => 'text' },
                  'Message' => { 'conversation' => 'Oi!' } }
    }

    expect { Whatsapp::IncomingMessageEvolutionGoService.new(inbox: inbox, params: params).perform }
      .not_to change(Conversation, :count)
    expect(conversation.messages.incoming.last.content).to eq('Oi!')
  end

  context 'when the inbox has groups turned off' do
    let(:groups_enabled) { false }

    it 'refuses to create the group' do
      expect { service.perform }.to raise_error(
        CustomExceptions::EvolutionGoGroupError, 'Groups are turned off for this inbox. Turn them on in the inbox settings first.'
      )
      expect(WebMock).not_to have_requested(:post, 'https://evogo.test/group/create')
    end
  end

  it 'leaves nothing behind when WhatsApp refuses the group' do
    stub_request(:post, 'https://evogo.test/group/create').to_return(status: 500, body: { error: 'invalid phone number' }.to_json)

    expect { service.perform }.to raise_error(CustomExceptions::EvolutionGoGroupError, /invalid phone number/)
    expect(account.conversations.count).to eq(0)
    expect(account.contacts.count).to eq(0)
  end
end
