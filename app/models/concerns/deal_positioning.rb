# Ordem manual dos negocios dentro de uma etapa do Kanban (ordenacao `manual`).
# As posicoes sao espacadas: soltar um card entre dois outros normalmente grava
# so o card movido. Quando o espaco entre os vizinhos acaba, o vizinho de baixo
# e tudo o que vem depois dele descem de uma vez.
module DealPositioning
  extend ActiveSupport::Concern

  POSITION_GAP = 1024

  included do
    # Quem entra numa etapa (criacao, arrasto, edicao, automacao, ganho/perda)
    # vai para o topo dela, onde quem o moveu consegue ve-lo.
    before_save :place_at_top_of_stage, if: :will_save_change_to_stage_id?
  end

  # Grava a posicao escolhida no Kanban, entre os cards que ficaram acima e
  # abaixo do solto. Mudar so a ordem nao e atividade do negocio, entao nao
  # dispara deal.updated (webhooks e automacoes) nem mexe na ultima atividade.
  def reposition_between!(previous_deal, next_deal)
    update_columns(position: position_between(previous_deal, next_deal)) # rubocop:disable Rails/SkipsModelValidations
  end

  private

  def place_at_top_of_stage
    top = other_deals_in_stage.minimum(:position)
    self.position = top.nil? ? 0 : top - POSITION_GAP
  end

  def other_deals_in_stage
    Deal.where(stage_id: stage_id).where.not(id: id)
  end

  def position_between(previous_deal, next_deal)
    return next_deal.position - POSITION_GAP if previous_deal.nil?
    return previous_deal.position + POSITION_GAP if next_deal.nil?

    open_gap_before(next_deal) if next_deal.position - previous_deal.position < 2
    previous_deal.position + ((next_deal.reload.position - previous_deal.position) / 2)
  end

  # Desce o vizinho de baixo e os que vem depois dele, na mesma ordem do
  # `sorted_by('manual')`: posicao e, no empate, id.
  def open_gap_before(next_deal)
    position = Deal.arel_table[:position]
    id = Deal.arel_table[:id]
    from_next_deal = position.gt(next_deal.position).or(position.eq(next_deal.position).and(id.gteq(next_deal.id)))

    # Um UPDATE so para a etapa inteira; os negocios deslocados nao mudaram de fato.
    other_deals_in_stage.where(from_next_deal).update_all(position: position + POSITION_GAP) # rubocop:disable Rails/SkipsModelValidations
  end
end
