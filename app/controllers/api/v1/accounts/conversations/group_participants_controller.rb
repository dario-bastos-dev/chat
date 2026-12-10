class Api::V1::Accounts::Conversations::GroupParticipantsController < Api::V1::Accounts::Conversations::BaseController
  rescue_from CustomExceptions::EvolutionGoGroupError, with: :render_error_response

  def create
    result = Whatsapp::EvolutionGoGroupParticipantsService.new(
      conversation: @conversation,
      user: Current.user,
      participants: Whatsapp::GroupParticipantNumbers.parse!(params[:participants])
    ).perform

    render json: result
  end
end
