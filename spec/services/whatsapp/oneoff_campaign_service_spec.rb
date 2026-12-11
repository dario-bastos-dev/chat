require 'rails_helper'

describe Whatsapp::OneoffCampaignService do
  let(:account) { create(:account) }
  let!(:whatsapp_channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false)
  end
  let!(:whatsapp_inbox) { whatsapp_channel.inbox }
  let(:label1) { create(:label, account: account) }
  let(:label2) { create(:label, account: account) }
  let!(:campaign) do
    create(:campaign, inbox: whatsapp_inbox, account: account,
                      audience: [{ type: 'Label', id: label1.id }, { type: 'Label', id: label2.id }],
                      template_params: template_params)
  end
  let(:template_params) do
    {
      'name' => 'ticket_status_updated',
      'namespace' => '23423423_2342423_324234234_2343224',
      'category' => 'UTILITY',
      'language' => 'en',
      'processed_params' => { 'body' => { 'name' => 'John', 'ticket_id' => '2332' } }
    }
  end

  before do
    # Stub HTTP requests to WhatsApp API
    stub_request(:post, /graph\.facebook\.com.*messages/)
      .to_return(status: 200, body: { messages: [{ id: 'message_id_123' }] }.to_json, headers: { 'Content-Type' => 'application/json' })

    # Ensure the service uses our mocked channel object by stubbing the whole delegation chain
    # Using allow_any_instance_of here because the service is instantiated within individual tests
    # and we need to mock the delegated channel method for proper test isolation
    allow_any_instance_of(described_class).to receive(:channel).and_return(whatsapp_channel) # rubocop:disable RSpec/AnyInstance
  end

  # Starts the campaign the way the scheduler does and runs every delivery step it schedules.
  def deliver(campaign_to_send)
    perform_enqueued_jobs { campaign_to_send.trigger! }
  end

  describe '#perform' do
    before do
      # Enable WhatsApp campaigns feature flag for all tests
      account.enable_features!(:campaigns)
      # Campaign#set_display_id reloads the record after commit, and the create broadcast then caches
      # its own Account copy with the flag off; drop it so the service reads the account as saved.
      campaign.reload
    end

    context 'when campaign validation fails' do
      it 'raises error when campaign is not a WhatsApp campaign' do
        sms_channel = create(:channel_sms, account: account)
        sms_inbox = create(:inbox, channel: sms_channel, account: account)
        invalid_campaign = create(:campaign, inbox: sms_inbox, account: account)

        expect { described_class.new(campaign: invalid_campaign).perform(delivery_run_id: 'run-1') }
          .to raise_error "Invalid campaign #{invalid_campaign.id}"
      end

      it 'raises error when campaign is not oneoff' do
        allow(campaign).to receive(:one_off?).and_return(false)

        expect { described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1') }.to raise_error "Invalid campaign #{campaign.id}"
      end

      it 'raises error when channel provider is not whatsapp_cloud' do
        whatsapp_channel.update!(provider: 'default')

        expect { described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1') }.to raise_error 'WhatsApp Cloud provider required'
      end

      it 'raises error when WhatsApp campaigns feature is not enabled' do
        account.disable_features!(:campaigns)

        expect { described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1') }.to raise_error 'WhatsApp campaigns feature not enabled'
      end
    end

    context 'when campaign is valid' do
      it 'marks campaign as completed' do
        deliver(campaign)

        expect(campaign.reload.completed?).to be true
      end

      it 'marks the campaign completed after processing the audience' do
        contact = create(:contact, :with_phone_number, account: account)
        contact.update_labels([label1.title])

        expect(whatsapp_channel).to receive(:send_template) do
          expect(campaign.reload.completed?).to be false
        end

        deliver(campaign)

        expect(campaign.reload.completed?).to be true
      end

      it 'broadcasts the delivery progress while the campaign is processing' do
        contact = create(:contact, :with_phone_number, account: account)
        contact.update_labels([label1.title])
        broadcasted_progress = []
        allow(Dispatcher).to receive(:dispatch).and_wrap_original do |original, event_name, timestamp, data, *rest|
          if event_name == Events::Types::CAMPAIGN_UPDATED && data[:campaign].processing?
            broadcasted_progress << data[:campaign].processed_deliveries.dup
          end
          original.call(event_name, timestamp, data, *rest)
        end

        deliver(campaign)

        expect(broadcasted_progress).to include([contact.id])
      end

      it 'processes contacts with matching labels' do
        contact_with_label1, contact_with_label2, contact_with_both_labels =
          create_list(:contact, 3, :with_phone_number, account: account)
        contact_with_label1.update_labels([label1.title])
        contact_with_label2.update_labels([label2.title])
        contact_with_both_labels.update_labels([label1.title, label2.title])

        expect(whatsapp_channel).to receive(:send_template).exactly(3).times

        deliver(campaign)
      end

      it 'stays paused when pause_after is reached before the audience ends' do
        create_list(:contact, 2, :with_phone_number, account: account).each { |contact| contact.update_labels([label1.title]) }
        campaign.update!(pause_after: 1)
        allow(whatsapp_channel).to receive(:send_template)

        deliver(campaign)

        expect(campaign.reload).to be_paused
        expect(campaign.processed_deliveries.size).to eq(1)
      end

      it 'sends only to the labelled contacts with a deal in the selected CRM stage' do
        pipeline = create(:pipeline, account: account)
        proposal = create(:stage, pipeline: pipeline, position: 1)
        negotiation = create(:stage, pipeline: pipeline, position: 2)
        in_proposal, in_negotiation = create_list(:contact, 2, :with_phone_number, account: account)
        [in_proposal, in_negotiation].each { |contact| contact.update_labels([label1.title]) }
        create(:deal, account: account, contact: in_proposal, pipeline: pipeline, stage: proposal)
        create(:deal, account: account, contact: in_negotiation, pipeline: pipeline, stage: negotiation)
        campaign.update!(audience: [{ type: 'Label', id: label1.id }, { type: 'Stage', id: proposal.id }])

        expect(whatsapp_channel).to receive(:send_template).once.with(in_proposal.phone_number, anything, anything)

        deliver(campaign)

        expect(campaign.reload.processed_deliveries).to eq([in_proposal.id])
      end

      it 'skips contacts without phone numbers' do
        contact_without_phone = create(:contact, account: account, phone_number: nil)
        contact_without_phone.update_labels([label1.title])

        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end

      it 'sends to the contact BSUID when the contact has no phone number and exactly one WhatsApp identity' do
        contact = create(:contact, account: account, phone_number: nil)
        contact.update_labels([label1.title])
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.2081978709342942')

        expect(whatsapp_channel).to receive(:send_template).with(
          'IN.2081978709342942',
          hash_including(
            name: 'ticket_status_updated',
            namespace: '23423423_2342423_324234234_2343224',
            lang_code: 'en'
          ),
          nil
        )

        deliver(campaign)
      end

      it 'does not send when the contact has parent and regular BSUID aliases' do
        contact = create(:contact, account: account, phone_number: nil)
        contact.update_labels([label1.title])
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.ENT.9081726354')
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.2081978709342942')

        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end

      it 'does not infer lifecycle rotation from conversation presence alone' do
        contact = create(:contact, account: account, phone_number: nil)
        contact.update_labels([label1.title])
        previous_contact_inbox = create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.PREVIOUSBSUID')
        create(:conversation, account: account, inbox: whatsapp_inbox, contact: contact, contact_inbox: previous_contact_inbox)
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.CURRENTBSUID')

        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end

      it 'does not send when a phone-less contact has multiple WhatsApp identities in the campaign inbox' do
        contact = create(:contact, account: account, phone_number: nil)
        contact.update_labels([label1.title])
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.2081978709342942')
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.2081978709342943')

        allow(Rails.logger).to receive(:info)
        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end

      it 'does not submit authentication templates for BSUID-only contacts' do
        contact = create(:contact, account: account, phone_number: nil)
        contact.update_labels([label1.title])
        create(:contact_inbox, contact: contact, inbox: whatsapp_inbox, source_id: 'IN.2081978709342942')
        whatsapp_channel.update!(
          message_templates: [
            {
              'name' => 'ticket_status_updated',
              'language' => 'en',
              'category' => 'AUTHENTICATION'
            }
          ]
        )

        allow(Rails.logger).to receive(:info)
        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end

      it 'uses template processor service to process templates' do
        contact = create(:contact, :with_phone_number, account: account)
        contact.update_labels([label1.title])

        expect(Whatsapp::TemplateProcessorService).to receive(:new)
          .with(channel: whatsapp_channel, template_params: template_params)
          .and_call_original

        deliver(campaign)
      end

      it 'sends template message with correct parameters' do
        contact = create(:contact, :with_phone_number, account: account)
        contact.update_labels([label1.title])

        expect(whatsapp_channel).to receive(:send_template).with(
          contact.phone_number,
          hash_including(
            name: 'ticket_status_updated',
            namespace: '23423423_2342423_324234234_2343224',
            lang_code: 'en',
            parameters: array_including(
              hash_including(
                type: 'body',
                parameters: array_including(
                  hash_including(type: 'text', parameter_name: 'name', text: 'John'),
                  hash_including(type: 'text', parameter_name: 'ticket_id', text: '2332')
                )
              )
            )
          ),
          nil
        )

        deliver(campaign)
      end

      it 'processes liquid variables in template parameters' do
        contact = create(:contact, :with_phone_number, account: account, name: 'Jane Smith', email: 'jane@example.com')
        contact.update_labels([label1.title])

        campaign_with_liquid = create(:campaign, inbox: whatsapp_inbox, account: account,
                                                 audience: [{ type: 'Label', id: label1.id }],
                                                 template_params: {
                                                   'name' => 'ticket_status_updated',
                                                   'namespace' => '23423423_2342423_324234234_2343224',
                                                   'category' => 'UTILITY',
                                                   'language' => 'en',
                                                   'processed_params' => {
                                                     'body' => {
                                                       'name' => '{{contact.name}}',
                                                       'ticket_id' => '{{contact.email}}'
                                                     }
                                                   }
                                                 })

        contact_drop_name = ContactDrop.new(contact).name

        expect(whatsapp_channel).to receive(:send_template).with(
          contact.phone_number,
          hash_including(
            name: 'ticket_status_updated',
            namespace: '23423423_2342423_324234234_2343224',
            lang_code: 'en',
            parameters: array_including(
              hash_including(
                type: 'body',
                parameters: array_including(
                  hash_including(type: 'text', parameter_name: 'name', text: contact_drop_name),
                  hash_including(type: 'text', parameter_name: 'ticket_id', text: contact.email)
                )
              )
            )
          ),
          nil
        )

        deliver(campaign_with_liquid)
      end

      it 'skips contacts when liquid variables resolve to blank values' do
        contact = create(:contact, :with_phone_number, account: account, name: 'Jane', email: nil)
        contact.update_labels([label1.title])

        campaign_with_blank_liquid = create(:campaign, inbox: whatsapp_inbox, account: account,
                                                       audience: [{ type: 'Label', id: label1.id }],
                                                       template_params: {
                                                         'name' => 'test_template',
                                                         'namespace' => 'test_namespace',
                                                         'language' => 'en',
                                                         'processed_params' => {
                                                           'body' => {
                                                             'email' => '{{contact.email}}'
                                                           }
                                                         }
                                                       })

        expect(whatsapp_channel).not_to receive(:send_template)
        expect(Rails.logger).to receive(:info).with("Skipping contact #{contact.name} - liquid variables resolved to blank values")
        allow(Rails.logger).to receive(:info)

        deliver(campaign_with_blank_liquid)
      end
    end

    context 'when a single delivery step runs' do
      let!(:first_contact) { create(:contact, :with_phone_number, account: account) }
      let!(:second_contact) { create(:contact, :with_phone_number, account: account) }

      before do
        [first_contact, second_contact].each { |contact| contact.update_labels([label1.title]) }
        allow(whatsapp_channel).to receive(:send_template).and_return('message_id_123')
        campaign.update!(campaign_status: :processing, delivery_run_id: 'run-1', cadence_interval: 30)
      end

      it 'sends to one recipient and schedules the next one after the cadence instead of sleeping' do
        freeze_time do
          described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1')

          expect(Campaigns::SendWhatsappCampaignJob).to have_been_enqueued.with(campaign, 'run-1', 1).at(30.seconds.from_now)
        end
        expect(whatsapp_channel).to have_received(:send_template).once.with(first_contact.phone_number, anything, anything)
        expect(campaign.reload.processed_deliveries).to eq([first_contact.id])
      end

      it 'completes the campaign as soon as its last recipient is sent' do
        campaign.update!(processed_deliveries: [first_contact.id])

        described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1', sent_count: 1)

        expect(campaign.reload).to be_completed
        expect(Campaigns::SendWhatsappCampaignJob).not_to have_been_enqueued
      end

      it 'sends nothing once the campaign was paused' do
        campaign.paused!

        described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1')

        expect(whatsapp_channel).not_to have_received(:send_template)
        expect(Campaigns::SendWhatsappCampaignJob).not_to have_been_enqueued
        expect(campaign.reload).to be_paused
      end

      it 'sends nothing once the campaign was stopped' do
        campaign.completed!

        described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1')

        expect(whatsapp_channel).not_to have_received(:send_template)
        expect(Campaigns::SendWhatsappCampaignJob).not_to have_been_enqueued
      end

      it 'sends nothing from a run that a resume has replaced' do
        campaign.update!(delivery_run_id: 'run-2')

        described_class.new(campaign: campaign).perform(delivery_run_id: 'run-1')

        expect(whatsapp_channel).not_to have_received(:send_template)
        expect(campaign.reload.processed_deliveries).to be_empty
      end

      it 'sends nothing once the campaign was deleted' do
        Campaigns::SendWhatsappCampaignJob.perform_later(campaign, 'run-1')
        campaign.destroy!

        perform_enqueued_jobs(only: Campaigns::SendWhatsappCampaignJob)

        expect(whatsapp_channel).not_to have_received(:send_template)
      end
    end

    context 'when the audience targets conversations and one of them is a whatsapp group' do
      let!(:evolution_channel) do
        create(:channel_whatsapp, account: account, provider: 'evolution_go',
                                  provider_config: { 'instance_token' => 'token', 'instance_id' => 'id' },
                                  validate_provider_config: false, sync_templates: false,
                                  provider_instance_callbacks: false)
      end
      let(:evolution_inbox) { evolution_channel.inbox }
      let!(:group_campaign) do
        create(:campaign, inbox: evolution_inbox, account: account,
                          audience: [{ type: 'Label', id: label1.id }, { type: 'Target', value: 'conversations' }],
                          template_params: template_params)
      end
      let(:group_contact) { create(:contact, account: account, identifier: '120363111122223333@g.us', phone_number: nil) }
      let(:group_contact_inbox) do
        create(:contact_inbox, contact: group_contact, inbox: evolution_inbox, source_id: '120363111122223333@g.us')
      end
      let!(:group_conversation) do
        create(:conversation, contact: group_contact, contact_inbox: group_contact_inbox,
                              inbox: evolution_inbox, account: account, status: :open)
      end

      before { group_conversation.update_labels([label1.title]) }

      it 'does not deliver the campaign into the group' do
        expect { deliver(group_campaign) }.not_to change(Message, :count)
      end
    end

    context 'when template_params is missing' do
      let(:template_params) { nil }

      it 'skips contacts and logs error' do
        contact = create(:contact, :with_phone_number, account: account)
        contact.update_labels([label1.title])

        expect(Rails.logger).to receive(:error)
          .with("Skipping contact #{contact.name} - no template_params found for WhatsApp campaign")
        expect(whatsapp_channel).not_to receive(:send_template)

        deliver(campaign)
      end
    end

    context 'when send_template raises an error' do
      it 'logs error and continues processing remaining contacts' do
        contact_error, contact_success = create_list(:contact, 2, :with_phone_number, account: account)
        contact_error.update_labels([label1.title])
        contact_success.update_labels([label1.title])
        error_message = 'WhatsApp API error'

        allow(whatsapp_channel).to receive(:send_template).and_return(nil)

        expect(whatsapp_channel).to receive(:send_template).with(contact_error.phone_number, anything, nil).and_raise(StandardError, error_message)
        expect(whatsapp_channel).to receive(:send_template).with(contact_success.phone_number, anything, nil).once

        expect(Rails.logger).to receive(:error)
          .with("Failed to send WhatsApp template message to #{contact_error.phone_number}: #{error_message}")
        expect(Rails.logger).to receive(:error).with(/Backtrace:/)

        deliver(campaign)
        expect(campaign.reload.completed?).to be true
      end
    end
  end
end
