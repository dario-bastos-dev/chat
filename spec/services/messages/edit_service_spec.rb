require 'rails_helper'

describe Messages::EditService do
  subject(:service) { described_class.new(message: message, content: 'texto **corrigido**') }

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
  let(:contact) { create(:contact, account: channel.account, phone_number: '+5511988887777') }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511988887777') }
  let(:conversation) { create(:conversation, contact: contact, contact_inbox: contact_inbox, inbox: inbox, account: channel.account) }
  let(:message) do
    create(:message, conversation: conversation, inbox: inbox, message_type: :outgoing, content: 'texto errado', source_id: 'wamid-1')
  end
  let(:provider) { instance_double(Whatsapp::Providers::EvolutionGoService, edit_message: true) }

  before { allow(Whatsapp::Providers::EvolutionGoService).to receive(:new).and_return(provider) }

  def rejection_reason(edit = service)
    edit.perform
  rescue CustomExceptions::MessageEditError => e
    e.message
  end

  it 'sends the WhatsApp-rendered text to the chat of the original message' do
    service.perform

    expect(provider).to have_received(:edit_message).with('5511988887777', 'wamid-1', 'texto *corrigido*')
  end

  it 'stores the new text and keeps the one it replaced' do
    freeze_time do
      service.perform

      message.reload
      expect(message.content).to eq('texto **corrigido**')
      expect(message.content_attributes['edit_history']).to eq([{ 'content' => 'texto errado', 'edited_at' => Time.current.iso8601 }])
    end
  end

  it 'keeps every earlier version across successive edits' do
    service.perform
    described_class.new(message: message.reload, content: 'terceira versão').perform

    expect(message.reload.content_attributes['edit_history'].pluck('content')).to eq(['texto errado', 'texto **corrigido**'])
  end

  it 'drops the translation of the replaced text' do
    message.update!(translations: { 'en' => 'wrong text' })

    service.perform

    expect(message.reload.translations).to be_nil
  end

  it 'leaves the message untouched when WhatsApp refuses the edit' do
    allow(provider).to receive(:edit_message).and_return(false)

    expect(rejection_reason).to eq(I18n.t('errors.message_edit.provider_failed'))
    expect(message.reload.content).to eq('texto errado')
  end

  it 'refuses once the WhatsApp edit window has closed' do
    message.update!(created_at: 16.minutes.ago)

    expect(rejection_reason).to eq(I18n.t('errors.message_edit.window_expired'))
    expect(provider).not_to have_received(:edit_message)
  end

  it 'refuses a blank text' do
    expect(rejection_reason(described_class.new(message: message, content: '   '))).to eq(I18n.t('errors.message_edit.blank_content'))
  end

  it 'does not call WhatsApp when the text did not change' do
    described_class.new(message: message, content: 'texto errado').perform

    expect(provider).not_to have_received(:edit_message)
    expect(message.reload.content_attributes['edit_history']).to be_nil
  end

  context 'when the message cannot be edited' do
    it 'refuses a message from the contact' do
      message.update!(message_type: :incoming)

      expect(rejection_reason).to eq(I18n.t('errors.message_edit.not_editable'))
    end

    it 'refuses a private note' do
      message.update!(private: true)

      expect(rejection_reason).to eq(I18n.t('errors.message_edit.not_editable'))
    end

    it 'refuses a message that never reached WhatsApp' do
      message.update!(status: :failed)

      expect(rejection_reason).to eq(I18n.t('errors.message_edit.not_editable'))
    end

    it 'refuses a message with attachments' do
      message.attachments.create!(account_id: message.account_id, file_type: :image,
                                  file: Rack::Test::UploadedFile.new('spec/assets/avatar.png', 'image/png'))

      expect(rejection_reason).to eq(I18n.t('errors.message_edit.not_editable'))
    end
  end

  context 'when the WhatsApp inbox is not Evolution GO' do
    let(:channel) { create(:channel_whatsapp, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false) }

    it 'refuses the edit' do
      expect(rejection_reason).to eq(I18n.t('errors.message_edit.not_editable'))
      expect(provider).not_to have_received(:edit_message)
    end
  end
end
