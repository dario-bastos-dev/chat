# A chat opened by phone number (a lead created by hand or by a form, a campaign) is often answered
# by LID alone, and that reply never names the phone. Unless the LID is already tied to the phone,
# the reply lands on a brand new contact. This asks Evolution GO for the LID and records the pair.
class Whatsapp::EvolutionGoLidLookupJob < ApplicationJob
  queue_as :low

  def self.perform_unless_known(inbox, contact, phone_jid)
    return if contact.blank? || !phone_jid.to_s.end_with?('@s.whatsapp.net')
    return if Channel::WhatsappLidMapping.by_phone(inbox.account_id, phone_jid.split('@').first).exists?

    perform_later(inbox, contact, phone_jid)
  end

  def perform(inbox, contact, phone_jid)
    lid = extract_lid_digits(inbox.channel.provider_service.fetch_lid(phone_jid))
    return Rails.logger.info("[EVOLUTION_GO LID] No LID found for #{phone_jid}") if lid.blank?

    Channel::WhatsappLidMapping.create_or_update_mapping!(
      lid: lid,
      phone_number: phone_jid.split('@').first,
      account_id: inbox.account_id,
      inbox_id: inbox.id,
      contact_id: contact.id
    )
    merge_lid_contact(inbox, contact, lid)
  end

  private

  # The reply may have beaten the lookup and already created a contact named by the LID alone.
  def merge_lid_contact(inbox, contact, lid)
    lid_contact = inbox.contact_inboxes.find_by(source_id: lid)&.contact
    return if lid_contact.blank? || lid_contact.id == contact.id
    return unless lid_contact.identifier == "#{lid}@lid" && lid_contact.phone_number.blank?

    Rails.logger.info "[EVOLUTION_GO LID] Merging LID contact #{lid_contact.id} into contact #{contact.id}"
    ContactMergeAction.new(account: inbox.account, base_contact: contact, mergee_contact: lid_contact).perform
  end

  def extract_lid_digits(lid_jid)
    return nil unless lid_jid.to_s.end_with?('@lid')

    digits = lid_jid.split('@').first.split(':').first
    digits if digits.match?(/\A\d+\z/)
  end
end
