require 'rails_helper'

describe Whatsapp::Providers::EvolutionGoService do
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
  let(:conversation) { create(:conversation, inbox: channel.inbox) }
  let(:message) do
    create(:message, conversation: conversation, inbox: channel.inbox, message_type: :outgoing, content: 'hello')
  end

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
  end

  def stub_send(endpoint, returned_id: 'returned-id', status: 200)
    stub_request(:post, "https://evogo.test/#{endpoint}")
      .to_return(
        status: status,
        body: { data: { Info: { ID: returned_id } }, message: 'success' }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
  end

  describe 'mentions in a group' do
    let(:group_jid) { '120363429656097671@g.us' }
    let(:conversation) do
      create(:conversation, inbox: channel.inbox,
                            additional_attributes: {
                              'group_participants' => [
                                { 'jid' => '27041265119351@lid', 'lid' => '27041265119351@lid',
                                  'phone' => '5527998999017@s.whatsapp.net', 'admin' => false },
                                { 'jid' => '246085134118923@lid', 'lid' => '246085134118923@lid',
                                  'phone' => '5527997774194@s.whatsapp.net', 'admin' => true }
                              ]
                            })
    end

    it 'marks everyone when the agent writes @todos' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: '@todos reunião às 14h')

      service.send_message(group_jid, message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['mentionAll'] == true }
      )
    end

    it 'still marks everyone when the message carries a link' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: '@todos o cardápio novo: https://example.com/menu')

      service.send_message(group_jid, message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['mentionAll'] == true }
      )
    end

    it 'marks the member whose number the agent typed' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: '@5527998999017 confere?')

      service.send_message(group_jid, message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['mentionedJid'] == ['27041265119351@lid'] }
      )
    end

    it 'ignores a number that belongs to nobody in the group' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: '@5511000000000 oi')

      service.send_message(group_jid, message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| !JSON.parse(req.body).key?('mentionedJid') }
      )
    end

    it 'marks people on a picture too, on the file that carries the caption' do
      stub_send('send/media')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: '@5527998999017 segue a planta')
      message.attachments.create!(account_id: channel.account_id, file_type: :image,
                                  file: { io: StringIO.new('a'), filename: 'a.png', content_type: 'image/png' })
      message.attachments.create!(account_id: channel.account_id, file_type: :image,
                                  file: { io: StringIO.new('b'), filename: 'b.png', content_type: 'image/png' })

      service.send_message(group_jid, message.reload)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/media')
          .with { |req| JSON.parse(req.body)['mentionedJid'] == ['27041265119351@lid'] }.once
      )
      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/media')
          .with { |req| JSON.parse(req.body)['caption'].blank? && !JSON.parse(req.body).key?('mentionedJid') }.once
      )
    end

    it 'says nothing about mentions on a plain message' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: 'bom dia')

      service.send_message(group_jid, message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body).keys.none? { |key| key.start_with?('mention') } }
      )
    end
  end

  describe '#get_avatar' do
    it 'asks for a group picture by the group jid' do
      stub_request(:post, 'https://evogo.test/user/avatar')
        .to_return(status: 200, body: { data: { url: 'https://evogo.test/pic.jpg' } }.to_json,
                   headers: { 'Content-Type' => 'application/json' })

      expect(service.get_avatar('120363429656097671@g.us')).to eq('https://evogo.test/pic.jpg')
      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/user/avatar')
          .with { |req| JSON.parse(req.body)['number'] == '120363429656097671@g.us' }
      )
    end
  end

  describe '#fetch_group_info' do
    let(:info_url) { 'https://evogo.test/group/info' }

    it 'reads the name out of the array the endpoint answers with' do
      stub_request(:post, info_url).to_return(
        status: 200,
        body: [{ data: { JID: '120363429656097671@g.us', Name: 'Teste' }, message: 'success' }].to_json,
        headers: { 'Content-Type' => 'application/json' }
      )

      expect(service.fetch_group_info('120363429656097671@g.us')['Name']).to eq('Teste')
    end

    it 'asks for the group by its jid' do
      stub_request(:post, info_url).to_return(status: 200, body: [{ data: { Name: 'Teste' } }].to_json,
                                              headers: { 'Content-Type' => 'application/json' })

      service.fetch_group_info('120363429656097671@g.us')

      expect(WebMock).to(
        have_requested(:post, info_url)
          .with { |req| JSON.parse(req.body)['groupjid'] == '120363429656097671@g.us' }
      )
    end

    it 'returns nothing when the endpoint fails' do
      stub_request(:post, info_url).to_return(status: 500, body: '{}')

      expect(service.fetch_group_info('120363429656097671@g.us')).to be_nil
    end

    it 'hands back the members that came with it, not only the name' do
      stub_request(:post, info_url).to_return(
        status: 200,
        body: [{ data: { Name: 'Teste',
                         Participants: [{ JID: '2704@lid', PhoneNumber: '5527998999017@s.whatsapp.net' }] } }].to_json,
        headers: { 'Content-Type' => 'application/json' }
      )

      info = service.fetch_group_info('120363429656097671@g.us')

      expect(info['Participants'].first['JID']).to eq('2704@lid')
    end
  end

  describe 'group toggle' do
    let(:settings_url) { 'https://evogo.test/instance/instance-id/advanced-settings' }

    it 'tells the instance to stop ignoring groups once the inbox opts in' do
      channel.merge_provider_config!('groups_enabled' => true)
      stub_request(:put, settings_url).to_return(status: 200, body: '{}', headers: { 'Content-Type' => 'application/json' })

      described_class.new(whatsapp_channel: channel.reload).send(:configure_advanced_settings)

      expect(WebMock).to(
        have_requested(:put, settings_url).with { |req| JSON.parse(req.body)['ignoreGroups'] == false }
      )
    end

    it 'keeps groups ignored while the inbox has not opted in' do
      stub_request(:put, settings_url).to_return(status: 200, body: '{}', headers: { 'Content-Type' => 'application/json' })

      service.send(:configure_advanced_settings)

      expect(WebMock).to(
        have_requested(:put, settings_url).with { |req| JSON.parse(req.body)['ignoreGroups'] == true }
      )
    end
  end

  describe '#send_message' do
    it 'claims the source_id before the request so the webhook echo dedups' do
      stub_send('send/text')

      service.send_message('5511988887777', message)

      expect(message.reload.source_id).to be_present
    end

    it 'sends the claimed id to the API' do
      stub_send('send/text')

      service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/text')
        .with { |req| JSON.parse(req.body)['id'].present? }
    end

    it 'addresses a group by its jid instead of guessing the domain from the length' do
      stub_send('send/text')

      service.send_message('120363111122223333@g.us', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '120363111122223333@g.us' }
      )
    end

    it 'addresses a legacy hyphenated group instead of refusing to send' do
      stub_send('send/text')

      service.send_message('5511999999999-1600000000@g.us', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '5511999999999-1600000000@g.us' }
      )
    end

    it 'keeps a jid that already names its own domain' do
      stub_send('send/text')

      service.send_message('27041265119351@lid', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '27041265119351@lid' }
      )
    end

    it 'still turns a bare phone number into a whatsapp jid' do
      stub_send('send/text')

      service.send_message('5511988887777', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '5511988887777@s.whatsapp.net' }
      )
    end

    it 'addresses a contact first seen by lid through the jid kept in its identifier' do
      stub_send('send/text')
      contact = create(:contact, account: channel.account, identifier: '85826969051362@lid', phone_number: nil)
      create(:contact_inbox, contact: contact, inbox: channel.inbox, source_id: '85826969051362')

      service.send_message('85826969051362', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '85826969051362@lid' }
      )
    end

    it 'releases the claimed source_id when nothing was sent' do
      stub_send('send/text', status: 500)

      service.send_message('5511988887777', message)

      expect(message.reload.source_id).to be_nil
    end

    # The contact may answer by lid alone, and that reply never names the phone.
    it 'looks up the lid of the phone it wrote to' do
      stub_send('send/text')

      expect { service.send_message('5511988887777', message) }
        .to have_enqueued_job(Whatsapp::EvolutionGoLidLookupJob)
        .with(channel.inbox, conversation.contact, '5511988887777@s.whatsapp.net')
    end

    it 'does not look up a lid when nothing was sent' do
      stub_send('send/text', status: 500)

      expect { service.send_message('5511988887777', message) }.not_to have_enqueued_job(Whatsapp::EvolutionGoLidLookupJob)
    end

    it 'addresses the lid source_id of a contact merged into its phone contact as a lid' do
      stub_send('send/text')
      contact = create(:contact, account: channel.account, identifier: '5511988887777@s.whatsapp.net',
                                 phone_number: '+5511988887777')
      create(:contact_inbox, contact: contact, inbox: channel.inbox, source_id: '85826969051362')
      Channel::WhatsappLidMapping.create!(lid: '85826969051362', phone_number: '5511988887777',
                                          account: channel.account, inbox: channel.inbox, contact: contact)

      service.send_message('85826969051362', message)

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/send/text')
          .with { |req| JSON.parse(req.body)['number'] == '85826969051362@lid' }
      )
    end
  end

  describe '#send_message with attachments' do
    let(:message) do
      msg = create(:message, conversation: conversation, inbox: channel.inbox, message_type: :outgoing, content: 'caption text')
      msg.attachments.create!(account_id: channel.account_id, file_type: :image,
                              file: { io: StringIO.new('a'), filename: 'a.png', content_type: 'image/png' })
      msg.attachments.create!(account_id: channel.account_id, file_type: :image,
                              file: { io: StringIO.new('b'), filename: 'b.png', content_type: 'image/png' })
      msg.reload
    end

    it 'routes audio through send/media, since send/audio does not exist' do
      audio_message = create(:message, conversation: conversation, inbox: channel.inbox, message_type: :outgoing, content: '')
      audio_message.attachments.create!(account_id: channel.account_id, file_type: :audio,
                                        file: { io: StringIO.new('x'), filename: 'a.ogg', content_type: 'audio/ogg' })
      stub_send('send/media')

      service.send_message('5511988887777', audio_message.reload)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/media')
        .with { |req| JSON.parse(req.body)['type'] == 'audio' }
    end

    it 'puts the caption on a single attachment only' do
      stub_send('send/media')

      service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/media').twice
      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/media')
        .with { |req| JSON.parse(req.body)['caption'].present? }.once
    end
  end

  describe 'interactive messages' do
    def interactive_message(item_count)
      items = Array.new(item_count) { |i| { 'title' => "Option #{i}", 'value' => "opt_#{i}" } }
      create(
        :message,
        conversation: conversation,
        inbox: channel.inbox,
        message_type: :outgoing,
        content: 'Pick one',
        content_type: 'input_select',
        content_attributes: { 'items' => items }
      )
    end

    it 'sends three options or fewer as reply buttons' do
      stub_send('send/button')

      service.send_message('5511988887777', interactive_message(3))

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/button')
        .with { |req|
          payload = JSON.parse(req.body)
          payload['description'] == 'Pick one' &&
            payload['buttons'].length == 3 &&
            payload['buttons'].first == { 'type' => 'reply', 'displayText' => 'Option 0', 'id' => 'opt_0' }
        }
    end

    it 'sends more than three options as a list' do
      stub_send('send/list')

      service.send_message('5511988887777', interactive_message(4))

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/list')
        .with { |req|
          payload = JSON.parse(req.body)
          payload['sections'].first['rows'].length == 4 &&
            payload['sections'].first['rows'].first == { 'rowId' => 'opt_0', 'title' => 'Option 0' }
        }
    end

    it 'sends a null footer when the caller did not set one' do
      stub_send('send/button')

      service.send_message('5511988887777', interactive_message(2))

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/button')
        .with { |req| JSON.parse(req.body)['footer'].nil? }
    end

    # The list endpoint names the field footerText; sending `footer` leaves it out of the message.
    it 'sends the footer of a list under footerText' do
      stub_send('send/list')
      message = interactive_message(4)
      message.update!(content_attributes: message.content_attributes.merge('footer' => 'Loja'))

      service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/list')
        .with { |req| JSON.parse(req.body)['footerText'] == 'Loja' }
    end

    it 'forwards title and footer when they are present' do
      stub_send('send/button')
      message = interactive_message(2)
      message.update!(content_attributes: message.content_attributes.merge('title' => 'Menu', 'footer' => 'Loja'))

      service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/button')
        .with { |req| JSON.parse(req.body).values_at('title', 'footer') == %w[Menu Loja] }
    end

    it 'does not send the interactive message as plain text' do
      stub_send('send/button')

      service.send_message('5511988887777', interactive_message(2))

      expect(WebMock).not_to have_requested(:post, 'https://evogo.test/send/text')
    end
  end

  describe '#edit_message' do
    it 'sends the new text for the original message id' do
      stub_request(:post, 'https://evogo.test/message/edit').to_return(status: 200, body: { message: 'success' }.to_json)

      expect(service.edit_message('5511988887777', 'wamid-1', 'novo texto')).to be true
      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/message/edit')
          .with(body: { chat: '5511988887777@s.whatsapp.net', messageId: 'wamid-1', message: 'novo texto' }.to_json,
                headers: { 'apikey' => 'instance-token' })
      )
    end

    it 'reports a refused edit' do
      stub_request(:post, 'https://evogo.test/message/edit').to_return(status: 400, body: { error: 'too late' }.to_json)

      expect(service.edit_message('5511988887777', 'wamid-1', 'novo texto')).to be false
    end
  end

  describe '#react_to_message' do
    it 'reacts to a message from the contact' do
      stub_request(:post, 'https://evogo.test/message/react').to_return(status: 200, body: { message: 'success' }.to_json)

      expect(service.react_to_message('5511988887777', 'wamid-1', '👍', from_me: false)).to be true
      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/message/react')
          .with(body: { number: '5511988887777@s.whatsapp.net', id: 'wamid-1', reaction: '👍', fromMe: false }.to_json,
                headers: { 'apikey' => 'instance-token' })
      )
    end

    it 'names the author of a group member message' do
      stub_request(:post, 'https://evogo.test/message/react').to_return(status: 200, body: { message: 'success' }.to_json)

      service.react_to_message('120363111122223333@g.us', 'wamid-1', '👍', from_me: false, participant: '5511988887777@s.whatsapp.net')

      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/message/react')
          .with(body: { number: '120363111122223333@g.us', id: 'wamid-1', reaction: '👍', fromMe: false,
                        participant: '5511988887777@s.whatsapp.net' }.to_json)
      )
    end

    it 'asks EvoGO to remove the reaction when the emoji is blank' do
      stub_request(:post, 'https://evogo.test/message/react').to_return(status: 200, body: { message: 'success' }.to_json)

      service.react_to_message('5511988887777', 'wamid-1', '', from_me: true)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/message/react').with(body: hash_including('reaction' => 'remove'))
    end

    it 'reports a refused reaction' do
      stub_request(:post, 'https://evogo.test/message/react').to_return(status: 500, body: { error: 'client disconnected' }.to_json)

      expect(service.react_to_message('5511988887777', 'wamid-1', '👍', from_me: false)).to be false
    end
  end

  describe '#get_connection_status' do
    def stub_status(connected:, logged_in:)
      stub_request(:get, 'https://evogo.test/instance/status')
        .to_return(
          status: 200,
          body: { data: { Connected: connected, LoggedIn: logged_in, Name: 'Biz' } }.to_json,
          headers: { 'Content-Type' => 'application/json' }
        )
    end

    it 'caches a live connection' do
      stub_status(connected: true, logged_in: true)

      result = service.get_connection_status(force_api_check: true)

      expect(result[:connected]).to be(true)
      expect(channel.reload.provider_config['connection_status']).to eq('open')
    end

    it 'writes the disconnected state back instead of leaving a stale open' do
      channel.merge_provider_config!('connected' => true, 'connection_status' => 'open')
      stub_status(connected: true, logged_in: false)

      service.get_connection_status(force_api_check: true)

      expect(channel.reload.provider_config['connected']).to be(false)
      expect(channel.provider_config['connection_status']).to eq('close')
    end

    it 'leaves a pairing attempt alone' do
      channel.merge_provider_config!('connection_status' => 'connecting')
      stub_status(connected: false, logged_in: false)

      service.get_connection_status(force_api_check: true)

      expect(channel.reload.provider_config['connection_status']).to eq('connecting')
    end
  end

  describe '#message_delay' do
    it 'treats delay_time as seconds' do
      channel.merge_provider_config!('delay_enabled' => true, 'delay_time' => 120)
      stub_send('send/text')

      service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/text')
        .with { |req| JSON.parse(req.body)['delay'] == 120_000 }
    end
  end

  describe 'a send that never reaches Evolution GO' do
    it 'tells the agent the instance is not configured' do
      channel.merge_provider_config!('instance_token' => nil)

      expect(service.send_message('5511988887777', message)).to be_nil
      expect(message.reload).to be_failed
      expect(message.external_error).to eq(I18n.t('errors.whatsapp.evolution_go.instance_not_configured'))
    end

    it 'tells the agent the contact has no number' do
      expect(service.send_message('', message)).to be_nil
      expect(message.reload.external_error).to eq(I18n.t('errors.whatsapp.evolution_go.missing_number'))
    end

    it 'shows the number that could not be used' do
      expect(service.send_message('+55 (27) 99899-9017', message)).to be_nil
      expect(message.reload.external_error)
        .to eq(I18n.t('errors.whatsapp.evolution_go.invalid_number', number: '+55 (27) 99899-9017'))
    end
  end

  describe 'a send Evolution GO does not answer in time' do
    it 'keeps the claimed id so the receipt that comes later still finds the message' do
      stub_request(:post, 'https://evogo.test/send/text').to_raise(Net::ReadTimeout)

      expect(service.send_message('5511988887777', message)).to be_nil

      source_id = message.reload.source_id
      expect(source_id).to be_present
      expect(WebMock).to(have_requested(:post, 'https://evogo.test/send/text').with { |req| JSON.parse(req.body)['id'] == source_id })
    end

    it 'warns the agent that the message may still be delivered' do
      stub_request(:post, 'https://evogo.test/send/text').to_raise(Net::ReadTimeout)

      service.send_message('5511988887777', message)

      expect(message.reload).to be_failed
      expect(message.external_error).to eq(I18n.t('errors.whatsapp.evolution_go.send_timeout'))
    end

    it 'keeps the claimed id when the first attachment is the one left unanswered' do
      message.attachments.create!(account_id: channel.account_id, file_type: :image,
                                  file: { io: StringIO.new('a'), filename: 'a.png', content_type: 'image/png' })
      stub_request(:post, 'https://evogo.test/send/media').to_raise(Net::ReadTimeout)

      service.send_message('5511988887777', message.reload)

      source_id = message.reload.source_id
      expect(source_id).to be_present
      expect(WebMock).to(have_requested(:post, 'https://evogo.test/send/media').with { |req| JSON.parse(req.body)['id'] == source_id })
    end

    it 'keeps the claimed id when the attachments after the first are left unanswered too' do
      2.times do |i|
        message.attachments.create!(account_id: channel.account_id, file_type: :image,
                                    file: { io: StringIO.new(i.to_s), filename: "#{i}.png", content_type: 'image/png' })
      end
      stub_request(:post, 'https://evogo.test/send/media').to_raise(Net::ReadTimeout)

      service.send_message('5511988887777', message.reload)

      source_id = message.reload.source_id
      expect(source_id).to be_present
      expect(WebMock).to(have_requested(:post, 'https://evogo.test/send/media').with { |req| JSON.parse(req.body)['id'] == source_id })
    end

    it 'keeps warning the agent when a later attachment fails for another reason' do
      2.times do |i|
        message.attachments.create!(account_id: channel.account_id, file_type: :image,
                                    file: { io: StringIO.new(i.to_s), filename: "#{i}.png", content_type: 'image/png' })
      end
      stub_request(:post, 'https://evogo.test/send/media')
        .to_raise(Net::ReadTimeout).then
        .to_return(status: 500, body: { message: 'could not fetch the media' }.to_json, headers: { 'Content-Type' => 'application/json' })

      service.send_message('5511988887777', message.reload)

      expect(message.reload.external_error).to eq(I18n.t('errors.whatsapp.evolution_go.send_timeout'))
    end

    it 'keeps the claimed id of a location left unanswered' do
      message.attachments.create!(account_id: channel.account_id, file_type: :location, coordinates_lat: -23.5, coordinates_long: -46.6)
      stub_request(:post, 'https://evogo.test/send/location').to_raise(Net::ReadTimeout)

      service.send_message('5511988887777', message.reload)

      source_id = message.reload.source_id
      expect(source_id).to be_present
      expect(WebMock).to(have_requested(:post, 'https://evogo.test/send/location').with { |req| JSON.parse(req.body)['id'] == source_id })
    end

    it 'releases the claimed id when the connection never opened, since nothing was sent' do
      stub_request(:post, 'https://evogo.test/send/text').to_raise(Net::OpenTimeout)

      service.send_message('5511988887777', message)

      expect(message.reload.source_id).to be_nil
      expect(message.external_error).not_to eq(I18n.t('errors.whatsapp.evolution_go.send_timeout'))
    end
  end

  describe 'a message carrying a link' do
    it 'goes out through send/text like any other text' do
      stub_send('send/text')
      message = create(:message, conversation: conversation, inbox: channel.inbox,
                                 message_type: :outgoing, content: 'olha isso https://example.com/promo',
                                 content_attributes: { 'link_preview' => { 'url' => 'https://example.com/promo' } })

      sent_id = service.send_message('5511988887777', message)

      expect(WebMock).to have_requested(:post, 'https://evogo.test/send/text')
        .with { |req| JSON.parse(req.body)['text'] == 'olha isso https://example.com/promo' }
      expect(WebMock).not_to have_requested(:post, 'https://evogo.test/send/link')
      expect(sent_id).to eq('returned-id')
    end
  end

  describe '#get_pairing_code' do
    it 'registers the webhook before pairing, since /instance/pair takes no webhookUrl' do
      stub_request(:post, 'https://evogo.test/instance/connect').to_return(status: 200, body: '{}')
      stub_request(:post, 'https://evogo.test/instance/pair')
        .to_return(status: 200, body: { data: { PairingCode: '1234-5678' } }.to_json,
                   headers: { 'Content-Type' => 'application/json' })

      service.get_pairing_code(phone_number: '5511988887777')

      expect(WebMock).to have_requested(:post, 'https://evogo.test/instance/connect')
    end
  end
end
