require 'rails_helper'

describe Messages::ReactService do
  subject(:service) { described_class.new(message: message, reaction: '👍', reactor: agent) }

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
  let(:inbox) { channel.inbox }
  let(:agent) { create(:user, account: channel.account, name: 'Ana', display_name: 'Ana') }
  let(:contact) { create(:contact, account: channel.account, phone_number: '+5511988887777') }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511988887777') }
  let(:conversation) { create(:conversation, contact: contact, contact_inbox: contact_inbox, inbox: inbox, account: channel.account) }
  let(:message) do
    create(:message, conversation: conversation, inbox: inbox, message_type: :incoming, content: 'oi', source_id: 'wamid-1')
  end
  let(:provider) { instance_double(Whatsapp::Providers::EvolutionGoService, react_to_message: true) }

  before { allow(Whatsapp::Providers::EvolutionGoService).to receive(:new).and_return(provider) }

  def rejection_reason(reaction_service = service)
    reaction_service.perform
  rescue CustomExceptions::MessageReactionError => e
    e.message
  end

  it 'reacts on the chat of the message and records it as the business reaction' do
    freeze_time do
      service.perform

      expect(provider).to have_received(:react_to_message).with('5511988887777', 'wamid-1', '👍', from_me: false, participant: nil)
      expect(message.reload.reactions).to eq([{ 'emoji' => '👍', 'from_me' => true, 'name' => 'Ana', 'reacted_at' => Time.current.iso8601 }])
    end
  end

  it 'flags our own messages as fromMe' do
    message.update!(message_type: :outgoing)

    service.perform

    expect(provider).to have_received(:react_to_message).with(anything, anything, anything, from_me: true, participant: nil)
  end

  it 'replaces the business reaction and keeps the contact one' do
    message.record_reaction!('emoji' => '😂', 'from_me' => false, 'name' => 'Alex')
    message.record_reaction!('emoji' => '❤️', 'from_me' => true, 'name' => 'Bruno')

    service.perform

    expect(message.reload.reactions.map { |entry| entry.slice('emoji', 'name') }).to eq(
      [{ 'emoji' => '😂', 'name' => 'Alex' }, { 'emoji' => '👍', 'name' => 'Ana' }]
    )
  end

  it 'removes the business reaction when the reaction is blank' do
    message.record_reaction!('emoji' => '👍', 'from_me' => true, 'name' => 'Ana')

    described_class.new(message: message, reaction: '', reactor: agent).perform

    expect(provider).to have_received(:react_to_message).with(anything, anything, '', from_me: false, participant: nil)
    expect(message.reload.reactions).to be_empty
  end

  it 'keeps the agent name when the webhook echo is recorded before WhatsApp answers' do
    allow(provider).to receive(:react_to_message) do
      message.record_reaction!('emoji' => '👍', 'from_me' => true)
      true
    end

    service.perform

    expect(message.reload.business_reaction['name']).to eq('Ana')
  end

  it 'does not call WhatsApp again for the reaction already in place' do
    message.record_reaction!('emoji' => '👍', 'from_me' => true, 'name' => 'Ana')

    service.perform

    expect(provider).not_to have_received(:react_to_message)
  end

  it 'accepts emoji made of several code points' do
    %w[❤️ 👍🏽 👨‍👩‍👧 🇧🇷].each do |emoji|
      expect(rejection_reason(described_class.new(message: message, reaction: emoji, reactor: agent))).to be_a(Message)
    end
  end

  it 'refuses text, more than one emoji and non-string reactions' do
    ['ok', '1', '👍👍', ['👍']].each do |reaction|
      expect(rejection_reason(described_class.new(message: message, reaction: reaction, reactor: agent)))
        .to eq(I18n.t('errors.message_reaction.invalid_reaction'))
    end
  end

  it 'refuses private notes and messages that never reached WhatsApp' do
    message.update!(private: true)
    expect(rejection_reason).to eq(I18n.t('errors.message_reaction.not_reactable'))

    message.update!(private: false, source_id: nil)
    expect(rejection_reason).to eq(I18n.t('errors.message_reaction.not_reactable'))
  end

  it 'refuses inboxes other than Evolution GO' do
    api_message = create(:message, source_id: 'wamid-2')

    expect(rejection_reason(described_class.new(message: api_message, reaction: '👍', reactor: agent)))
      .to eq(I18n.t('errors.message_reaction.not_reactable'))
  end

  it 'keeps the stored reaction when WhatsApp refuses it' do
    allow(provider).to receive(:react_to_message).and_return(false)

    expect(rejection_reason).to eq(I18n.t('errors.message_reaction.provider_failed'))
    expect(message.reload.reactions).to be_empty
  end

  it 'names the author of a group member message' do
    contact.update!(identifier: '120363111122223333@g.us', phone_number: nil)
    contact_inbox.update!(source_id: '120363111122223333@g.us')
    message.update!(content_attributes: { 'sender_jid' => '5511900001111@s.whatsapp.net' })

    service.perform

    expect(provider).to have_received(:react_to_message)
      .with('120363111122223333@g.us', 'wamid-1', '👍', from_me: false, participant: '5511900001111@s.whatsapp.net')
  end

  it 'records the name of an agent bot reacting through the API' do
    bot = create(:agent_bot, name: 'Assistente')

    described_class.new(message: message, reaction: '👍', reactor: bot).perform

    expect(message.reload.business_reaction['name']).to eq('Assistente')
  end
end
