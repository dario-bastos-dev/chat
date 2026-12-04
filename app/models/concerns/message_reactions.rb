# WhatsApp reactions, kept on the reacted message in content_attributes['reactions'] instead of as
# messages of their own, so they never touch the conversation. WhatsApp allows one reaction per
# participant: the business (every agent and the phone itself share one identity), the contact in
# a direct chat, or each member in a group. A newer reaction replaces the author's previous one and
# a blank emoji removes it.
#
# Entry: { 'emoji', 'from_me', 'author_jid' (group members only), 'name' (agent or bot that reacted
# from the dashboard, or the contact), 'reacted_at' }
module MessageReactions
  extend ActiveSupport::Concern

  class_methods do
    # A single emoji, flags and skin-tone or ZWJ sequences included. Plain digits and symbols that
    # Unicode also tags as Emoji are left out.
    def reaction_emoji?(text)
      text.grapheme_clusters.size == 1 && text.match?(/\p{Extended_Pictographic}|\p{Regional_Indicator}/)
    end
  end

  def reactions
    Array(content_attributes['reactions'])
  end

  def business_reaction
    reactions.find { |entry| entry['from_me'] }
  end

  # Returns false when the reaction was already recorded, as happens with the webhook echo of a
  # reaction sent from the dashboard.
  def record_reaction!(reaction)
    with_lock do
      previous, others = reactions.partition { |entry| same_reaction_author?(entry, reaction) }
      next false if already_recorded?(previous.first, reaction)

      updated = others
      updated += [reaction.merge('reacted_at' => Time.current.iso8601)] if reaction['emoji'].present?
      update!(content_attributes: content_attributes.merge('reactions' => updated))
    end
  end

  private

  # The echo of a dashboard reaction carries no name and can land before the dashboard records its
  # own: the same emoji then counts as new only when it brings the name of who reacted.
  def already_recorded?(previous, reaction)
    return false unless previous&.dig('emoji') == reaction['emoji'].presence

    reaction['name'].blank? || previous&.dig('name') == reaction['name']
  end

  def same_reaction_author?(entry, reaction)
    entry['from_me'] == reaction['from_me'] && entry['author_jid'] == reaction['author_jid']
  end
end
