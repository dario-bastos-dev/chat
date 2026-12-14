# One delivery step of a WhatsApp campaign: sends to one recipient and schedules the next step.
# A campaign deleted before its next step fails to deserialize, and ApplicationJob discards the job.
class Campaigns::SendWhatsappCampaignJob < ApplicationJob
  queue_as :low

  def perform(campaign, delivery_run_id, sent_count = 0)
    Whatsapp::OneoffCampaignService.new(campaign: campaign).perform(delivery_run_id: delivery_run_id, sent_count: sent_count)
  end
end
