require 'rails_helper'

describe Whatsapp::EvolutionGoLidLookupJob do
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
  let(:inbox) { channel.inbox }
  let(:account) { inbox.account }
  let(:phone_jid) { '12369902919@s.whatsapp.net' }
  let!(:contact) { create(:contact, account: account, name: 'Alexandre', phone_number: '+12369902919', identifier: nil) }

  before do
    create(:installation_config, name: 'EVOLUTIONGO_API_URL', value: 'https://evogo.test')
    create(:installation_config, name: 'EVOLUTIONGO_API_TOKEN', value: 'global-token')
    GlobalConfig.clear_cache
    create(:contact_inbox, contact: contact, inbox: inbox, source_id: '12369902919')
  end

  def stub_user_info(lid)
    stub_request(:post, 'https://evogo.test/user/info')
      .to_return(status: 200,
                 body: { message: 'success', data: { Users: { phone_jid => { Status: '', LID: lid } } } }.to_json,
                 headers: { 'Content-Type' => 'application/json' })
  end

  describe '.perform_unless_known' do
    it 'enqueues the lookup for a phone with no known lid' do
      expect { described_class.perform_unless_known(inbox, contact, phone_jid) }
        .to have_enqueued_job(described_class).with(inbox, contact, phone_jid)
    end

    it 'skips a contact whose lid is already mapped' do
      Channel::WhatsappLidMapping.create!(lid: '34149402468477', phone_number: '12369902919',
                                          account: account, inbox: inbox, contact: contact)

      expect { described_class.perform_unless_known(inbox, contact, phone_jid) }.not_to have_enqueued_job(described_class)
    end

    # WhatsApp still addresses some Brazilian numbers without the ninth digit, so the mapping saved
    # from a payload can hold a different spelling of the phone the contact was written to.
    it 'skips a contact whose lid was mapped under another spelling of the phone' do
      Channel::WhatsappLidMapping.create!(lid: '34149402468477', phone_number: '551188887777',
                                          account: account, inbox: inbox, contact: contact)

      expect { described_class.perform_unless_known(inbox, contact, '5511988887777@s.whatsapp.net') }
        .not_to have_enqueued_job(described_class)
    end

    # The send and its echo both ask, and a campaign asks once per message.
    it 'enqueues a single lookup while one is pending' do
      expect do
        2.times { described_class.perform_unless_known(inbox, contact, phone_jid) }
      end.to have_enqueued_job(described_class).exactly(:once)
    end

    it 'skips a jid that is not a phone' do
      expect { described_class.perform_unless_known(inbox, contact, '34149402468477@lid') }
        .not_to have_enqueued_job(described_class)
    end
  end

  describe '#perform' do
    it 'maps the lid evolution go reports to the phone and its contact' do
      stub_user_info('34149402468477@lid')

      described_class.perform_now(inbox, contact, phone_jid)

      mapping = Channel::WhatsappLidMapping.find_by!(account_id: account.id, lid: '34149402468477')
      expect(mapping.phone_number).to eq('12369902919')
      expect(mapping.contact_id).to eq(contact.id)
      expect(WebMock).to(
        have_requested(:post, 'https://evogo.test/user/info').with { |req| JSON.parse(req.body)['number'] == [phone_jid] }
      )
    end

    it 'stores nothing when no lid comes back' do
      stub_user_info(nil)

      expect { described_class.perform_now(inbox, contact, phone_jid) }.not_to change(Channel::WhatsappLidMapping, :count)
    end

    context 'when the reply already created a contact from the lid alone' do
      let!(:lid_contact) { create(:contact, account: account, name: 'Alexandre Soria', identifier: '34149402468477@lid') }
      let!(:lid_conversation) do
        lid_contact_inbox = create(:contact_inbox, contact: lid_contact, inbox: inbox, source_id: '34149402468477')
        create(:conversation, inbox: inbox, contact: lid_contact, contact_inbox: lid_contact_inbox)
      end

      it 'merges it into the contact that holds the phone' do
        stub_user_info('34149402468477@lid')

        described_class.perform_now(inbox, contact, phone_jid)

        expect(Contact.exists?(lid_contact.id)).to be(false)
        expect(lid_conversation.reload.contact_id).to eq(contact.id)
        expect(contact.reload.phone_number).to eq('+12369902919')
      end
    end

    context 'when the contact on that lid source_id has a phone of its own' do
      let!(:other_contact) do
        create(:contact, account: account, phone_number: '+5511988887777', identifier: '34149402468477@lid')
      end

      before { create(:contact_inbox, contact: other_contact, inbox: inbox, source_id: '34149402468477') }

      it 'leaves it alone' do
        stub_user_info('34149402468477@lid')

        described_class.perform_now(inbox, contact, phone_jid)

        expect(Contact.exists?(other_contact.id)).to be(true)
      end
    end
  end
end
