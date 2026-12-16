import { setActivePinia, createPinia } from 'pinia';
import { cleanupEvolutionGoSession } from 'dashboard/composables/useEvolutionGoCallSession';
import { useCallsStore } from '../calls';

vi.mock('dashboard/composables/useEvolutionGoCallSession', () => ({
  cleanupEvolutionGoSession: vi.fn(),
}));

describe('calls store', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
  });

  it('applies a status that arrived before the call was added', () => {
    const store = useCallsStore();

    store.handleCallStatusChanged({ callSid: 'CA1', status: 'in-progress' });
    store.addCall({ callSid: 'CA1', conversationId: 12 });

    expect(store.calls[0].status).toBe('in-progress');
    expect(store.pendingStatuses).toEqual({});
  });

  it('forgets an early status once the call ends', () => {
    const store = useCallsStore();

    store.handleCallStatusChanged({ callSid: 'CA1', status: 'in-progress' });
    store.handleCallStatusChanged({ callSid: 'CA1', status: 'completed' });
    store.addCall({ callSid: 'CA1', conversationId: 12 });

    expect(store.calls[0].status).toBeUndefined();
  });

  // The session still has the recording to upload when the ended status lands.
  it('drops an ended Evolution GO call without tearing its session down', () => {
    const store = useCallsStore();
    store.addCall({ callSid: 'CALL1', provider: 'evolution_go' });
    store.setCallActive('CALL1');

    store.handleCallStatusChanged({ callSid: 'CALL1', status: 'completed' });

    expect(store.calls).toEqual([]);
    expect(cleanupEvolutionGoSession).not.toHaveBeenCalled();
  });

  it('tears an active Evolution GO call down through its own session', () => {
    const store = useCallsStore();
    store.addCall({ callSid: 'CALL1', provider: 'evolution_go' });
    store.setCallActive('CALL1');

    store.clearActiveCall();

    expect(cleanupEvolutionGoSession).toHaveBeenCalled();
  });

  it('ignores a late ringing update on a connected call', () => {
    const store = useCallsStore();
    store.addCall({ callSid: 'CA1', conversationId: 12 });

    store.handleCallStatusChanged({ callSid: 'CA1', status: 'in-progress' });
    store.handleCallStatusChanged({ callSid: 'CA1', status: 'ringing' });

    expect(store.calls[0].status).toBe('in-progress');
  });
});
