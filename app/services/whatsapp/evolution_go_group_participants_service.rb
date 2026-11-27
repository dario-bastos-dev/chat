# Adds people to a WhatsApp group from its conversation. Evolution GO reports success even for the
# numbers WhatsApp turned away, so the roster is read again afterwards: that is what says who got
# in, and it becomes the conversation's new copy of the members.
class Whatsapp::EvolutionGoGroupParticipantsService
  pattr_initialize [:conversation!, :user!, :participants!]

  # Returns who joined and who did not; the latter can still be sent the invite link.
  def perform
    raise ActiveRecord::RecordNotFound unless conversation.contact.whatsapp_group?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :groups_disabled) unless inbox.channel.evolution_go_groups_enabled?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :not_admin) unless can_add_members?

    provider.add_group_participants(group_jid, participants)
    roster = Whatsapp::EvolutionGoGroupRoster.new(inbox: inbox, group_info: provider.fetch_group_info(group_jid) || {})
    store_roster(roster)

    added, not_added = partition(roster)
    record_activity(added) if added.any?
    { added: added, not_added: not_added }
  end

  private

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

  # Without a roster there is nothing to tell who joined from who did not, and Evolution GO did
  # accept them all.
  def partition(roster)
    added, not_added = participants.partition { |number| !roster.known? || roster.includes_phone?(number) }
    [added, not_added].map { |numbers| numbers.map { |number| "+#{number}" } }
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
