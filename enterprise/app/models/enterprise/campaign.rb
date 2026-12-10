module Enterprise::Campaign
  extend ActiveSupport::Concern

  WHATSAPP_LITE_PROVIDERS = %w[evolution evolution_go].freeze

  # WhatsApp campaigns are sent by Whatsapp::OneoffCampaignService with its own cadence and resume from
  # processed_deliveries; the upstream cursor-based batch sending is not part of this fork.
  included do
    has_many :campaign_recipients, dependent: :delete_all
  end

  # The campaign analytics read campaign_recipients. The fork records them for WhatsApp Lite campaigns
  # (Evolution / Evolution GO), mirroring the one message the sender writes per recipient; see
  # Campaigns::RecipientSyncService.
  def tracks_lite_recipients?
    one_off? && WHATSAPP_LITE_PROVIDERS.include?(inbox.channel.try(:provider))
  end
end
