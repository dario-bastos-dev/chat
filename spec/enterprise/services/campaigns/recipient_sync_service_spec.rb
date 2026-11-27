require 'rails_helper'

describe Campaigns::RecipientSyncService do
  let(:account) { create(:account) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'evolution_go',
                              provider_config: { 'instance_token' => 'token', 'instance_id' => 'id' },
                              validate_provider_config: false, sync_templates: false, provider_instance_callbacks: false)
  end
  let(:label) { create(:label, account: account) }
  let(:campaign) do
    create(:campaign, account: account, inbox: channel.inbox, message: 'Promo de hoje', cadence_interval: 1,
                      audience: [{ type: 'Label', id: label.id }])
  end
  let(:contact) { create(:contact, :with_phone_number, account: account) }
  let(:provider_message_id) { 'EVOGO-123' }

  before do
    account.enable_features!(:campaigns)
    contact.update_labels([label.title])
    campaign.reload
    allow_any_instance_of(Whatsapp::Providers::EvolutionGoService) # rubocop:disable RSpec/AnyInstance
      .to receive(:send_message).and_return(provider_message_id)
  end

  def send_campaign
    perform_enqueued_jobs(only: Campaigns::SyncRecipientJob) do
      Whatsapp::OneoffCampaignService.new(campaign: campaign).perform
    end
  end

  def receive_receipt(state)
    perform_enqueued_jobs(only: Campaigns::SyncRecipientJob) do
      Whatsapp::MessageStatusEvolutionGoService.new(
        inbox: channel.inbox,
        params: { 'state' => state, 'data' => { 'MessageIDs' => [provider_message_id], 'IsFromMe' => true } }
      ).perform
    end
  end

  def recipient_of(recipient_contact)
    campaign.campaign_recipients.find_by!(contact: recipient_contact)
  end

  it 'records the recipient as sent once the provider accepts the message' do
    send_campaign

    recipient = recipient_of(contact)
    expect(recipient).to be_sent
    expect(recipient.source_id).to eq(provider_message_id)
    expect(recipient.sent_at).to be_present
    expect(recipient.message_content).to eq('Promo de hoje')
    expect(recipient.inbox_id).to eq(channel.inbox.id)
  end

  it 'moves the recipient to delivered and then read with the Evolution GO receipts' do
    send_campaign

    receive_receipt('Delivered')
    expect(recipient_of(contact)).to be_delivered

    receive_receipt('Read')
    recipient = recipient_of(contact)
    expect(recipient).to be_read
    expect(recipient.read_at).to be_present
  end

  it 'records the recipient as failed with the reason when the provider rejects the message' do
    allow_any_instance_of(Whatsapp::Providers::EvolutionGoService).to receive(:send_message).and_return(nil) # rubocop:disable RSpec/AnyInstance

    send_campaign

    recipient = recipient_of(contact)
    expect(recipient).to be_failed
    expect(recipient.error_message).to eq('Failed to send message via WhatsApp Lite Provider')
  end

  it 'records a contact without a phone number as skipped' do
    contact_without_phone = create(:contact, account: account, phone_number: nil)
    contact_without_phone.update_labels([label.title])

    send_campaign

    recipient = recipient_of(contact_without_phone)
    expect(recipient).to be_skipped
    expect(recipient.error_message).to eq('Contact has no phone number')
  end

  it 'feeds the campaign analytics with the recorded recipients' do
    create(:contact, account: account, phone_number: nil).update_labels([label.title])

    send_campaign
    receive_receipt('Delivered')

    counts = campaign.campaign_recipients.group(:status).count
    expect(counts).to eq('delivered' => 1, 'skipped' => 1)
  end

  it 'does not move a delivered recipient back to sent when the sync of the provider id finishes last' do
    conversation = create(:conversation, account: account, inbox: channel.inbox, contact: contact)
    message = create(:message, account: account, inbox: channel.inbox, conversation: conversation, message_type: :outgoing,
                               source_id: provider_message_id, additional_attributes: { campaign_id: campaign.id })
    # Two workers sync the same recipient at once: the slower one read it while it was still queued.
    slower_sync = described_class.new(message: message)
    slower_sync.send(:recipient)

    Message.find(message.id).update!(status: :delivered)
    described_class.new(message: Message.find(message.id)).perform
    slower_sync.perform

    expect(recipient_of(contact)).to be_delivered
  end

  it 'records as sent a contact skipped in one conversation and reached through another' do
    Campaigns::SkippedRecipientService.new(campaign: campaign, contact: contact, reason: :missing_phone_number).perform
    conversation = create(:conversation, account: account, inbox: channel.inbox, contact: contact)
    message = create(:message, account: account, inbox: channel.inbox, conversation: conversation, message_type: :outgoing,
                               source_id: provider_message_id, additional_attributes: { campaign_id: campaign.id })

    described_class.new(message: message).perform

    recipient = recipient_of(contact)
    expect(recipient).to be_sent
    expect(recipient.source_id).to eq(provider_message_id)
    expect(recipient.error_message).to be_nil
  end

  it 'keeps no recipients for campaigns outside WhatsApp Lite' do
    cloud_channel = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud',
                                              validate_provider_config: false, sync_templates: false)
    cloud_campaign = create(:campaign, account: account, inbox: cloud_channel.inbox)
    conversation = create(:conversation, account: account, inbox: cloud_channel.inbox, contact: contact)
    message = create(:message, account: account, inbox: cloud_channel.inbox, conversation: conversation, message_type: :outgoing,
                               source_id: 'wamid.123', additional_attributes: { campaign_id: cloud_campaign.id })

    described_class.new(message: message).perform

    expect(cloud_campaign.campaign_recipients).to be_empty
  end
end
