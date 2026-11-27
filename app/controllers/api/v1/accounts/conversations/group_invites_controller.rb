class Api::V1::Accounts::Conversations::GroupInvitesController < Api::V1::Accounts::Conversations::BaseController
  rescue_from CustomExceptions::EvolutionGoGroupError, CustomExceptions::ContactBlocked, with: :render_error_response

  def create
    conversation = Whatsapp::EvolutionGoGroupInviteService.new(
      group_conversation: @conversation,
      user: Current.user,
      phone_number: Whatsapp::GroupParticipantNumbers.parse!([params.require(:phone_number)]).first
    ).perform

    render json: { id: conversation.display_id }
  end
end
