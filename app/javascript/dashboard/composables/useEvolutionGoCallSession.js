import { readonly, ref } from 'vue';
import EvolutionGoCallsAPI from 'dashboard/api/channel/whatsapp/evolutionGoCallsAPI';
import { remuxWebmToOgg } from 'dashboard/components/widgets/WootWriter/utils/webmOpusToOgg';
import { getDeviseAuthHeaders } from 'dashboard/composables/useWhatsappCallSession';
import { useCallsStore } from 'dashboard/stores/calls';
import { VOICE_CALL_PROVIDERS } from 'dashboard/helper/inbox';
import {
  VOICE_CALL_DIRECTION,
  VOICE_CALL_OUTBOUND_INIT_STATUS,
} from 'dashboard/components-next/message/constants';
import {
  CAPTURE_PROCESSOR,
  PLAYBACK_PROCESSOR,
  decodePcmFrame,
  encodePcmFrame,
  loadCallWorklets,
} from 'dashboard/helper/evolutionGoCallAudio';

// An Evolution GO call's audio runs between this tab and EvoGO over one
// WebSocket, opened right after the dial, or right after the agent takes a
// received call and before EvoGO answers it. EvoGO hangs the call up when that
// socket closes, so the call lives exactly as long as this session: the session
// reports the pickup and the end to the backend, which keeps the Call record.

export const END_REASONS = {
  AGENT_HANGUP: 'agent_hangup',
  REMOTE_END: 'remote_end',
  STREAM_CLOSED: 'stream_closed',
};

// stop reasons EvoGO sends when the call itself ended on the WhatsApp side.
const REMOTE_STOP_REASON = 'call_ended';

const RECORDER_MIME_CANDIDATES = [
  'audio/webm;codecs=opus',
  'audio/webm',
  'audio/ogg;codecs=opus',
];
const RECORDING_TIMESLICE_MS = 1000;
// The backend closes a call this tab stops reporting for 3 minutes
// (Voice::EvolutionGoCallWatchdogJob).
const HEARTBEAT_INTERVAL_MS = 30 * 1000;
// The OGG remux is an in-memory pass on the main thread; past this, upload WebM.
const MAX_REMUX_BYTES = 64 * 1024 * 1024;

// Module-level state: the widget, the cable handlers and the page-close
// listener all reach the one live call without passing refs around.
let audioContext = null;
let micStream = null;
let captureNode = null;
let playbackNode = null;
let socket = null;
let mediaRecorder = null;
let recorderChunks = [];
let recordingEnabled = true;
let activeCallId = null;
let activeCallSid = null;
let isOutbound = false;
let answered = false;
let muted = false;
let endingPromise = null;
let heartbeatTimer = null;
// Ends the wait for a stream still connecting, so a call ended meanwhile does
// not leave the dial or the answer waiting on a socket nobody listens to.
let stopWaitingForStream = null;
// A received call being answered: holds the session like a dial does, without
// showing on the call button as one.
let isAnswering = false;

const isDialing = ref(false);
const isDialingReadonly = readonly(isDialing);

const stopRecorder = () => {
  if (mediaRecorder && mediaRecorder.state !== 'inactive') {
    try {
      mediaRecorder.stop();
    } catch (_) {
      /* noop */
    }
  }
};

const cleanup = () => {
  clearInterval(heartbeatTimer);
  if (socket) {
    // Detached first so closing it here is not mistaken for the stream dropping.
    socket.onmessage = null;
    socket.onclose = null;
    if (socket.readyState <= WebSocket.OPEN) socket.close();
  }
  stopRecorder();
  if (micStream) micStream.getTracks().forEach(track => track.stop());
  if (audioContext && audioContext.state !== 'closed') {
    audioContext.close().catch(() => {});
  }

  audioContext = null;
  micStream = null;
  captureNode = null;
  playbackNode = null;
  socket = null;
  mediaRecorder = null;
  recorderChunks = [];
  recordingEnabled = true;
  activeCallId = null;
  activeCallSid = null;
  isOutbound = false;
  answered = false;
  muted = false;
  endingPromise = null;
  heartbeatTimer = null;

  if (stopWaitingForStream) stopWaitingForStream();
  stopWaitingForStream = null;
};

const startRecorder = () => {
  if (!recordingEnabled || mediaRecorder) return;
  const mimeType = RECORDER_MIME_CANDIDATES.find(type =>
    MediaRecorder.isTypeSupported(type)
  );
  if (!mimeType) return;

  // Both voices: the agent's microphone and what the contact says.
  const destination = audioContext.createMediaStreamDestination();
  audioContext.createMediaStreamSource(micStream).connect(destination);
  playbackNode.connect(destination);

  recorderChunks = [];
  mediaRecorder = new MediaRecorder(destination.stream, {
    mimeType,
    audioBitsPerSecond: 48000,
  });
  mediaRecorder.ondataavailable = event => {
    if (event.data && event.data.size > 0) recorderChunks.push(event.data);
  };
  mediaRecorder.start(RECORDING_TIMESLICE_MS);
};

const uploadRecording = async callId => {
  if (mediaRecorder && mediaRecorder.state !== 'inactive') {
    await new Promise(resolve => {
      mediaRecorder.addEventListener('stop', resolve, { once: true });
      stopRecorder();
    });
  }
  if (!recorderChunks.length) return;

  let blob = new Blob(recorderChunks, { type: recorderChunks[0].type });
  let filename = blob.type.startsWith('audio/webm')
    ? 'call-recording.webm'
    : 'call-recording.ogg';
  // MediaRecorder never writes the WebM duration, which mobile players need.
  if (filename.endsWith('.webm') && blob.size <= MAX_REMUX_BYTES) {
    try {
      blob = await remuxWebmToOgg(blob);
      filename = 'call-recording.ogg';
    } catch (_) {
      /* noop: upload the WebM as it is */
    }
  }
  try {
    await EvolutionGoCallsAPI.uploadRecording(callId, blob, filename);
  } catch (_) {
    /* noop: the server refuses a second upload, so this is best effort */
  }
};

// Idempotent: the stream's stop, the socket closing, the agent's hangup and the
// backend's voice_call.ended broadcast can all arrive for the same end.
const finishCall = endReason => {
  if (endingPromise) return endingPromise;
  if (!activeCallId) return Promise.resolve();

  const callId = activeCallId;
  const callSid = activeCallSid;
  // Only an answered call is hung up here as well. One that still rings is left
  // to the backend: EvoGO forgets a call its stream hangs up, and could then no
  // longer be asked to stop the contact's phone.
  if (
    answered &&
    endReason === END_REASONS.AGENT_HANGUP &&
    socket?.readyState === WebSocket.OPEN
  ) {
    socket.send(JSON.stringify({ event: 'hangup' }));
  }

  endingPromise = (async () => {
    try {
      // The backend is told first so the contact is released before a long upload.
      await EvolutionGoCallsAPI.terminate(callId, endReason).catch(() => {});
      await uploadRecording(callId);
    } finally {
      cleanup();
      useCallsStore().removeCall(callSid);
    }
  })();
  return endingPromise;
};

const markAnswered = () => {
  answered = true;
  useCallsStore().setCallActive(activeCallSid);
  startRecorder();
};

const handleStreamMessage = event => {
  const message = JSON.parse(event.data);
  if (message.event === 'media') {
    // On a dialed call EvoGO only sends audio once the contact picks up; a
    // received call is marked answered by acceptIncomingCall instead.
    if (!answered && isOutbound && !endingPromise) {
      markAnswered();
      EvolutionGoCallsAPI.answered(activeCallId).catch(() => {});
    }
    const samples = decodePcmFrame(message.payload);
    playbackNode?.port.postMessage(samples.buffer, [samples.buffer]);
  } else if (message.event === 'stop' && message.reason !== 'hangup') {
    finishCall(
      message.reason === REMOTE_STOP_REASON
        ? END_REASONS.REMOTE_END
        : END_REASONS.STREAM_CLOSED
    );
  }
};

// Audio reaches EvoGO only after the pickup: anything sent while it rings would
// queue there and play to the contact once they answer.
const sendCapturedFrame = ({ data }) => {
  if (!answered || muted || socket?.readyState !== WebSocket.OPEN) return;
  socket.send(
    JSON.stringify({ event: 'media', payload: encodePcmFrame(data) })
  );
};

const startHeartbeat = () => {
  heartbeatTimer = setInterval(() => {
    EvolutionGoCallsAPI.heartbeat(activeCallId).catch(() => {});
  }, HEARTBEAT_INTERVAL_MS);
};

const prepareAudio = async () => {
  micStream = await navigator.mediaDevices.getUserMedia({
    audio: {
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: true,
    },
  });
  audioContext = new AudioContext();
  await audioContext.resume();
  await loadCallWorklets(audioContext);

  // No outputs: the capture node only reads the microphone.
  captureNode = new AudioWorkletNode(audioContext, CAPTURE_PROCESSOR, {
    numberOfOutputs: 0,
  });
  captureNode.port.onmessage = sendCapturedFrame;
  audioContext.createMediaStreamSource(micStream).connect(captureNode);

  playbackNode = new AudioWorkletNode(audioContext, PLAYBACK_PROCESSOR, {
    numberOfInputs: 0,
    outputChannelCount: [1],
  });
  playbackNode.connect(audioContext.destination);
};

// Settles once the stream opens, or once the session ends while it connects;
// callers check isSessionOver after it.
const openStream = streamUrl =>
  new Promise((resolve, reject) => {
    stopWaitingForStream = resolve;
    socket = new WebSocket(streamUrl);
    socket.onmessage = handleStreamMessage;
    socket.onopen = () => {
      stopWaitingForStream = null;
      startHeartbeat();
      resolve();
    };
    socket.onclose = () => {
      stopWaitingForStream = null;
      // Closing before it opened means the browser cannot reach EvoGO's stream.
      reject(new Error('stream_unreachable'));
      finishCall(END_REASONS.STREAM_CLOSED);
    };
  });

// The call ended (or is ending) while the session was still setting it up.
const isSessionOver = callId => !!endingPromise || activeCallId !== callId;

export const isLocalEvolutionGoCall = callId =>
  !!callId && activeCallId != null && callId === activeCallId;

export const cleanupEvolutionGoSession = () => cleanup();

// The backend ended this tab's call (e.g. the agent hung up from another tab).
export const handleEvolutionGoRemoteEnd = () =>
  finishCall(END_REASONS.STREAM_CLOSED);

export const setEvolutionGoCallMuted = value => {
  muted = value;
  // Disabling the track also keeps the muted stretch out of the recording.
  micStream?.getAudioTracks().forEach(track => {
    track.enabled = !value;
  });
  return value;
};

// Closing the page closes the stream, which hangs the call up on EvoGO; this
// tells the backend so the Call record ends too. fetch+keepalive carries the
// auth headers that sendBeacon cannot.
export const sendEvolutionGoTerminateBeacon = () => {
  if (!activeCallId) return;
  const accountId = window.location.pathname.split('/')[3];
  const headers = getDeviseAuthHeaders();
  if (!accountId || !headers) return;

  fetch(
    `/api/v1/accounts/${accountId}/evolution_go_calls/${activeCallId}/terminate`,
    {
      method: 'POST',
      keepalive: true,
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json', ...headers },
      body: JSON.stringify({ end_reason: END_REASONS.AGENT_HANGUP }),
    }
  ).catch(() => {});
};

// What to tell the agent when a dial or an answer fails.
export const evolutionGoCallErrorMessage = (error, t, fallbackMessage) => {
  if (error?.name === 'NotAllowedError') {
    return t('CONVERSATION.HEADER.EVOLUTION_GO_CALL_MIC_DENIED');
  }
  if (error?.message === 'stream_unreachable') {
    return t('CONVERSATION.HEADER.EVOLUTION_GO_CALL_STREAM_FAILED');
  }
  return error?.response?.data?.error || fallbackMessage;
};

export function useEvolutionGoCallSession() {
  // Asks for the microphone before dialing, so a refused permission never
  // leaves the contact's phone ringing with nobody on this side.
  const initiateOutboundCall = async ({ conversationId, inboxId }) => {
    if (isDialing.value || isAnswering || activeCallId) {
      return { status: VOICE_CALL_OUTBOUND_INIT_STATUS.LOCKED };
    }
    isDialing.value = true;
    try {
      await prepareAudio();
      const response = await EvolutionGoCallsAPI.initiate(conversationId);
      activeCallId = response.id;
      activeCallSid = response.call_id;
      isOutbound = true;
      recordingEnabled = response.recording_enabled !== false;
      useCallsStore().addCall({
        callSid: response.call_id,
        callId: response.id,
        conversationId,
        inboxId,
        callDirection: VOICE_CALL_DIRECTION.OUTBOUND,
        provider: VOICE_CALL_PROVIDERS.EVOLUTION_GO,
      });
      await openStream(response.stream_url);
      return response;
    } catch (error) {
      // A dial that went through is ended by the stream's close handler.
      if (!activeCallId) cleanup();
      throw error;
    } finally {
      isDialing.value = false;
    }
  };

  // The agent takes the call first, which stops it ringing for everyone else,
  // then the stream opens, and EvoGO answers last so the caller's first words
  // reach the stream. Resolves false when the call ended before the answer.
  const acceptIncomingCall = async ({ callId, callSid }) => {
    if (isDialing.value || isAnswering || activeCallId) {
      throw new Error('call_in_progress');
    }
    isAnswering = true;
    try {
      await prepareAudio();
      // Set before the claim: its voice_call.accepted broadcast can reach this
      // tab before the response and must find the call is ours.
      activeCallId = callId;
      activeCallSid = callSid;
      const response = await EvolutionGoCallsAPI.accept(callId);
      if (isSessionOver(callId)) return false;

      recordingEnabled = response.recording_enabled !== false;
      await openStream(response.stream_url);
      if (isSessionOver(callId)) return false;

      await EvolutionGoCallsAPI.answered(callId);
      markAnswered();
      return true;
    } catch (error) {
      // Once the stream was tried the call is ours to release; a refused claim
      // leaves it to whoever won it.
      if (socket) {
        await finishCall(END_REASONS.STREAM_CLOSED);
      } else {
        cleanup();
      }
      throw error;
    } finally {
      isAnswering = false;
    }
  };

  const rejectIncomingCall = callId => EvolutionGoCallsAPI.reject(callId);

  // callIdOverride covers a call this tab only shows (dialed from another tab):
  // there is no stream here, so the backend hangs it up.
  const endActiveCall = async (callIdOverride = null) => {
    if (activeCallId) {
      await finishCall(END_REASONS.AGENT_HANGUP);
      return;
    }
    if (callIdOverride) {
      await EvolutionGoCallsAPI.terminate(
        callIdOverride,
        END_REASONS.AGENT_HANGUP
      ).catch(() => {});
    }
  };

  return {
    // Only a dial: the call button shows it as loading.
    isInitiating: isDialingReadonly,
    initiateOutboundCall,
    acceptIncomingCall,
    rejectIncomingCall,
    endActiveCall,
  };
}
