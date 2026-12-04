import { compareDeals, sortFollowsActivity } from '../dealSort';

describe('compareDeals', () => {
  const older = { id: 1, created_at: '2026-09-01T10:00:00.000Z' };
  const newer = { id: 2, created_at: '2026-09-10T10:00:00.000Z' };

  it('puts the newest deal first for created_at_desc', () => {
    expect([older, newer].sort(compareDeals('created_at_desc'))).toEqual([
      newer,
      older,
    ]);
  });

  it('puts the oldest deal first for created_at_asc', () => {
    expect([newer, older].sort(compareDeals('created_at_asc'))).toEqual([
      older,
      newer,
    ]);
  });

  // Mesmo desempate do Deal::SORT_ORDERS: sem ele, o card movido cairia num
  // lugar diferente do que o servidor devolve no proximo refetch.
  it('breaks a created_at tie by id, descending, for created_at_desc', () => {
    const lowerId = { id: 3, created_at: '2026-09-05T10:00:00.000Z' };
    const higherId = { id: 7, created_at: '2026-09-05T10:00:00.000Z' };

    expect([lowerId, higherId].sort(compareDeals('created_at_desc'))).toEqual([
      higherId,
      lowerId,
    ]);
  });

  it('breaks a created_at tie by id, ascending, for created_at_asc', () => {
    const lowerId = { id: 3, created_at: '2026-09-05T10:00:00.000Z' };
    const higherId = { id: 7, created_at: '2026-09-05T10:00:00.000Z' };

    expect([higherId, lowerId].sort(compareDeals('created_at_asc'))).toEqual([
      lowerId,
      higherId,
    ]);
  });

  it('puts the most recent activity first and deals without activity last', () => {
    const idle = { id: 1, last_activity_at: '2026-09-01T10:00:00.000Z' };
    const busy = { id: 2, last_activity_at: '2026-09-10T10:00:00.000Z' };
    const never = { id: 3, last_activity_at: null };

    expect(
      [never, idle, busy].sort(compareDeals('last_activity_at_desc'))
    ).toEqual([busy, idle, never]);
  });

  it('puts deals idle the longest first, starting with those without activity', () => {
    const idle = { id: 1, last_activity_at: '2026-09-01T10:00:00.000Z' };
    const busy = { id: 2, last_activity_at: '2026-09-10T10:00:00.000Z' };
    const never = { id: 3, last_activity_at: null };

    expect(
      [busy, idle, never].sort(compareDeals('last_activity_at_asc'))
    ).toEqual([never, idle, busy]);
  });

  it('puts the highest value first for value_desc', () => {
    const small = { id: 1, value: '100.00' };
    const big = { id: 2, value: '2500.00' };

    expect([small, big].sort(compareDeals('value_desc'))).toEqual([big, small]);
  });

  it('follows the saved position, then the id, for manual', () => {
    const first = { id: 9, position: -1024 };
    const tiedLow = { id: 2, position: 0 };
    const tiedHigh = { id: 5, position: 0 };

    expect([tiedHigh, tiedLow, first].sort(compareDeals('manual'))).toEqual([
      first,
      tiedLow,
      tiedHigh,
    ]);
  });

  it('falls back to the recent activity order for an unknown sort', () => {
    const idle = { id: 1, last_activity_at: '2026-09-01T10:00:00.000Z' };
    const busy = { id: 2, last_activity_at: '2026-09-10T10:00:00.000Z' };

    expect([idle, busy].sort(compareDeals('unknown'))).toEqual([busy, idle]);
  });
});

// So as ordens por atividade mudam quando uma mensagem chega; nas outras o
// Kanban nao precisa recarregar com o aviso deal.activity.
describe('sortFollowsActivity', () => {
  it('is true for the activity orders', () => {
    expect(sortFollowsActivity('last_activity_at_desc')).toBe(true);
    expect(sortFollowsActivity('last_activity_at_asc')).toBe(true);
  });

  it('is false for the orders a message does not change', () => {
    [
      'created_at_desc',
      'created_at_asc',
      'value_desc',
      'value_asc',
      'manual',
    ].forEach(sort => expect(sortFollowsActivity(sort)).toBe(false));
  });
});
