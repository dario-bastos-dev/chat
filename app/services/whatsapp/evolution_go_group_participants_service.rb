# Adds people to a WhatsApp group from its conversation. Evolution GO reports success even for the
# numbers WhatsApp turned away, so the roster is read again afterwards: that is what says who got
# in, and it becomes the conversation's new copy of the members.
class Whatsapp::EvolutionGoGroupParticipantsService
  pattr_initialize [:conversation!, :user!, :participants!]

  # Returns who joined, who was in the group already and who WhatsApp kept out; the last can still
  # be sent the invite link.
  def perform
    ensure_members_can_be_added!

    # Read before the roster below replaces it.
    previous_phones = stored_member_phones
    provider.add_group_participants(group_jid, participants)
    roster = fresh_roster
    store_roster(roster)

    result = classify(roster, previous_phones)
    record_activity(result[:added]) if result[:added].any?
    result
  end

  private

  def ensure_members_can_be_added!
    raise ActiveRecord::RecordNotFound unless conversation.contact.whatsapp_group?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :groups_disabled) unless inbox.channel.evolution_go_groups_enabled?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :not_admin) unless can_add_members?
  end

  def fresh_roster
    Whatsapp::EvolutionGoGroupRoster.new(inbox: inbox, group_info: provider.fetch_group_info(group_jid) || {})
  end

  def inbox
    conversation.inbox
  end

  def provider
    @provider ||= inbox.channel.provider_service
  end

  def group_jid
    conversation.contact.identifier
  end

  def stored_attributes
    conversation.additional_attributes || {}
  end

  # Only a group that says only admins add people (admin_add) can turn the request away here. A
  # group stored before that setting was recorded, or a roster that does not list this number,
  # cannot tell: WhatsApp decides.
  def can_add_members?
    return true unless stored_attributes['group_member_add_mode'] == 'admin_add'

    business_member.nil? || business_member['admin'] == true
  end

  def business_member
    business_digits = inbox.channel.phone_number.to_s.delete('+')
    Array(stored_attributes['group_participants']).find do |member|
      member['phone'].to_s.split('@').first == business_digits
    end
  end

  def store_roster(roster)
    return unless roster.known?

    conversation.update!(additional_attributes: stored_attributes.merge(roster.attributes))
  end

  # WhatsApp does not complain about someone who is in the group already, so the roster stored
  # before the request is what tells them apart from who just joined.
  def stored_member_phones
    Whatsapp::EvolutionGoGroupRoster.phone_digits(
      Array(stored_attributes['group_participants']).flat_map { |member| member.values_at('phone', 'jid') }
    )
  end

  # Without a fresh roster there is nothing to tell who joined from who did not, and Evolution GO
  # did accept them all.
  def classify(roster, previous_phones)
    result = { added: [], already_members: [], not_added: [] }
    participants.each do |number|
      result[outcome(number, roster, previous_phones)] << "+#{number}"
    end
    result
  end

  def outcome(number, roster, previous_phones)
    return :not_added if roster.known? && !roster.includes_phone?(number)
    return :already_members if Whatsapp::EvolutionGoGroupRoster.phone_among?(number, previous_phones)

    :added
  end

  def record_activity(added)
    content = I18n.t('conversations.activity.whatsapp_group.participants_added',
                     user_name: user.name, participants: added.to_sentence)
    ::Conversations::ActivityMessageJob.perform_later(
      conversation,
      { account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :activity, content: content }
    )
  end
end
