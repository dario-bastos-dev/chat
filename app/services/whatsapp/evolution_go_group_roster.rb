# Who is in a WhatsApp group, as Evolution GO's /group/info reports it, in the shape the group
# conversation keeps in its additional_attributes. Mentions, the private conversation with a member
# and the members panel all read that copy instead of asking the API again.
class Whatsapp::EvolutionGoGroupRoster
  pattr_initialize [:inbox!, :group_info!]

  # The phone digits among a group's jids; lid ones name nobody by phone.
  def self.phone_digits(jids)
    jids.filter_map do |jid|
      jid.to_s.split('@').first.split(':').first if jid.to_s.end_with?('@s.whatsapp.net')
    end
  end

  # WhatsApp may know a Brazilian mobile with or without its ninth digit, so either spelling counts.
  def self.phone_among?(digits, phone_digits)
    variant = Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new.ninth_digit_variant(digits)
    [digits, variant].compact.intersect?(phone_digits)
  end

  def known?
    group_info['Participants'].present?
  end

  # WhatsApp bumps ParticipantVersionID whenever the roster changes, which is what lets a caller
  # skip a write when nothing did.
  def version
    group_info['ParticipantVersionID'].to_s
  end

  def attributes
    {
      'group_participants' => participants,
      'group_participant_count' => group_info['ParticipantCount'],
      'group_participants_version' => version,
      'group_member_add_mode' => group_info['MemberAddMode']
    }
  end

  def includes_phone?(digits)
    self.class.phone_among?(digits, member_phone_digits)
  end

  private

  def raw_participants
    group_info['Participants'] || []
  end

  # A member is addressed by their lid on a lid group and by their phone otherwise, so both are
  # kept. The owner counts as an admin: the distinction does not matter to anything downstream.
  def participants
    known = contact_names_by_phone
    raw_participants.map do |participant|
      phone = participant['PhoneNumber']
      {
        'jid' => participant['JID'],
        'lid' => participant['LID'],
        'phone' => phone,
        'name' => participant['DisplayName'].presence || known[phone.to_s.split('@').first],
        'admin' => participant['IsAdmin'] == true || participant['IsSuperAdmin'] == true
      }
    end
  end

  def member_phone_digits
    @member_phone_digits ||= self.class.phone_digits(raw_participants.flat_map { |participant| participant.values_at('PhoneNumber', 'JID') })
  end

  # EvoGO leaves DisplayName empty for anyone who is not in the phone's own address book, so a
  # member the account has already talked to is named after their contact. One query for the whole
  # roster, and only while the roster is being written, which the version id already makes rare.
  def contact_names_by_phone
    phones = raw_participants.filter_map { |p| p['PhoneNumber'].to_s.split('@').first.presence }
    return {} if phones.empty?

    inbox.account.contacts
         .where(phone_number: phones.map { |phone| "+#{phone}" })
         .pluck(:phone_number, :name)
         .to_h { |phone_number, name| [phone_number.delete_prefix('+'), name.presence] }
         .compact
  end
end
