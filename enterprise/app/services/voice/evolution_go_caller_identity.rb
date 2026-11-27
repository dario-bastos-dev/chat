# The caller of an Evolution GO call, as the { source_ids:, contact_attributes: } that
# Voice::InboundCallBuilder resolves into a contact. A caller may come as a phone JID, a LID or
# both (CallCreator and CallCreatorAlt), and messages store a contact under the phone digits when
# they know them and under the LID digits otherwise, so the phone goes first and the LID after it:
# the call lands on whichever of the two a message already opened.
class Voice::EvolutionGoCallerIdentity
  PHONE_DOMAIN = '@s.whatsapp.net'.freeze
  LID_DOMAIN = '@lid'.freeze

  pattr_initialize [:inbox!, :data!]

  def perform
    { source_ids: [phone, lid].compact_blank, contact_attributes: contact_attributes }
  end

  # The JID EvoGO needs to decline the call.
  def call_creator
    caller_jids.first
  end

  private

  # The device suffix (`:12`) names the caller's phone or desktop, not the caller.
  def caller_jids
    @caller_jids ||= data.values_at('CallCreator', 'CallCreatorAlt', 'From').map { |jid| jid.to_s.gsub(/:[^@]+/, '') }.compact_blank
  end

  # Memoized even when nil, so a LID nobody paired is looked up once.
  def phone
    return @phone if defined?(@phone)

    @phone = digits(caller_jids.find { |jid| jid.end_with?(PHONE_DOMAIN) }) || mapped_phone
  end

  def lid
    @lid ||= digits(caller_jids.find { |jid| jid.end_with?(LID_DOMAIN) })
  end

  # A LID-only caller whose phone an earlier message already paired with that LID.
  def mapped_phone
    return if lid.blank?

    digits(Channel::WhatsappLidMapping.find_by(inbox_id: inbox.id, lid: lid)&.phone_number)
  end

  def digits(value)
    value.to_s.split('@').first.to_s.delete('^0-9').presence
  end

  # A call carries no profile name, so a new contact is named by its number until a message
  # brings the name.
  def contact_attributes
    return { name: lid, identifier: "#{lid}#{LID_DOMAIN}" } if phone.blank?

    { name: "+#{phone}", phone_number: "+#{phone}", identifier: "#{phone}#{PHONE_DOMAIN}" }
  end
end
