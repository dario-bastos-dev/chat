require 'rails_helper'

describe Whatsapp::EvolutionGoGroupInviteService do
  subject(:service) { described_class.new(group_conversation: group_conversation, user: agent, phone_number: '5511988887777') }

  let(:account) { create(:account, locale: 'pt_BR') }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go', phone_number: '+5527999990000',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id', 'groups_enabled' => true },
                              sync_templates: false, validate_provider_config: false, provider_instance_callbacks: false)
  end
  let(:group_jid) { '120363111122223333@g.us' }
  let(:group_contact) { create(:contact, account: account, identifier: group_jid, phone_number: nil, name: 'Obra ABC') }
  let(:group_conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: group_contact) }
  let(:link) { 'https://chat.whatsapp.com/AbCdEf123' }

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    stub_request(:post, 'https://evogo.test/group/invitelink').to_return(
      status: 200, body: { message: 'success', data: link }.to_json, headers: { 'Content-Type' => 'application/json' }
    )
  end

  it 'sends the link, in the language of the account, in a private conversation with the person' do
    conversation = service.perform

    expect(conversation.contact.phone_number).to eq('+5511988887777')
    expect(conversation.contact_inbox.source_id).to eq('5511988887777')
    expect(conversation.messages.outgoing.last.content)
      .to eq("Você foi convidado para entrar no grupo do WhatsApp Obra ABC: #{link}")
  end

  it 'keeps the link the group already has instead of resetting it' do
    service.perform

    expect(WebMock).to(have_requested(:post, 'https://evogo.test/group/invitelink').with do |req|
      JSON.parse(req.body) == { 'groupJid' => group_jid, 'reset' => false }
    end)
  end

  it 'reuses the conversation already open with the person' do
    contact = create(:contact, account: account, phone_number: '+5511988887777')
    contact_inbox = create(:contact_inbox, contact: contact, inbox: channel.inbox, source_id: '5511988887777')
    existing = create(:conversation, account: account, inbox: channel.inbox, contact: contact, contact_inbox: contact_inbox)

    expect(service.perform).to eq(existing)
  end

  it 'refuses a group-looking conversation on an inbox that is not Evolution GO' do
    widget_conversation = create(:conversation, account: account, inbox: create(:inbox, account: account), contact: group_contact)

    expect { described_class.new(group_conversation: widget_conversation, user: agent, phone_number: '5511988887777').perform }
      .to raise_error(CustomExceptions::EvolutionGoGroupError, /only available on Evolution GO/)
  end

  it 'sends nothing when WhatsApp gives no link' do
    stub_request(:post, 'https://evogo.test/group/invitelink').to_return(status: 500, body: { error: 'not-authorized' }.to_json)

    expect { service.perform }.to raise_error(CustomExceptions::EvolutionGoGroupError, /not-authorized/)
    expect(Message.outgoing.count).to eq(0)
  end
end
