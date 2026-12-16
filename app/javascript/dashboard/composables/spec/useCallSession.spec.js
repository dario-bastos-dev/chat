import { setActivePinia, createPinia } from 'pinia';
import { useAlert } from 'dashboard/composables';
import { markCallDismissed } from 'dashboard/helper/voice';
import { useCallsStore } from 'dashboard/stores/calls';
import { useCallActions } from '../useCallSession';

const { evolutionGoSession } = vi.hoisted(() => ({
  evolutionGoSession: {
    acceptIncomingCall: vi.fn(),
    rejectIncomingCall: vi.fn(),
    endActiveCall: vi.fn(),
  },
}));

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/api/channel/voice/voiceAPIClient', () => ({ default: {} }));
vi.mock('dashboard/api/channel/voice/twilioVoiceClient', () => ({
  default: {
    addEventListener: () => {},
    removeEventListener: () => {},
    endClientCall: () => {},
  },
}));
vi.mock('dashboard/composables/useWhatsappCallSession', () => ({
  useWhatsappCallSession: () => ({}),
  sendWhatsappTerminateBeacon: () => {},
  cleanupWhatsappSession: () => {},
  getDeviseAuthHeaders: () => null,
}));
vi.mock(
  'dashboard/composables/useEvolutionGoCallSession',
  async importOriginal => ({
    ...(await importOriginal()),
    useEvolutionGoCallSession: () => evolutionGoSession,
    cleanupEvolutionGoSession: () => {},
  })
);
vi.mock('dashboard/helper/voice', async importOriginal => ({
  ...(await importOriginal()),
  markCallDismissed: vi.fn(),
}));

const addEvolutionGoCall = callDirection =>
  useCallsStore().addCall({
    callSid: 'CALL1',
    callId: 7,
    conversationId: 12,
    inboxId: 3,
    provider: 'evolution_go',
    callDirection,
  });

describe('useCallActions with Evolution GO calls', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    evolutionGoSession.acceptIncomingCall.mockResolvedValue(true);
    evolutionGoSession.rejectIncomingCall.mockResolvedValue({});
    evolutionGoSession.endActiveCall.mockResolvedValue(undefined);
  });

  describe('joinCall', () => {
    it('answers a received call through the Evolution GO session', async () => {
      addEvolutionGoCall('inbound');

      const result = await useCallActions().joinCall({
        conversationId: 12,
        inboxId: 3,
        callSid: 'CALL1',
      });

      expect(evolutionGoSession.acceptIncomingCall).toHaveBeenCalledWith({
        callId: 7,
        callSid: 'CALL1',
      });
      expect(result).toEqual({ callId: 7 });
    });

    // Its end already took the card away; there is nothing to join or report.
    it('joins nothing when the call ended while it was being answered', async () => {
      addEvolutionGoCall('inbound');
      evolutionGoSession.acceptIncomingCall.mockResolvedValue(false);

      const result = await useCallActions().joinCall({
        conversationId: 12,
        inboxId: 3,
        callSid: 'CALL1',
      });

      expect(result).toBeNull();
      expect(useAlert).not.toHaveBeenCalled();
    });

    // The stream of a dialed call opened with the dial; there is nothing to join.
    it('leaves a dialed call alone', async () => {
      addEvolutionGoCall('outbound');

      const result = await useCallActions().joinCall({ callSid: 'CALL1' });

      expect(result).toBeNull();
      expect(evolutionGoSession.acceptIncomingCall).not.toHaveBeenCalled();
    });

    it('drops the card of a call another agent took or the caller ended', async () => {
      addEvolutionGoCall('inbound');
      evolutionGoSession.acceptIncomingCall.mockRejectedValue({
        response: { status: 409, data: { error: 'Already accepted' } },
      });

      const result = await useCallActions().joinCall({ callSid: 'CALL1' });

      expect(result).toBeNull();
      expect(useAlert).toHaveBeenCalledWith('Already accepted');
      expect(markCallDismissed).toHaveBeenCalledWith('CALL1');
      expect(useCallsStore().calls).toEqual([]);
    });

    // A refused microphone is the agent's to fix, so the call keeps ringing for a retry.
    it('keeps the card when the microphone is refused', async () => {
      addEvolutionGoCall('inbound');
      evolutionGoSession.acceptIncomingCall.mockRejectedValue(
        Object.assign(new Error('denied'), { name: 'NotAllowedError' })
      );

      await useCallActions().joinCall({ callSid: 'CALL1' });

      expect(useAlert).toHaveBeenCalledWith(
        'CONVERSATION.HEADER.EVOLUTION_GO_CALL_MIC_DENIED'
      );
      expect(useCallsStore().calls).toHaveLength(1);
    });
  });

  describe('rejectIncomingCall', () => {
    it('declines a received call', async () => {
      addEvolutionGoCall('inbound');

      await useCallActions().rejectIncomingCall('CALL1');

      expect(evolutionGoSession.rejectIncomingCall).toHaveBeenCalledWith(7);
      expect(evolutionGoSession.endActiveCall).not.toHaveBeenCalled();
      expect(useCallsStore().calls).toEqual([]);
    });

    it('hangs up a dialed call that still rings', async () => {
      addEvolutionGoCall('outbound');

      await useCallActions().rejectIncomingCall('CALL1');

      expect(evolutionGoSession.endActiveCall).toHaveBeenCalledWith(7);
      expect(evolutionGoSession.rejectIncomingCall).not.toHaveBeenCalled();
    });
  });

  describe('endCall', () => {
    it('hangs up through the Evolution GO session and clears the call', async () => {
      addEvolutionGoCall('inbound');
      useCallsStore().setCallActive('CALL1');

      await useCallActions().endCall({
        conversationId: 12,
        inboxId: 3,
        callSid: 'CALL1',
      });

      expect(evolutionGoSession.endActiveCall).toHaveBeenCalledWith(7);
      expect(useCallsStore().calls).toEqual([]);
    });
  });
});
