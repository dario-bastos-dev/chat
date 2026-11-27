# A campaign recipient left out before sending. The community edition keeps no per-recipient record, so
# this does nothing here; Enterprise stores it for the campaign analytics.
class Campaigns::SkippedRecipientService
  pattr_initialize [:campaign!, :contact!, :reason!]

  def perform; end
end

Campaigns::SkippedRecipientService.prepend_mod_with('Campaigns::SkippedRecipientService')
