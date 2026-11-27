// Audio plumbing for Evolution GO calls. EvoGO's call stream speaks raw PCM:
// 16-bit little-endian, mono, 16 kHz, base64 in JSON frames of 60 ms. The
// browser captures and plays at its own rate (usually 48 kHz), so both
// directions are resampled inside AudioWorklets, off the main thread.

export const STREAM_SAMPLE_RATE = 16000;
// 60 ms at 16 kHz, the frame size EvoGO itself sends.
export const STREAM_FRAME_SAMPLES = 960;
// Audio buffered before playback starts (and again after running dry), so
// network jitter between 60 ms frames does not turn into crackles.
const PLAYBACK_PREBUFFER_SAMPLES = STREAM_FRAME_SAMPLES * 2;
// Ten seconds of 16 kHz audio; past that the oldest unplayed audio is dropped.
const PLAYBACK_BUFFER_SAMPLES = STREAM_SAMPLE_RATE * 10;

export const CAPTURE_PROCESSOR = 'evolution-go-capture';
export const PLAYBACK_PROCESSOR = 'evolution-go-playback';

// Both processors resample by linear interpolation. Capture turns the
// microphone into 16 kHz Int16 frames posted to the main thread; playback
// keeps a ring buffer of 16 kHz samples and reads it at the context's rate.
const WORKLET_SOURCE = `
class CaptureProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.step = sampleRate / ${STREAM_SAMPLE_RATE};
    this.pending = new Float32Array(0);
    this.position = 0;
    this.frame = new Int16Array(${STREAM_FRAME_SAMPLES});
    this.frameLength = 0;
  }

  process(inputs) {
    const channel = inputs[0] && inputs[0][0];
    if (!channel) return true;

    const samples = new Float32Array(this.pending.length + channel.length);
    samples.set(this.pending);
    samples.set(channel, this.pending.length);

    let position = this.position;
    while (position + 1 < samples.length) {
      const index = Math.floor(position);
      const fraction = position - index;
      const value = samples[index] + (samples[index + 1] - samples[index]) * fraction;
      const clamped = Math.max(-1, Math.min(1, value));
      this.frame[this.frameLength] = clamped < 0 ? clamped * 0x8000 : clamped * 0x7fff;
      this.frameLength += 1;
      if (this.frameLength === this.frame.length) {
        this.port.postMessage(this.frame.buffer.slice(0));
        this.frameLength = 0;
      }
      position += this.step;
    }

    const consumed = Math.floor(position);
    this.pending = samples.slice(consumed);
    this.position = position - consumed;
    return true;
  }
}

class PlaybackProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.step = ${STREAM_SAMPLE_RATE} / sampleRate;
    this.ring = new Float32Array(${PLAYBACK_BUFFER_SAMPLES});
    this.written = 0;
    this.read = 0;
    this.playing = false;
    this.port.onmessage = ({ data }) => this.enqueue(new Float32Array(data));
  }

  enqueue(samples) {
    for (let i = 0; i < samples.length; i += 1) {
      this.ring[this.written % this.ring.length] = samples[i];
      this.written += 1;
    }
    if (this.written - this.read > this.ring.length) {
      this.read = this.written - this.ring.length;
    }
  }

  process(_inputs, outputs) {
    const output = outputs[0][0];
    for (let i = 0; i < output.length; i += 1) {
      const available = this.written - this.read;
      if (!this.playing && available >= ${PLAYBACK_PREBUFFER_SAMPLES}) this.playing = true;
      if (this.playing && available < 2) this.playing = false;

      if (this.playing) {
        const index = Math.floor(this.read);
        const fraction = this.read - index;
        const current = this.ring[index % this.ring.length];
        const next = this.ring[(index + 1) % this.ring.length];
        output[i] = current + (next - current) * fraction;
        this.read += this.step;
      } else {
        output[i] = 0;
      }
    }
    return true;
  }
}

registerProcessor('${CAPTURE_PROCESSOR}', CaptureProcessor);
registerProcessor('${PLAYBACK_PROCESSOR}', PlaybackProcessor);
`;

export const loadCallWorklets = async audioContext => {
  const url = URL.createObjectURL(
    new Blob([WORKLET_SOURCE], { type: 'application/javascript' })
  );
  try {
    await audioContext.audioWorklet.addModule(url);
  } finally {
    URL.revokeObjectURL(url);
  }
};

export const encodePcmFrame = buffer => {
  const bytes = new Uint8Array(buffer);
  let binary = '';
  bytes.forEach(byte => {
    binary += String.fromCharCode(byte);
  });
  return btoa(binary);
};

// Little-endian Int16 is what every platform the dashboard runs on uses
// natively, so the bytes map onto an Int16Array as they come.
export const decodePcmFrame = payload => {
  const binary = atob(payload);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  const pcm = new Int16Array(bytes.buffer, 0, Math.floor(bytes.length / 2));
  return Float32Array.from(pcm, sample => sample / 0x8000);
};
