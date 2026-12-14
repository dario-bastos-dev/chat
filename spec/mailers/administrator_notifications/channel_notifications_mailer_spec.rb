# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join 'spec/mailers/administrator_notifications/shared/smtp_config_shared.rb'

RSpec.describe AdministratorNotifications::ChannelNotificationsMailer do
  include_context 'with smtp config'

  let(:class_instance) { described_class.new }
  let!(:account) { create(:account) }
  let!(:administrator) { create(:user, :administrator, email: 'agent1@example.com', account: account) }
  let!(:another_administrator) { create(:user, :administrator, email: 'agent2@example.com', account: account) }

  describe 'facebook_disconnect' do
    before do
      stub_request(:post, /graph.facebook.com/)
    end

    let!(:facebook_channel) { create(:channel_facebook_page, account: account) }
    let!(:facebook_inbox) { create(:inbox, channel: facebook_channel, account: account) }

    context 'when sending the actual email' do
      let(:mail) { described_class.with(account: account).facebook_disconnect(facebook_inbox).deliver_now }

      it 'renders the subject' do
        expect(mail.subject).to eq('Your Facebook page connection has expired')
      end

      it 'renders the receiver email' do
        expect(mail.to).to contain_exactly(administrator.email, another_administrator.email)
      end
    end
  end

  describe 'whatsapp_disconnect' do
    let!(:whatsapp_channel) { create(:channel_whatsapp, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false) }
    let!(:whatsapp_inbox) { create(:inbox, channel: whatsapp_channel, account: account, name: 'Vendas') }
    let(:mail) { described_class.with(account: account).whatsapp_disconnect(whatsapp_inbox).deliver_now }
    let(:body) { mail.body.decoded.force_encoding('UTF-8') }

    it 'renders the subject with the inbox name and the number' do
      expect(mail.subject).to eq("Your WhatsApp connection has ended: Vendas (#{whatsapp_channel.phone_number})")
    end

    it 'renders the inbox name, the number and the inbox link' do
      expect(body).to include('Inbox: Vendas', "Number: #{whatsapp_channel.phone_number}", 'This email was sent by')
      expect(body).to include("/app/accounts/#{account.id}/settings/inboxes/#{whatsapp_inbox.id}")
    end

    it 'renders the email in the account locale' do
      account.update!(locale: 'pt_BR')

      expect(mail.subject).to eq("Sua conexão do WhatsApp foi encerrada: Vendas (#{whatsapp_channel.phone_number})")
      expect(body).to include('Caixa de entrada: Vendas', "Número: #{whatsapp_channel.phone_number}", 'Reconectar o WhatsApp')
      expect(body).to include('Este e-mail foi enviado por')
      expect(body).not_to include('This email was sent by')
    end

    it 'renders the receiver email' do
      expect(mail.to).to contain_exactly(administrator.email, another_administrator.email)
    end
  end

  describe 'instagram_disconnect' do
    let!(:instagram_channel) { create(:channel_instagram, account: account) }
    let!(:instagram_inbox) { create(:inbox, channel: instagram_channel, account: account) }
    let(:mail) { described_class.with(account: account).instagram_disconnect(instagram_inbox).deliver_now }

    it 'renders the subject' do
      expect(mail.subject).to eq('Your Instagram connection has expired')
    end

    it 'keeps the default footer' do
      expect(mail.body.decoded).to include('This email was sent by')
    end

    it 'renders the receiver email' do
      expect(mail.to).to contain_exactly(administrator.email, another_administrator.email)
    end
  end
end
