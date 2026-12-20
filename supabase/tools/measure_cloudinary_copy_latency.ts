// Operator measurement for the "server-side copy" alternative of
// `submission-image-hygiene`: how long Cloudinary takes to copy an uploaded
// image into a unique, server-owned public_id by upload-from-URL, as
// `submit-content` would do for every image of a submission.
// It prints timings only: never secrets or URLs. Every object it creates is
// tagged and destroyed at the end.
import { cloudinarySignature } from "../functions/_shared/cloudinary.ts";

const CHECK_TAG = "moliseis_copy_latency_check";
const STAGING_TRANSFORMATION = "w_2048,h_2048,c_limit,fl_force_strip,f_webp";
const COPY_TRANSFORMATION = "fl_force_strip,f_webp";
/** `CLOUDINARY_TIMEOUT_MS` of `_shared/cloudinary.ts`. */
const TIMEOUT_MS = 20_000;
/** `MAX_SUBMISSION_ASSETS` of `submit-content`. */
const MAX_SUBMISSION_ASSETS = 5;

type Config = {
  cloudName: string;
  apiKey: string;
  apiSecret: string;
  uploadPreset: string;
};

export function stats(samples: number[]) {
  const sorted = [...samples].sort((a, b) => a - b);
  const at = (q: number) =>
    sorted.length === 0
      ? null
      : sorted[Math.min(sorted.length - 1, Math.ceil(q * sorted.length) - 1)];
  return {
    n: sorted.length,
    min_ms: sorted[0] ?? null,
    p50_ms: at(0.5),
    p95_ms: at(0.95),
    max_ms: sorted.at(-1) ?? null,
  };
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing ${name}`);
  return value;
}

async function signedPost(
  config: Config,
  path: string,
  signable: Record<string, string>,
  file?: Blob | string,
): Promise<{ ms: number; status: number; body: Record<string, unknown> }> {
  const fields = {
    ...signable,
    timestamp: String(Math.floor(Date.now() / 1000)),
  };
  const form = new FormData();
  for (const [key, value] of Object.entries(fields)) form.set(key, value);
  form.set("api_key", config.apiKey);
  form.set("signature", await cloudinarySignature(fields, config.apiSecret));
  if (file !== undefined) form.set("file", file);
  const start = performance.now();
  const response = await fetch(
    `https://api.cloudinary.com/v1_1/${
      encodeURIComponent(config.cloudName)
    }/${path}`,
    { method: "POST", body: form, signal: AbortSignal.timeout(TIMEOUT_MS) },
  );
  let body: Record<string, unknown> = {};
  try {
    body = await response.json();
  } catch {
    // Reported through the status.
  }
  return {
    ms: Math.round(performance.now() - start),
    status: response.status,
    body,
  };
}

/** One staging upload, as an installed app does it with a prepared signature. */
async function stage(
  config: Config,
  bytes: Uint8Array<ArrayBuffer>,
  publicId: string,
): Promise<{ ms: number; url: string; bytes: number }> {
  const result = await signedPost(config, "image/upload", {
    public_id: publicId,
    overwrite: "false",
    tags: CHECK_TAG,
    upload_preset: config.uploadPreset,
    transformation: STAGING_TRANSFORMATION,
  }, new Blob([bytes]));
  if (result.status !== 200 || typeof result.body.secure_url !== "string") {
    throw new Error(`staging upload failed (HTTP ${result.status})`);
  }
  return {
    ms: result.ms,
    url: result.body.secure_url,
    bytes: Number(result.body.bytes ?? 0),
  };
}

/** The candidate server step: copy by URL into a unique public_id. */
async function copy(
  config: Config,
  sourceUrl: string,
  publicId: string,
): Promise<number> {
  const result = await signedPost(config, "image/upload", {
    public_id: publicId,
    overwrite: "false",
    tags: CHECK_TAG,
    transformation: COPY_TRANSFORMATION,
  }, sourceUrl);
  if (result.status !== 200) {
    throw new Error(`copy failed (HTTP ${result.status})`);
  }
  return result.ms;
}

async function destroy(config: Config, publicId: string) {
  return await signedPost(config, "image/destroy", {
    public_id: publicId,
    invalidate: "true",
  });
}

function parseArgs(args: string[]) {
  let image = "";
  let runs = 10;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--image") image = args[++i] ?? "";
    else if (args[i] === "--runs") runs = Number(args[++i]);
    else throw new Error(`Unknown argument ${args[i]}`);
  }
  if (!image) {
    throw new Error("--image <path to a real phone photo> is required");
  }
  if (!Number.isSafeInteger(runs) || runs < 1) {
    throw new Error("--runs must be a positive whole number");
  }
  return { image, runs };
}

if (import.meta.main) {
  const { image, runs } = parseArgs(Deno.args);
  const config: Config = {
    cloudName: requiredEnv("CLOUDINARY_CLOUD_NAME"),
    apiKey: requiredEnv("CLOUDINARY_API_KEY"),
    apiSecret: requiredEnv("CLOUDINARY_API_SECRET"),
    uploadPreset: requiredEnv("CLOUDINARY_CONTENT_UPLOAD_PRESET"),
  };
  const bytes = await Deno.readFile(image);
  const runId = crypto.randomUUID();
  const created = new Set<string>();
  const report: Record<string, unknown> = {
    image_bytes: bytes.length,
    runs,
    batch_size: MAX_SUBMISSION_ASSETS,
  };
  const failures: string[] = [];
  const copyId = () => `moliseis_copy_check/${crypto.randomUUID()}`;
  try {
    // Round trip with no image work: what the network alone costs from here.
    const baseline: number[] = [];
    for (let i = 0; i < 3; i++) {
      baseline.push(
        (await destroy(config, `moliseis_copy_check/${runId}-absent`)).ms,
      );
    }
    report.baseline_round_trip = stats(baseline);

    const staged = [];
    const stagingMs: number[] = [];
    for (let i = 0; i < MAX_SUBMISSION_ASSETS; i++) {
      const publicId = `content_submissions/${runId.replaceAll("-", "")}${i}`;
      created.add(publicId);
      const result = await stage(config, bytes, publicId);
      staged.push(result);
      stagingMs.push(result.ms);
    }
    report.staging_upload = stats(stagingMs);
    report.staged_bytes = staged[0].bytes;

    const single: number[] = [];
    for (let i = 0; i < runs; i++) {
      const publicId = copyId();
      created.add(publicId);
      try {
        single.push(
          await copy(config, staged[i % staged.length].url, publicId),
        );
      } catch (error) {
        failures.push(error instanceof Error ? error.message : "copy failed");
      }
    }
    report.single_copy = stats(single);

    // A full submission: every image copied at once, as submit-content would.
    const parallel: number[] = [];
    const sequential: number[] = [];
    for (let i = 0; i < Math.max(1, Math.floor(runs / 2)); i++) {
      const ids = staged.map(() => copyId());
      ids.forEach((id) => created.add(id));
      let start = performance.now();
      const results = await Promise.allSettled(
        staged.map((item, j) => copy(config, item.url, ids[j])),
      );
      if (results.every((result) => result.status === "fulfilled")) {
        parallel.push(Math.round(performance.now() - start));
      } else failures.push("parallel batch failed");

      const seqIds = staged.map(() => copyId());
      seqIds.forEach((id) => created.add(id));
      start = performance.now();
      try {
        for (const [j, item] of staged.entries()) {
          await copy(config, item.url, seqIds[j]);
        }
        sequential.push(Math.round(performance.now() - start));
      } catch {
        failures.push("sequential batch failed");
      }
    }
    report.batch_parallel = stats(parallel);
    report.batch_sequential = stats(sequential);
  } catch (error) {
    report.error = error instanceof Error ? error.message : "unknown error";
  } finally {
    const cleanup: Record<string, number> = {};
    for (const publicId of created) {
      let result = "request_failed";
      try {
        result = String(
          (await destroy(config, publicId)).body.result ?? "error",
        );
      } catch {
        // Counted below.
      }
      cleanup[result] = (cleanup[result] ?? 0) + 1;
    }
    report.failures = failures;
    report.cleanup = cleanup;
    report.cleanup_hint =
      `Objects carry the tag ${CHECK_TAG} if any must be removed by hand.`;
  }
  console.log(JSON.stringify(report, null, 2));
  if (report.error || failures.length > 0) Deno.exit(1);
}
