require 'rails_helper'

describe Whatsapp::EvolutionGoGroupParticipantsService do
  subject(:service) { described_class.new(conversation: conversation, user: agent, participants: participants) }

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, name: 'Dana') }
  let(:groups_enabled) { true }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => groups_enabled },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:group_jid) { '120363111122223333@g.us' }
  let(:group_contact) { create(:contact, account: account, identifier: group_jid, phone_number: nil, name: 'Obra ABC') }
  let(:business_admin) { true }
  let(:stored_attributes) do
    { 'group_participants_version' => 'v1',
      'group_participants' => [{ 'jid' => '5527999990000@s.whatsapp.net', 'phone' => '5527999990000@s.whatsapp.net',
                                 'admin' => business_admin }] }
  end
  let(:conversation) do
    create(:conversation, account: account, inbox: channel.inbox, contact: group_contact, additional_attributes: stored_attributes)
  end
  let(:participants) { %w[5527998999017 5511988887777] }
  # 5511988887777 kept their privacy settings: WhatsApp answered success and left them out.
  let(:roster_after) do
    [
      { JID: '5527999990000@s.whatsapp.net', PhoneNumber: '5527999990000@s.whatsapp.net', IsAdmin: true },
      { JID: '2704@lid', LID: '2704@lid', PhoneNumber: '5527998999017@s.whatsapp.net', IsAdmin: false }
    ]
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/participant').to_return(status: 200, body: { message: 'success' }.to_json)
    stub_request(:post, 'https://evogo.test/group/info').to_return(
      status: 200,
      body: [{ data: { Name: 'Obra ABC', ParticipantCount: 2, ParticipantVersionID: 'v2', MemberAddMode: 'admin_add',
                       Participants: roster_after } }].to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'asks WhatsApp to add the numbers to the group' do
    service.perform

    expect(WebMock).to(have_requested(:post, 'https://evogo.test/group/participant').with do |req|
      JSON.parse(req.body) == { 'groupJid' => group_jid, 'participants' => participants, 'action' => 'add' }
    end)
  end

  it 'tells who joined from who WhatsApp kept out, despite the success answer' do
    expect(service.perform).to eq(added: ['+5527998999017'], already_members: [], not_added: ['+5511988887777'])
  end

  context 'when someone asked for was already in the group' do
    let(:stored_attributes) do
      { 'group_participants_version' => 'v1',
        'group_participants' => [
          { 'jid' => '5527999990000@s.whatsapp.net', 'phone' => '5527999990000@s.whatsapp.net', 'admin' => true },
          # Stored without the ninth digit, as WhatsApp may know a Brazilian mobile.
          { 'jid' => '2704@lid', 'phone' => '552798999017@s.whatsapp.net', 'admin' => false }
        ] }
    end

    it 'tells them apart from who actually joined' do
      expect(service.perform).to eq(added: [], already_members: ['+5527998999017'], not_added: ['+5511988887777'])
    end

    it 'does not record them as added' do
      service.perform
      perform_enqueued_jobs

      expect(conversation.messages.activity.count).to eq(0)
    end
  end

  it 'stores the new roster on the conversation' do
    service.perform

    attributes = conversation.reload.additional_attributes
    expect(attributes['group_participants'].pluck('jid')).to eq(%w[5527999990000@s.whatsapp.net 2704@lid])
    expect(attributes['group_participants_version']).to eq('v2')
  end

  it 'tells every open dashboard that the members changed' do
    allow(Rails.configuration.dispatcher).to receive(:dispatch)

    service.perform

    expect(Rails.configuration.dispatcher).to have_received(:dispatch)
      .with(Events::Types::CONVERSATION_GROUP_PARTICIPANTS_UPDATED, anything, hash_including(conversation: conversation))
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
      .with(Events::Types::CONVERSATION_UPDATED, anything, anything)
  end

  it 'records who was added' do
    service.perform
    perform_enqueued_jobs

    expect(conversation.messages.activity.pluck(:content)).to include('Dana added +5527998999017 to the group')
  end

  context 'when the number is not an admin of the group' do
    let(:business_admin) { false }

    it 'refuses before asking WhatsApp when only admins can add people' do
      conversation.update!(additional_attributes: stored_attributes.merge('group_member_add_mode' => 'admin_add'))

      expect { service.perform }.to raise_error(CustomExceptions::EvolutionGoGroupError, /Only group admins/)
      expect(WebMock).not_to have_requested(:post, 'https://evogo.test/group/participant')
    end

    it 'lets it through when the group lets every member add people' do
      conversation.update!(additional_attributes: stored_attributes.merge('group_member_add_mode' => 'all_member_add'))

      expect(service.perform[:added]).to eq(['+5527998999017'])
    end

    # Groups stored before the add mode was recorded keep their roster until it changes again.
    it 'leaves it to WhatsApp when the group has not reported who can add people' do
      expect(service.perform[:added]).to eq(['+5527998999017'])
    end
  end

  context 'when the inbox has groups turned off' do
    let(:groups_enabled) { false }

    it 'refuses the request' do
      expect { service.perform }.to raise_error(CustomExceptions::EvolutionGoGroupError, /Groups are turned off/)
    end
  end

  # A contact identifier is set through the contacts API, so one ending in @g.us can sit on any inbox.
  it 'refuses a group-looking conversation on an inbox that is not Evolution GO' do
    widget_inbox = create(:inbox, account: account)
    widget_conversation = create(:conversation, account: account, inbox: widget_inbox, contact: group_contact)

    expect { described_class.new(conversation: widget_conversation, user: agent, participants: participants).perform }
      .to raise_error(CustomExceptions::EvolutionGoGroupError, 'WhatsApp groups are only available on Evolution GO inboxes.')
  end

  it 'refuses a conversation that is not a group' do
    private_conversation = create(:conversation, account: account, inbox: channel.inbox)

    expect { described_class.new(conversation: private_conversation, user: agent, participants: participants).perform }
      .to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'surfaces the reason WhatsApp gave when it refuses' do
    stub_request(:post, 'https://evogo.test/group/participant').to_return(status: 500, body: { error: 'not-authorized' }.to_json)

    expect { service.perform }.to raise_error(CustomExceptions::EvolutionGoGroupError, 'WhatsApp refused the request: not-authorized')
    expect(conversation.reload.additional_attributes['group_participants_version']).to eq('v1')
  end
end
