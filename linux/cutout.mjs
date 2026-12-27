// Background removal: runs IS-Net or BiRefNet on raw frames.
//   node cutout.mjs MODEL IN OUT COUNT
// IN:  COUNT × 3×1024×1024 bytes (planar RGB).  OUT: COUNT × 1024×1024 bytes (mask).
import { createRequire } from "node:module";
import { openSync, readSync, writeSync, closeSync } from "node:fs";

const home = process.env.CLAPCAT_HOME;
const ort = createRequire(home + "/")("onnxruntime-node");
const [model, inPath, outPath, countArg] = process.argv.slice(2);
const N = 1024, count = Number(countArg);
const biref = model.includes("birefnet");
const MEAN = biref ? [0.485, 0.456, 0.406] : [0.5, 0.5, 0.5];
const STD = biref ? [0.229, 0.224, 0.225] : [1, 1, 1];

const session = await ort.InferenceSession.create(model, {
  logSeverityLevel: 3,
  // Slower, but keeps BiRefNet from holding on to 10 GB of memory.
  enableCpuMemArena: false, enableMemPattern: false, intraOpNumThreads: 6,
});
const src = openSync(inPath, "r"), dst = openSync(outPath, "w");
const bytes = Buffer.alloc(3 * N * N);
const input = new Float32Array(3 * N * N);
const mask = Buffer.alloc(N * N);

for (let i = 0; i < count; i++) {
  if (readSync(src, bytes, 0, bytes.length, i * bytes.length) !== bytes.length) throw new Error("short input");
  let max = 1;
  for (const b of bytes) if (b > max) max = b;
  for (let k = 0; k < bytes.length; k++) {
    const c = Math.floor(k / (N * N));
    input[k] = (bytes[k] / max - MEAN[c]) / STD[c];
  }
  const res = await session.run({ [session.inputNames[0]]: new ort.Tensor("float32", input, [1, 3, N, N]) });
  let out = res[session.outputNames[0]].data;
  if (biref) out = out.map((v) => 1 / (1 + Math.exp(-v)));
  let lo = Infinity, hi = -Infinity;
  for (let k = 0; k < N * N; k++) { if (out[k] < lo) lo = out[k]; if (out[k] > hi) hi = out[k]; }
  for (let k = 0; k < N * N; k++) mask[k] = Math.round(((out[k] - lo) / (hi - lo || 1)) * 255);
  writeSync(dst, mask);
  if (i % 10 === 9) console.log(`  cut out ${i + 1}/${count}`);
}
closeSync(src);
closeSync(dst);
