import { decodePcmFrame, encodePcmFrame } from '../evolutionGoCallAudio';

describe('Evolution GO call audio frames', () => {
  it('encodes Int16 PCM as base64 of its little-endian bytes', () => {
    const pcm = new Int16Array([1, -1, 256]);

    expect(encodePcmFrame(pcm.buffer)).toBe(
      btoa(String.fromCharCode(1, 0, 255, 255, 0, 1))
    );
  });

  it('decodes a frame into samples between -1 and 1', () => {
    const payload = encodePcmFrame(
      new Int16Array([0, 16384, -32768, 32767]).buffer
    );

    expect(Array.from(decodePcmFrame(payload))).toEqual([
      0,
      0.5,
      -1,
      32767 / 32768,
    ]);
  });
});
