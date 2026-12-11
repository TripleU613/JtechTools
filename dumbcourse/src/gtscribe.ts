// ES5-safe gtscribe dictation client for Dumbcourse (Chrome 30 / Firefox 30 /
// Android 4.4+). Uses ScriptProcessorNode + WebSocket so it works on flip
// phones and older WebViews without AudioWorklet.

import { audioContext, microphone, stopStream } from "./compat.ts";

export interface DumbDictation {
  finish(): Promise<string>;
  cancel(): void;
}

function getMicStream(): Promise<MediaStream> {
  return microphone({
    audio: {
      channelCount: 1,
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: true,
    },
  });
}

// Windowed-sinc resampler from the browser's sample rate to 16 kHz signed
// 16-bit PCM (matches gtscribe-server's wire format).
export function makeResampler(
  inputRate: number
): (input: Float32Array) => Int16Array {
  const ratio = inputRate / 16000;
  const cutoff = Math.min(1, 1 / ratio) * 0.94;
  const reach = Math.ceil(8 / cutoff);
  const PHASES = 128;
  const kernels: Float32Array[] = [];
  for (let p = 0; p < PHASES; p++) {
    const kernel = new Float32Array(2 * reach);
    let sum = 0;
    for (let j = 0; j < 2 * reach; j++) {
      const x = p / PHASES - (j - (reach - 1));
      const t = x / reach;
      let w = 0;
      if (Math.abs(t) < 1) {
        const phase = Math.PI * cutoff * x;
        w =
          (Math.abs(phase) < 1e-9 ? 1 : Math.sin(phase) / phase) *
          (0.5 + 0.5 * Math.cos(Math.PI * t));
      }
      kernel[j] = w;
      sum += w;
    }
    for (let j = 0; j < kernel.length; j++) {
      kernel[j] = (kernel[j] || 0) / sum;
    }
    kernels.push(kernel);
  }

  let held = new Float32Array(reach - 1);
  let position = reach - 1;
  return (input: Float32Array): Int16Array => {
    const data = new Float32Array(held.length + input.length);
    data.set(held);
    data.set(input, held.length);
    const out: number[] = [];
    while (Math.floor(position) + reach < data.length) {
      const centre = Math.floor(position);
      const kernel =
        kernels[Math.min(PHASES - 1, Math.round((position - centre) * PHASES))];
      let sum = 0;
      if (kernel) {
        for (let j = 0, k = centre - reach + 1; j < kernel.length; j++, k++) {
          sum += (kernel[j] || 0) * (data[k] || 0);
        }
      }
      out.push(Math.max(-32768, Math.min(32767, Math.round(sum * 32767))));
      position += ratio;
    }
    const keep = Math.max(
      0,
      Math.min(data.length, Math.floor(position) - reach + 1)
    );
    held = data.subarray(keep);
    position -= keep;
    const pcm = new Int16Array(out.length);
    for (let i = 0; i < out.length; i++) pcm[i] = out[i] || 0;
    return pcm;
  };
}

export function startDumbDictation(opts: {
  url: string;
  locale?: string;
  pass?: string;
  clean?: boolean;
  onPartial: (text: string) => void;
  onError: (message: string) => void;
}): Promise<DumbDictation> {
  return getMicStream().then(
    (stream) => {
      const stopTracks = () => stopStream(stream);

      let relayUrl = opts.url;
      if (opts.locale) {
        relayUrl +=
          (relayUrl.indexOf("?") >= 0 ? "&" : "?") +
          "locale=" +
          encodeURIComponent(opts.locale);
      }
      if (opts.pass) {
        relayUrl +=
          (relayUrl.indexOf("?") >= 0 ? "&" : "?") +
          "pass=" +
          encodeURIComponent(opts.pass);
      }
      if (opts.clean) {
        relayUrl += (relayUrl.indexOf("?") >= 0 ? "&" : "?") + "clean=1";
      }

      return new Promise<WebSocket>((resolve, reject) => {
        const ws = new WebSocket(relayUrl);
        ws.binaryType = "arraybuffer";
        ws.onopen = () => resolve(ws);
        ws.onerror = () =>
          reject(new Error("The dictation service could not be reached."));
      }).then(
        (socket) => {
          const ctx = audioContext();
          const source = ctx.createMediaStreamSource(stream);
          const resample = makeResampler(ctx.sampleRate);
          const proc = ctx.createScriptProcessor(4096, 1, 1);

          let capturing = true;
          let settled = false;
          let cancelled = false;
          let resolveDone: (text: string) => void = () => undefined;
          let rejectDone: (err: Error) => void = () => undefined;
          const done = new Promise<string>((resolve, reject) => {
            resolveDone = (t) => {
              if (settled) return;
              settled = true;
              resolve(t);
            };
            rejectDone = (e) => {
              if (settled) return;
              settled = true;
              reject(e);
            };
          });
          done.then(
            () => undefined,
            () => undefined
          );

          const stopCapture = () => {
            if (!capturing) return;
            capturing = false;
            try {
              source.disconnect();
            } catch {
              /* ignore */
            }
            try {
              proc.disconnect();
            } catch {
              /* ignore */
            }
            stopTracks();
            if (ctx.close) {
              try {
                void ctx.close();
              } catch {
                /* ignore */
              }
            }
          };

          socket.onmessage = (event) => {
            let msg: { type?: string; text?: string; message?: string };
            try {
              msg = JSON.parse(String(event.data)) as typeof msg;
            } catch {
              return;
            }
            if (msg.type === "partial" && typeof msg.text === "string") {
              opts.onPartial(msg.text);
            } else if (msg.type === "final") {
              stopCapture();
              resolveDone(typeof msg.text === "string" ? msg.text : "");
            } else if (msg.type === "error") {
              stopCapture();
              const m = msg.message || "Dictation failed.";
              rejectDone(new Error(m));
              opts.onError(m);
            }
          };

          socket.onclose = () => {
            stopCapture();
            if (!settled && !cancelled) {
              const m = "The dictation connection closed.";
              rejectDone(new Error(m));
              opts.onError(m);
            }
          };

          proc.onaudioprocess = (event) => {
            if (!capturing || socket.readyState !== WebSocket.OPEN) return;
            const pcm = resample(event.inputBuffer.getChannelData(0));
            if (pcm.length) socket.send(pcm.buffer);
          };

          source.connect(proc);
          proc.connect(ctx.destination);

          return {
            finish(): Promise<string> {
              stopCapture();
              if (socket.readyState === WebSocket.OPEN) socket.send("finish");
              return done.then(
                (text) => {
                  try {
                    socket.close();
                  } catch {
                    /* ignore */
                  }
                  return text;
                },
                (err) => {
                  try {
                    socket.close();
                  } catch {
                    /* ignore */
                  }
                  throw err;
                }
              );
            },
            cancel(): void {
              cancelled = true;
              stopCapture();
              if (socket.readyState === WebSocket.OPEN) socket.send("cancel");
              try {
                socket.close();
              } catch {
                /* ignore */
              }
            },
          };
        },
        (err) => {
          stopTracks();
          throw err;
        }
      );
    },
    () => {
      throw new Error(
        "The microphone could not be used. Check the browser permission for this site."
      );
    }
  );
}
