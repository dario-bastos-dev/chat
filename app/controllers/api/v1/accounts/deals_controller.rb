# frozen_string_literal: true

class Api::V1::Accounts::DealsController < Api::V1::Accounts::BaseController
  before_action :fetch_deal, only: [:show, :update, :destroy, :move, :assign, :win, :lose]

  def index
    @deals = Deals::Finder.new(scope: policy_scope(Deal), params: filter_params).perform
                          .includes(:contact, :assignee, :stage, :pipeline)
                          .sorted_by(params[:sort])
                          .page(params[:page])
                          .per(per_page)
  end

  def show
    authorize @deal
  end

  def create
    authorize Deal
    @deal = Current.account.deals.new(deal_params.except(:labels))
    @deal.stage = visible_stage!
    @deal.assignee = current_user if @deal.assignee_id.nil?
    ActiveRecord::Base.transaction do
      @deal.save!
      if params[:deal].key?(:labels)
        @deal.update_labels(params[:deal][:labels])
      end
      link_conversation if params[:conversation_id].present?
    end
  end

  def update
    authorize @deal
    ActiveRecord::Base.transaction do
      if params[:deal].key?(:labels)
        @deal.update_labels(params[:deal][:labels])
      end
      @deal.update!(deal_params.except(:labels))
    end
  end

  def destroy
    authorize @deal
    @deal.destroy!
    head :ok
  end

  # O import roda no backend, de forma assincrona, reaproveitando o DataImport
  # que ja existia para contatos: parser CSV de verdade, dedupe de contato e um
  # CSV de rejeitados com o motivo de cada linha.
  def import
    authorize Deal

    if params[:import_file].blank?
      render_could_not_create_error(I18n.t('errors.deals.import.missing_file'))
      return
    end

    ActiveRecord::Base.transaction do
      import = Current.account.data_imports.create!(data_type: 'deals')
      import.import_file.attach(params[:import_file])
    end

    head :ok
  end

  # Agendamento em massa pelo Kanban. A escolha da conversa de destino e a
  # deduplicacao por contato rodam no servidor: o front nao conhece as conversas
  # vinculadas de cada negocio nem os contatos por tras delas.
  def schedule_messages
    authorize Deal, :schedule_messages?

    # `conversation_deals: :conversation` e o preload que o servico realmente usa;
    # a caixa de entrada e o canal vem junto porque a validacao da mensagem os le.
    deals = policy_scope(Deal)
            .where(id: Array(params[:deal_ids]))
            .includes(conversation_deals: { conversation: { inbox: :channel } })
            .sorted_by(params[:sort])

    render json: Deals::MessageScheduler.new(
      account: Current.account,
      user_context: pundit_user,
      deals: deals,
      params: schedule_message_params
    ).perform
  end

  def move
    authorize @deal

    new_stage = policy_scope(Pipeline).find(@deal.pipeline_id).stages.find(params[:stage_id])

    @deal.move_to_stage!(
      new_stage,
      previous_deal: drop_neighbor(new_stage, params[:previous_deal_id]),
      next_deal: drop_neighbor(new_stage, params[:next_deal_id])
    )
    render :show
  end

  def assign
    authorize @deal
    
    @deal.update!(assignee_id: params[:assignee_id])
    render :show
  end

  def win
    authorize @deal
    @deal.mark_as_won!
    render :show
  end

  def lose
    authorize @deal
    
    if params[:lost_reason].blank?
      render_could_not_create_error('Lost reason is required')
    else
      @deal.mark_as_lost!(params[:lost_reason])
      render :show
    end
  end

  private

  def fetch_deal
    @deal = Current.account.deals.find(params[:id])
  end

  # Na ordem manual, o Kanban manda os cards que ficaram logo acima e logo abaixo
  # do solto. Um vizinho que ja saiu da etapa (board desatualizado) da 404, e o
  # Kanban recarrega o board.
  def drop_neighbor(stage, deal_id)
    return if deal_id.blank?

    policy_scope(Deal).where(stage_id: stage.id).find(deal_id)
  end

  # Guards against creating a deal inside a pipeline the user cannot see.
  def visible_stage!
    Stage.joins(:pipeline).merge(policy_scope(Pipeline)).find(deal_params[:stage_id])
  end

  DEFAULT_PER_PAGE = 25
  MAX_PER_PAGE = 100

  def per_page
    [(params[:per_page].presence || DEFAULT_PER_PAGE).to_i, MAX_PER_PAGE].min
  end

  def filter_params
    params.permit(:pipeline_id, :stage_id, :status, :assignee_id, :contact_id, :inbox_id,
                  :q, :label, :custom_field_key, :custom_field_value, :min_value, :max_value,
                  :created_from, :created_to)
          .to_h.symbolize_keys
  end

  def deal_params
    params.require(:deal).permit(
      :title, :value, :stage_id, :contact_id, :inbox_id,
      :assignee_id,
      custom_attributes: {},
      labels: []
    )
  end

  def schedule_message_params
    params.permit(:title, :content, :scheduled_at)
  end

  def link_conversation
    conversation = Current.account.conversations.find_by!(display_id: params[:conversation_id])
    ConversationDeal.create!(conversation: conversation, deal: @deal, is_primary: true)
  end
end
