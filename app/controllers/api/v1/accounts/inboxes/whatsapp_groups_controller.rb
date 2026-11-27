class Api::V1::Accounts::Inboxes::WhatsappGroupsController < Api::V1::Accounts::BaseController
  # WhatsApp caps a group subject at 100 characters.
  MAX_NAME_LENGTH = 100

  before_action :fetch_inbox
  rescue_from CustomExceptions::EvolutionGoGroupError, with: :render_error_response

  def create
    result = Whatsapp::EvolutionGoGroupCreationService.new(
      inbox: @inbox,
      user: Current.user,
      name: group_name,
      participants: Whatsapp::GroupParticipantNumbers.parse!(params[:participants]),
      description: params[:description].to_s.strip.presence,
      message: params[:message].to_s.strip.presence
    ).perform

    render json: { id: result[:conversation].display_id, not_added: result[:not_added] }
  end

  private

  def fetch_inbox
    @inbox = Current.account.inboxes.find(params[:inbox_id])
    authorize @inbox, :show?
  end

  def group_name
    name = params[:name].to_s.strip
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :name_required) if name.blank?
    raise CustomExceptions::EvolutionGoGroupError.new(reason: :name_too_long, count: MAX_NAME_LENGTH) if name.length > MAX_NAME_LENGTH

    name
  end
end
