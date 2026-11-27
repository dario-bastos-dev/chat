# The phone numbers an agent asked to put in a WhatsApp group, as the digits Evolution GO takes.
# Picked contacts arrive in e164 and typed numbers however they were typed, so only the digits are
# kept; anything that is not a full international number is refused before WhatsApp is asked.
class Whatsapp::GroupParticipantNumbers
  VALID_NUMBER = /\A\d{8,15}\z/
  # WhatsApp caps a group at 1024 members, but adding numbers in bulk is what gets a number banned:
  # anything past this is better reached with the invite link.
  MAX_PER_REQUEST = 50

  def self.parse!(values)
    numbers = Array(values).map { |value| value.to_s.gsub(/[\s()+.-]/, '') }.compact_blank.uniq
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :participants_required) if numbers.empty?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :too_many_participants, count: MAX_PER_REQUEST) if numbers.size > MAX_PER_REQUEST

    invalid = numbers.find { |number| !number.match?(VALID_NUMBER) }
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :invalid_number, number: invalid) if invalid

    numbers
  end
end
