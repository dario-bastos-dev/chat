# Resolve quem recebe uma campanha a partir das etiquetas e das etapas do CRM escolhidas.
#
# Dentro de cada grupo basta casar com um item (qualquer uma das etiquetas, qualquer uma das
# etapas); entre os grupos vale a intersecao: etiqueta "VIP" + etapa "Proposta" alcanca so os
# VIPs que tem um negocio em Proposta. Um grupo vazio nao filtra, e sem nenhum dos dois nao ha
# publico.
#
# A etapa e sempre do contato: no alvo "conversations" entram as conversas abertas da caixa cujo
# contato tem negocio na etapa, mesmo que a conversa nao esteja vinculada a esse negocio.
class Campaigns::AudienceResolver
  pattr_initialize [:account!, :inbox_id, :target_type, :label_ids, :stage_ids]

  def self.for_campaign(campaign)
    new(
      account: campaign.account,
      inbox_id: campaign.inbox_id,
      target_type: campaign.audience_target_type,
      label_ids: campaign.audience_ids('Label'),
      stage_ids: campaign.audience_ids('Stage')
    )
  end

  def target_conversations?
    target_type == 'conversations'
  end

  def recipients
    target_conversations? ? conversations : contacts
  end

  def contacts
    filter(account.contacts, contact_column: :id)
  end

  def conversations
    filter(account.conversations.where(inbox_id: inbox_id, status: :open), contact_column: :contact_id)
  end

  private

  def filter(scope, contact_column:)
    return scope.none if label_ids.blank? && stage_ids.blank?

    # Etiquetas que deixaram de existir viram uma lista vazia, e tagged_with([]) devolve none:
    # o publico encolhe em vez de passar a incluir todos os contatos da etapa.
    scope = scope.tagged_with(label_titles, any: true) if label_ids.present?
    scope = scope.where(contact_column => contacts_in_stages) if stage_ids.present?
    scope
  end

  def label_titles
    account.labels.where(id: label_ids).pluck(:title)
  end

  # Sem filtro de status: a etapa ja define o status do negocio (Ganho/Perdido), e quem escolhe
  # uma etapa de fechamento quer justamente esses contatos.
  def contacts_in_stages
    account.deals.where(stage_id: stage_ids).select(:contact_id)
  end
end
