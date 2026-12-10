/**
 * Ordem dos cards dentro de uma etapa do Kanban. Espelha Deal::SORT_ORDERS no
 * backend, inclusive o desempate por id, para que um card reposicionado no
 * front caia no mesmo lugar em que o servidor o devolveria.
 */
export const DEAL_SORTS = {
  LAST_ACTIVITY_DESC: 'last_activity_at_desc',
  LAST_ACTIVITY_ASC: 'last_activity_at_asc',
  CREATED_AT_DESC: 'created_at_desc',
  CREATED_AT_ASC: 'created_at_asc',
  VALUE_DESC: 'value_desc',
  VALUE_ASC: 'value_asc',
  MANUAL: 'manual',
};

export const DEFAULT_DEAL_SORT = DEAL_SORTS.LAST_ACTIVITY_DESC;

// Negocio sem ultima atividade conta como o mais antigo, como no NULLS do backend.
const timestamp = date => (date ? new Date(date).getTime() : -Infinity);

// Cada ordem diz o campo comparado e a direcao; o id desempata na mesma direcao.
const SORT_FIELDS = {
  [DEAL_SORTS.LAST_ACTIVITY_DESC]: [
    deal => timestamp(deal.last_activity_at),
    -1,
  ],
  [DEAL_SORTS.LAST_ACTIVITY_ASC]: [deal => timestamp(deal.last_activity_at), 1],
  [DEAL_SORTS.CREATED_AT_DESC]: [deal => timestamp(deal.created_at), -1],
  [DEAL_SORTS.CREATED_AT_ASC]: [deal => timestamp(deal.created_at), 1],
  [DEAL_SORTS.VALUE_DESC]: [deal => Number(deal.value || 0), -1],
  [DEAL_SORTS.VALUE_ASC]: [deal => Number(deal.value || 0), 1],
  [DEAL_SORTS.MANUAL]: [deal => Number(deal.position || 0), 1],
};

const compareValues = (a, b) => {
  if (a === b) return 0;
  return a < b ? -1 : 1;
};

export const compareDeals = sortBy => {
  const [field, direction] =
    SORT_FIELDS[sortBy] || SORT_FIELDS[DEFAULT_DEAL_SORT];
  return (a, b) =>
    direction * (compareValues(field(a), field(b)) || a.id - b.id);
};

// Ordens que uma mensagem recebida muda: so nelas o aviso deal.activity
// justifica recarregar o board.
export const sortFollowsActivity = sortBy =>
  sortBy === DEAL_SORTS.LAST_ACTIVITY_DESC ||
  sortBy === DEAL_SORTS.LAST_ACTIVITY_ASC;
