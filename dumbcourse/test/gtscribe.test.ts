import assert from "node:assert/strict";
import { test } from "node:test";
import { makeResampler } from "../src/gtscribe.ts";

function tone(rate: number, seconds: number, hz: number): Float32Array {
  const out = new Float32Array(Math.round(rate * seconds));
  for (let i = 0; i < out.length; i++)
    out[i] = 0.5 * Math.sin((2 * Math.PI * hz * i) / rate);
  return out;
}

// Past the first 10 ms, where the tone's abrupt start is a click.
function peak(pcm: Int16Array): number {
  let m = 0;
  for (let i = 160; i < pcm.length; i++) m = Math.max(m, Math.abs(pcm[i] || 0));
  return m;
}

test("the resampler brings a microphone's rate to 16 kHz, chunk by chunk", () => {
  [48000, 44100, 32000, 22050, 16000].forEach((rate) => {
    const resample = makeResampler(rate);
    const input = tone(rate, 1, 440);
    let n = 0;
    for (let i = 0; i < input.length; i += 4096)
      n += resample(input.subarray(i, i + 4096)).length;
    assert.ok(Math.abs(n - 16000) <= 32, `${rate}: ${n}`);
  });
});

test("the resampler keeps speech and drops what 16 kHz can't carry", () => {
  const speech = peak(makeResampler(48000)(tone(48000, 0.2, 440)));
  const hiss = peak(makeResampler(48000)(tone(48000, 0.2, 12000)));
  assert.ok(speech > 0.49 * 32767, `speech ${speech}`);
  assert.ok(hiss < 0.001 * 32767, `hiss ${hiss}`);
});
