import { setActivePinia, createPinia } from 'pinia';
import EvolutionGoCallsAPI from 'dashboard/api/channel/whatsapp/evolutionGoCallsAPI';
import { useCallsStore } from 'dashboard/stores/calls';
import {
  CAPTURE_PROCESSOR,
  PLAYBACK_PROCESSOR,
  encodePcmFrame,
} from 'dashboard/helper/evolutionGoCallAudio';
import {
  cleanupEvolutionGoSession,
  handleEvolutionGoRemoteEnd,
  isLocalEvolutionGoCall,
  setEvolutionGoCallMuted,
  useEvolutionGoCallSession,
} from '../useEvolutionGoCallSession';

vi.mock('dashboard/api/channel/whatsapp/evolutionGoCallsAPI', () => ({
  default: {
    initiate: vi.fn(),
    accept: vi.fn(),
    reject: vi.fn(),
    answered: vi.fn(),
    heartbeat: vi.fn(),
    terminate: vi.fn(),
    uploadRecording: vi.fn(),
  },
}));

vi.mock('dashboard/helper/evolutionGoCallAudio', async importOriginal => ({
  ...(await importOriginal()),
  loadCallWorklets: vi.fn(),
}));

const INITIATE_RESPONSE = {
  id: 7,
  call_id: 'CALL1',
  recording_enabled: false,
  stream_url: 'wss://evogo.test/call/stream/CALL1?streamToken=t',
};

let socket;
let micTrack;
let workletNodes;

const SOCKET_STATES = { CONNECTING: 0, OPEN: 1, CLOSED: 3 };

// Constructor stubs return plain objects: `new` hands back what they return.
const createSocket = url => {
  socket = {
    url,
    readyState: SOCKET_STATES.CONNECTING,
    sent: [],
    send(data) {
      this.sent.push(JSON.parse(data));
    },
    close() {
      this.readyState = SOCKET_STATES.CLOSED;
    },
  };
  return socket;
};

const openSocket = () => {
  socket.readyState = SOCKET_STATES.OPEN;
  socket.onopen();
};

const receive = message => socket.onmessage({ data: JSON.stringify(message) });

const createWorkletNode = (_context, processor) => {
  const node = {
    processor,
    port: { postMessage: vi.fn(), onmessage: null },
    connect: vi.fn(),
  };
  workletNodes.push(node);
  return node;
};

const createAudioContext = () => ({
  state: 'running',
  destination: {},
  resume: () => Promise.resolve(),
  close() {
    this.state = 'closed';
    return Promise.resolve();
  },
  createMediaStreamSource: () => ({ connect: vi.fn() }),
});

const workletNode = processor =>
  workletNodes.find(node => node.processor === processor);

// A 60 ms frame of microphone audio, as the capture worklet posts it.
const captureFrame = () =>
  workletNode(CAPTURE_PROCESSOR).port.onmessage({
    data: new Int16Array(960).buffer,
  });

const mediaFrame = () => ({
  event: 'media',
  payload: encodePcmFrame(new Int16Array([1000, -1000]).buffer),
});

const startCall = async () => {
  const promise = useEvolutionGoCallSession().initiateOutboundCall({
    conversationId: 12,
    inboxId: 3,
  });
  await vi.waitFor(() => expect(socket).toBeDefined());
  openSocket();
  return promise;
};

describe('useEvolutionGoCallSession', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    socket = undefined;
    workletNodes = [];
    micTrack = { stop: vi.fn(), enabled: true };
    vi.stubGlobal(
      'WebSocket',
      Object.assign(vi.fn(createSocket), SOCKET_STATES)
    );
    vi.stubGlobal('AudioContext', vi.fn(createAudioContext));
    vi.stubGlobal('AudioWorkletNode', vi.fn(createWorkletNode));
    vi.stubGlobal('navigator', {
      mediaDevices: {
        getUserMedia: vi.fn().mockResolvedValue({
          getTracks: () => [micTrack],
          getAudioTracks: () => [micTrack],
        }),
      },
    });
    EvolutionGoCallsAPI.initiate.mockResolvedValue(INITIATE_RESPONSE);
    EvolutionGoCallsAPI.answered.mockResolvedValue({});
    EvolutionGoCallsAPI.heartbeat.mockResolvedValue({});
    EvolutionGoCallsAPI.terminate.mockResolvedValue({});
  });

  afterEach(() => {
    cleanupEvolutionGoSession();
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it('opens the stream and shows the call as ringing until the contact answers', async () => {
    await startCall();

    expect(EvolutionGoCallsAPI.initiate).toHaveBeenCalledWith(12);
    expect(socket.url).toBe(INITIATE_RESPONSE.stream_url);
    expect(isLocalEvolutionGoCall(7)).toBe(true);
    expect(useCallsStore().calls).toEqual([
      expect.objectContaining({
        callSid: 'CALL1',
        callId: 7,
        conversationId: 12,
        provider: 'evolution_go',
        isActive: false,
      }),
    ]);
  });

  it('asks for the microphone before dialing, and does not dial without it', async () => {
    navigator.mediaDevices.getUserMedia.mockRejectedValue(
      Object.assign(new Error('denied'), { name: 'NotAllowedError' })
    );

    await expect(
      useEvolutionGoCallSession().initiateOutboundCall({ conversationId: 12 })
    ).rejects.toThrow('denied');
    expect(EvolutionGoCallsAPI.initiate).not.toHaveBeenCalled();
  });

  it('turns the call active and reports the pickup on the first audio from the contact', async () => {
    await startCall();

    receive(mediaFrame());

    expect(useCallsStore().activeCall?.callSid).toBe('CALL1');
    expect(EvolutionGoCallsAPI.answered).toHaveBeenCalledWith(7);
    receive(mediaFrame());
    expect(EvolutionGoCallsAPI.answered).toHaveBeenCalledTimes(1);
  });

  it("plays the contact's audio", async () => {
    await startCall();

    receive(mediaFrame());

    const [samples] =
      workletNode(PLAYBACK_PROCESSOR).port.postMessage.mock.calls[0];
    expect(Array.from(new Float32Array(samples))).toEqual([
      1000 / 0x8000,
      -1000 / 0x8000,
    ]);
  });

  // Audio sent while it rings would queue on EvoGO and reach the contact on pickup.
  it('sends the microphone to EvoGO only after the pickup and while unmuted', async () => {
    await startCall();

    captureFrame();
    expect(socket.sent).toEqual([]);

    receive(mediaFrame());
    captureFrame();
    expect(socket.sent).toEqual([
      { event: 'media', payload: expect.any(String) },
    ]);

    setEvolutionGoCallMuted(true);
    captureFrame();
    expect(socket.sent).toHaveLength(1);
  });

  it('records a call ended on the WhatsApp side and removes it from the widget', async () => {
    await startCall();
    receive(mediaFrame());

    receive({ event: 'stop', reason: 'call_ended' });
    await vi.waitFor(() => expect(useCallsStore().calls).toEqual([]));

    expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(7, 'remote_end');
    expect(isLocalEvolutionGoCall(7)).toBe(false);
    expect(micTrack.stop).toHaveBeenCalled();
  });

  // The backend closes a call nobody reports, so a live one has to keep reporting.
  it('keeps reporting the call to the backend until it ends', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await startCall();
    receive(mediaFrame());

    vi.advanceTimersByTime(90 * 1000);
    expect(EvolutionGoCallsAPI.heartbeat.mock.calls).toEqual([[7], [7], [7]]);

    await useEvolutionGoCallSession().endActiveCall(7);
    vi.advanceTimersByTime(90 * 1000);
    expect(EvolutionGoCallsAPI.heartbeat).toHaveBeenCalledTimes(3);
  });

  // EvoGO forgets a call as soon as its stream hangs up, and the backend could
  // then no longer ask it to stop the contact's phone.
  it('hangs up a call that still rings through the backend before touching the stream', async () => {
    let streamDuringTerminate;
    EvolutionGoCallsAPI.terminate.mockImplementation(async () => {
      streamDuringTerminate = {
        sent: [...socket.sent],
        readyState: socket.readyState,
      };
      return {};
    });
    await startCall();

    await useEvolutionGoCallSession().endActiveCall(7);

    expect(streamDuringTerminate).toEqual({
      sent: [],
      readyState: SOCKET_STATES.OPEN,
    });
    expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(
      7,
      'agent_hangup'
    );
    expect(socket.readyState).toBe(SOCKET_STATES.CLOSED);
  });

  it('does not report a pickup that arrives while the agent is hanging up', async () => {
    EvolutionGoCallsAPI.terminate.mockImplementation(async () => {
      await Promise.resolve();
      receive(mediaFrame());
      return {};
    });
    await startCall();

    await useEvolutionGoCallSession().endActiveCall(7);

    expect(EvolutionGoCallsAPI.answered).not.toHaveBeenCalled();
  });

  it('hangs up through the stream and the backend when the agent ends an answered call', async () => {
    await startCall();
    receive(mediaFrame());

    await useEvolutionGoCallSession().endActiveCall(7);

    expect(socket.sent).toContainEqual({ event: 'hangup' });
    expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(
      7,
      'agent_hangup'
    );
    expect(useCallsStore().calls).toEqual([]);
  });

  it('ends the call once when the stream stop and the backend broadcast both arrive', async () => {
    await startCall();

    receive({ event: 'stop', reason: 'call_ended' });
    await handleEvolutionGoRemoteEnd();

    expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledTimes(1);
  });

  it('hangs up a call shown here but dialed from another tab through the backend', async () => {
    await useEvolutionGoCallSession().endActiveCall(9);

    expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(
      9,
      'agent_hangup'
    );
  });

  it('reports an unreachable stream and ends the dialed call', async () => {
    const promise = useEvolutionGoCallSession().initiateOutboundCall({
      conversationId: 12,
    });
    await vi.waitFor(() => expect(socket).toBeDefined());

    socket.onclose();

    await expect(promise).rejects.toThrow('stream_unreachable');
    await vi.waitFor(() =>
      expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(
        7,
        'stream_closed'
      )
    );
  });

  it('stops waiting for the stream when the agent hangs up while it connects', async () => {
    const session = useEvolutionGoCallSession();
    const promise = session.initiateOutboundCall({ conversationId: 12 });
    await vi.waitFor(() => expect(socket).toBeDefined());

    await session.endActiveCall(7);

    await expect(promise).resolves.toEqual(INITIATE_RESPONSE);
    expect(session.isInitiating.value).toBe(false);
    expect(socket.readyState).toBe(SOCKET_STATES.CLOSED);
  });

  it('mutes by disabling the microphone track', async () => {
    await startCall();

    setEvolutionGoCallMuted(true);
    expect(micTrack.enabled).toBe(false);

    setEvolutionGoCallMuted(false);
    expect(micTrack.enabled).toBe(true);
  });

  describe('a received call', () => {
    const ACCEPT_RESPONSE = {
      id: 7,
      call_id: 'CALL1',
      recording_enabled: false,
      stream_url: 'wss://evogo.test/call/stream/CALL1?streamToken=t',
    };

    const ringIncomingCall = () =>
      useCallsStore().addCall({
        callSid: 'CALL1',
        callId: 7,
        conversationId: 12,
        provider: 'evolution_go',
        callDirection: 'inbound',
      });

    const acceptCall = async () => {
      const promise = useEvolutionGoCallSession().acceptIncomingCall({
        callId: 7,
        callSid: 'CALL1',
      });
      await vi.waitFor(() => expect(socket).toBeDefined());
      openSocket();
      return promise;
    };

    beforeEach(() => {
      EvolutionGoCallsAPI.accept.mockResolvedValue(ACCEPT_RESPONSE);
      ringIncomingCall();
    });

    // EvoGO starts the media on answer, so the stream has to be open by then.
    it('takes the call, opens the stream and only then answers it', async () => {
      const order = [];
      EvolutionGoCallsAPI.accept.mockImplementation(async () => {
        order.push('accept');
        return ACCEPT_RESPONSE;
      });
      EvolutionGoCallsAPI.answered.mockImplementation(async () => {
        order.push(`answered with socket ${socket.readyState}`);
        return {};
      });

      await expect(acceptCall()).resolves.toBe(true);

      expect(order).toEqual(['accept', 'answered with socket 1']);
      expect(socket.url).toBe(ACCEPT_RESPONSE.stream_url);
      expect(useCallsStore().activeCall?.callSid).toBe('CALL1');
    });

    it('marks the call as this tab’s before the claim returns', async () => {
      let localDuringClaim;
      EvolutionGoCallsAPI.accept.mockImplementation(async () => {
        localDuringClaim = isLocalEvolutionGoCall(7);
        return ACCEPT_RESPONSE;
      });

      await acceptCall();

      expect(localDuringClaim).toBe(true);
    });

    it('does not report the caller’s first audio as an outbound pickup', async () => {
      await acceptCall();

      receive(mediaFrame());

      expect(EvolutionGoCallsAPI.answered).toHaveBeenCalledTimes(1);
    });

    it('leaves a call another agent took without ending it', async () => {
      EvolutionGoCallsAPI.accept.mockRejectedValue({
        response: { status: 409 },
      });

      await expect(
        useEvolutionGoCallSession().acceptIncomingCall({
          callId: 7,
          callSid: 'CALL1',
        })
      ).rejects.toEqual({ response: { status: 409 } });

      expect(EvolutionGoCallsAPI.terminate).not.toHaveBeenCalled();
      expect(isLocalEvolutionGoCall(7)).toBe(false);
      expect(micTrack.stop).toHaveBeenCalled();
    });

    it('releases the call when EvoGO could not answer it', async () => {
      EvolutionGoCallsAPI.answered.mockRejectedValue(new Error('failed'));

      await expect(acceptCall()).rejects.toThrow('failed');

      expect(EvolutionGoCallsAPI.terminate).toHaveBeenCalledWith(
        7,
        'stream_closed'
      );
      expect(useCallsStore().calls).toEqual([]);
    });

    // The call button reads isInitiating as "dialing".
    it('does not show a dial in progress while it answers', async () => {
      let initiatingDuringClaim;
      EvolutionGoCallsAPI.accept.mockImplementation(async () => {
        initiatingDuringClaim = useEvolutionGoCallSession().isInitiating.value;
        return ACCEPT_RESPONSE;
      });

      await acceptCall();

      expect(initiatingDuringClaim).toBe(false);
    });

    it('keeps a dial out while it answers', async () => {
      const accepting = acceptCall();

      await expect(
        useEvolutionGoCallSession().initiateOutboundCall({ conversationId: 13 })
      ).resolves.toEqual({ status: 'locked' });
      await accepting;
      expect(EvolutionGoCallsAPI.initiate).not.toHaveBeenCalled();
    });

    // The caller gave up, or the call was answered on the phone, while it was being taken.
    it('opens no stream for a call that ended while it was being taken', async () => {
      EvolutionGoCallsAPI.accept.mockImplementation(async () => {
        handleEvolutionGoRemoteEnd();
        return ACCEPT_RESPONSE;
      });

      await expect(
        useEvolutionGoCallSession().acceptIncomingCall({
          callId: 7,
          callSid: 'CALL1',
        })
      ).resolves.toBe(false);

      expect(WebSocket).not.toHaveBeenCalled();
      expect(EvolutionGoCallsAPI.answered).not.toHaveBeenCalled();
      await vi.waitFor(() => expect(isLocalEvolutionGoCall(7)).toBe(false));
      expect(micTrack.stop).toHaveBeenCalled();
    });

    it('does not answer a call that ended while its stream connected', async () => {
      const promise = useEvolutionGoCallSession().acceptIncomingCall({
        callId: 7,
        callSid: 'CALL1',
      });
      await vi.waitFor(() => expect(socket).toBeDefined());

      await handleEvolutionGoRemoteEnd();

      await expect(promise).resolves.toBe(false);
      expect(EvolutionGoCallsAPI.answered).not.toHaveBeenCalled();
      expect(socket.readyState).toBe(SOCKET_STATES.CLOSED);
    });

    it('declines a ringing call through the backend', async () => {
      await useEvolutionGoCallSession().rejectIncomingCall(7);

      expect(EvolutionGoCallsAPI.reject).toHaveBeenCalledWith(7);
    });
  });
});
