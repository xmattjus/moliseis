// Operator check for tasks 1.1–1.3 of `submission-image-hygiene`.
// It uploads synthetic images to the real Cloudinary account, inspects the
// stored originals with ExifTool, probes destruction by asset_id and CDN
// invalidation, and removes every object it created. It prints results only:
// never secrets, URLs or metadata values. The sentinel check below only
// detects the synthetic fixtures; it is not a general personal-data detector.
import jpeg from "npm:jpeg-js@0.4.4";

import { cloudinarySignature } from "../functions/_shared/cloudinary.ts";

const SENTINEL = "MOLISEIS-SENTINEL";
const SENTINEL_DATE = "1999:12:31 23:59:58";
const CHECK_TAG = "moliseis_hygiene_check";
const FIXTURES = new URL("./fixtures/cloudinary_hygiene/", import.meta.url);

type Config = {
  cloudName: string;
  apiKey: string;
  apiSecret: string;
  uploadPreset: string;
};

type Fixture = {
  file: string;
  /** Visual size the stored image must show (after any EXIF orientation). */
  visual: { width: number; height: number };
};

const FIXTURE_LIST: Fixture[] = [
  { file: "jpeg_small.jpg", visual: { width: 800, height: 600 } },
  { file: "jpeg_large.jpg", visual: { width: 2048, height: 1418 } },
  { file: "jpeg_orientation.jpg", visual: { width: 200, height: 300 } },
  { file: "png_meta.png", visual: { width: 640, height: 480 } },
  { file: "webp_meta.webp", visual: { width: 640, height: 480 } },
  { file: "heic_meta.heic", visual: { width: 640, height: 480 } },
  { file: "gif_meta.gif", visual: { width: 640, height: 480 } },
];

type ExifToolRecord = Record<string, unknown>;

/** Personal metadata ExifTool still reports: sentinel text, GPS or capture time. */
export function personalMetadataTags(record: ExifToolRecord): string[] {
  return Object.entries(record)
    .filter(([key, value]) => {
      if (key === "SourceFile" || key.startsWith("System:")) return false;
      const text = String(value);
      // ExifTool reports a GIF comment under File; only the sentinel counts there.
      if (key.startsWith("File:") || key.startsWith("ExifTool:")) {
        return text.includes(SENTINEL);
      }
      return text.includes(SENTINEL) || text.includes(SENTINEL_DATE) ||
        key.split(":").pop()!.startsWith("GPS");
    })
    .map(([key]) => key)
    .sort();
}

/** Width and height as displayed, from the file itself and any EXIF orientation left. */
export function visualSize(
  record: ExifToolRecord,
): { width: number; height: number } | null {
  const size = String(record["Composite:ImageSize"] ?? "").split(" ")
    .map(Number);
  if (size.length !== 2 || !size.every(Number.isSafeInteger)) return null;
  const [width, height] = size;
  const orientation = Object.entries(record)
    .find(([key]) => key.endsWith(":Orientation"))?.[1];
  // Orientations 5–8 swap the axes when displayed.
  return typeof orientation === "number" && orientation >= 5 &&
      orientation <= 8
    ? { width: height, height: width }
    : { width, height };
}

/**
 * Whether the red block of `jpeg_orientation.jpg` shows at the visual top
 * right, as the original's Orientation 6 intends. Null when not a JPEG.
 */
export function orientationByPixels(
  bytes: Uint8Array,
  record: ExifToolRecord,
): boolean | null {
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) return null;
  const image = jpeg.decode(bytes, { useTArray: true });
  const orientation = Object.entries(record)
    .find(([key]) => key.endsWith(":Orientation"))?.[1] ?? 1;
  if (orientation !== 1 && orientation !== 6) return false;
  const rotated = orientation === 6;
  const visualWidth = rotated ? image.height : image.width;
  const visualHeight = rotated ? image.width : image.height;
  const isRed = (vx: number, vy: number) => {
    // Orientation 6 displays the stored image rotated 90° clockwise.
    const sx = rotated ? vy : vx;
    const sy = rotated ? image.height - 1 - vx : vy;
    const i = (Math.floor(sy) * image.width + Math.floor(sx)) * 4;
    return image.data[i] > 200 && image.data[i + 1] < 80 &&
      image.data[i + 2] < 80;
  };
  return isRed(visualWidth * 0.75, visualHeight * 0.25) &&
    !isRed(visualWidth * 0.25, visualHeight * 0.25) &&
    !isRed(visualWidth * 0.75, visualHeight * 0.75);
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing required environment variable ${name}`);
  return value;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function apiUrl(config: Config, path: string): string {
  return `https://api.cloudinary.com/v1_1/${
    encodeURIComponent(config.cloudName)
  }/${path}`;
}

function basicAuth(config: Config): string {
  return `Basic ${btoa(`${config.apiKey}:${config.apiSecret}`)}`;
}

async function readJson(response: Response): Promise<unknown> {
  try {
    return await response.json();
  } catch {
    return null;
  }
}

/** A short, value-free description of a Cloudinary error body. */
function errorSummary(status: number, body: unknown): string {
  const message = isRecord(body) && isRecord(body.error)
    ? String(body.error.message ?? "")
    : "";
  return `HTTP ${status}${message ? `: ${message.slice(0, 160)}` : ""}`;
}

type Uploaded = {
  publicId: string;
  assetId: string;
  secureUrl: string;
  width: number;
  height: number;
  format: string;
};

/** Signs and sends an upload shaped like the production preparation contract. */
async function upload(
  config: Config,
  file: Fixture,
  publicId: string,
  transformation: string | null,
  { usePreset = true, ageSeconds = 0 } = {},
): Promise<Uploaded> {
  const signable: Record<string, string> = {
    public_id: publicId,
    timestamp: String(Math.floor(Date.now() / 1000) - ageSeconds),
    overwrite: "false",
    tags: CHECK_TAG,
  };
  // External event import uploads without the preset.
  if (usePreset) signable.upload_preset = config.uploadPreset;
  if (transformation) signable.transformation = transformation;
  const form = new FormData();
  for (const [key, value] of Object.entries(signable)) form.set(key, value);
  form.set("api_key", config.apiKey);
  form.set("signature", await cloudinarySignature(signable, config.apiSecret));
  const bytes = await Deno.readFile(new URL(file.file, FIXTURES));
  form.set("file", new Blob([bytes]), file.file);

  const response = await fetch(apiUrl(config, "image/upload"), {
    method: "POST",
    body: form,
  });
  const body = await readJson(response);
  if (
    !response.ok || !isRecord(body) || typeof body.secure_url !== "string" ||
    typeof body.asset_id !== "string" || typeof body.width !== "number" ||
    typeof body.height !== "number"
  ) {
    throw new Error(`upload failed (${errorSummary(response.status, body)})`);
  }
  return {
    publicId,
    assetId: body.asset_id,
    secureUrl: body.secure_url,
    width: body.width,
    height: body.height,
    format: String(body.format ?? ""),
  };
}

export async function exifTool(bytes: Uint8Array): Promise<ExifToolRecord> {
  const path = await Deno.makeTempFile({ prefix: "moliseis-hygiene-" });
  try {
    await Deno.writeFile(path, bytes);
    const output = await new Deno.Command("exiftool", {
      args: ["-j", "-a", "-G1", "-n", path],
      stdout: "piped",
      stderr: "null",
    }).output();
    if (!output.success) throw new Error("exiftool failed");
    const parsed: unknown = JSON.parse(new TextDecoder().decode(output.stdout));
    if (!Array.isArray(parsed) || !isRecord(parsed[0])) {
      throw new Error("exiftool returned an unexpected shape");
    }
    return parsed[0];
  } finally {
    await Deno.remove(path);
  }
}

async function download(url: string): Promise<Uint8Array> {
  const response = await fetch(url, { cache: "no-store" });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error(`download failed (HTTP ${response.status})`);
  }
  return new Uint8Array(await response.arrayBuffer());
}

async function lookup(
  config: Config,
  publicId: string,
  versions = false,
): Promise<Record<string, unknown> | null> {
  const encoded = publicId.split("/").map(encodeURIComponent).join("/");
  const response = await fetch(
    apiUrl(
      config,
      `resources/image/upload/${encoded}${versions ? "?versions=true" : ""}`,
    ),
    { headers: { Authorization: basicAuth(config) } },
  );
  const body = await readJson(response);
  if (response.status === 404) return null;
  if (!response.ok || !isRecord(body)) {
    throw new Error(`lookup failed (${errorSummary(response.status, body)})`);
  }
  return body;
}

/** Preset settings that decide stripping for every signature, old ones included. */
async function presetSettings(
  config: Config,
): Promise<Record<string, unknown>> {
  const response = await fetch(
    apiUrl(config, `upload_presets/${encodeURIComponent(config.uploadPreset)}`),
    { headers: { Authorization: basicAuth(config) } },
  );
  const body = await readJson(response);
  if (!response.ok || !isRecord(body) || !isRecord(body.settings)) {
    return { error: errorSummary(response.status, body) };
  }
  const settings = body.settings;
  return {
    unsigned: body.unsigned ?? null,
    transformation: settings.transformation ?? null,
    allowed_formats: settings.allowed_formats ?? null,
    overwrite: settings.overwrite ?? null,
    folder: settings.folder ?? null,
  };
}

type DestroyAttempt = { method: string; status: number; result: string };

/**
 * Upload API destroy by asset_id with CDN invalidation. The docs give
 * `POST /:destroy` but show `/image/destroy` in the example; both are tried.
 */
async function destroyByAssetIdUploadApi(
  config: Config,
  assetId: string,
  path: "destroy" | "image/destroy",
): Promise<DestroyAttempt> {
  const signable = {
    asset_id: assetId,
    invalidate: "true",
    timestamp: String(Math.floor(Date.now() / 1000)),
  };
  const form = new FormData();
  for (const [key, value] of Object.entries(signable)) form.set(key, value);
  form.set("api_key", config.apiKey);
  form.set("signature", await cloudinarySignature(signable, config.apiSecret));
  const response = await fetch(apiUrl(config, path), {
    method: "POST",
    body: form,
  });
  const body = await readJson(response);
  return {
    method: `upload_api_asset_id:${path}`,
    status: response.status,
    result: isRecord(body) && typeof body.result === "string"
      ? body.result
      : errorSummary(response.status, body),
  };
}

/** Upload API destroy by public_id, with CDN invalidation. */
async function cleanupByPublicId(
  config: Config,
  publicId: string,
): Promise<string> {
  const signable = {
    public_id: publicId,
    invalidate: "true",
    timestamp: String(Math.floor(Date.now() / 1000)),
  };
  const form = new FormData();
  for (const [key, value] of Object.entries(signable)) form.set(key, value);
  form.set("api_key", config.apiKey);
  form.set("signature", await cloudinarySignature(signable, config.apiSecret));
  const response = await fetch(apiUrl(config, "image/destroy"), {
    method: "POST",
    body: form,
  });
  const body = await readJson(response);
  return isRecord(body) && typeof body.result === "string"
    ? body.result
    : errorSummary(response.status, body);
}

/**
 * Seconds until the delivery URL answers 404, or null within the limit. Other
 * failures are transient provider errors, not proof of invalidation.
 */
export function secondsUntilCdnStops(
  url: string,
  limitSeconds: number,
  fetchImpl: typeof fetch = fetch,
  intervalMs = 15_000,
): Promise<{ seconds: number | null; transientErrors: number }> {
  return pollUntil(
    url,
    limitSeconds,
    async (response) => {
      await response.body?.cancel();
      if (response.status === 404) return "done";
      return response.ok ? "wait" : "transient";
    },
    fetchImpl,
    intervalMs,
  );
}

type PollOutcome = "done" | "wait" | "transient";

/** Polls a delivery URL until `check` says done, counting transient failures. */
export async function pollUntil(
  url: string,
  limitSeconds: number,
  check: (response: Response) => Promise<PollOutcome>,
  fetchImpl: typeof fetch = fetch,
  intervalMs = 15_000,
): Promise<{ seconds: number | null; transientErrors: number }> {
  const start = Date.now();
  const deadline = start + limitSeconds * 1000;
  let transientErrors = 0;
  while (Date.now() <= deadline) {
    let outcome: PollOutcome;
    try {
      // A response after the deadline must not count as within it.
      const signal = AbortSignal.timeout(Math.max(1, deadline - Date.now()));
      outcome = await check(
        await fetchImpl(url, { cache: "no-store", signal }),
      );
    } catch {
      outcome = "transient";
    }
    if (outcome === "done" && Date.now() <= deadline) {
      return {
        seconds: Math.round((Date.now() - start) / 1000),
        transientErrors,
      };
    }
    if (outcome === "transient") transientErrors++;
    const pause = Math.min(intervalMs, deadline - Date.now());
    if (pause > 0) await new Promise((resolve) => setTimeout(resolve, pause));
  }
  return { seconds: null, transientErrors };
}

const DESTROYED = new Set(["ok", "deleted"]);
const NOT_FOUND = new Set(["not found", "not_found"]);

/** Every property task 1.2 needs; a CDN that still serves the object fails. */
export function destroyPassed(report: Record<string, unknown>): boolean {
  const attempts = Array.isArray(report.destroy_attempts)
    ? report.destroy_attempts as DestroyAttempt[]
    : [];
  const cdn = report.cdn as { seconds: number | null } | undefined;
  const stale = report.stale_retry as DestroyAttempt | undefined;
  const byAssetId = attempts.some((attempt) =>
    attempt.method.includes("asset_id") && DESTROYED.has(attempt.result)
  );
  return attempts.some((attempt) => DESTROYED.has(attempt.result)) &&
    report.lookup_after_destroy === "absent" &&
    typeof cdn?.seconds === "number" &&
    report.reupload_has_new_asset_id === true &&
    (!byAssetId || (stale !== undefined && NOT_FOUND.has(stale.result) &&
      report.new_object_survives_stale_retry === true)) &&
    report.new_object_downloadable === true;
}

type Variant = {
  name: string;
  transformation: string | null;
  usePreset: boolean;
};

function variants(flag: string): Variant[] {
  return [
    // Today's contract, also what signatures issued before the rollout send.
    // It strips only if the preset itself carries the flag.
    {
      name: "current",
      transformation: "w_2048,h_2048,c_limit",
      usePreset: true,
    },
    // Today's contract when a client nulls both limits: no transformation.
    { name: "current_no_limits", transformation: null, usePreset: true },
    {
      name: "candidate",
      transformation: `w_2048,h_2048,c_limit,${flag}`,
      usePreset: true,
    },
    // A client that nulls both limits still gets the flag.
    { name: "candidate_no_limits", transformation: flag, usePreset: true },
    // External event import: no preset, flag signed by the server.
    { name: "import_candidate", transformation: flag, usePreset: false },
  ];
}

async function metadataChecks(
  config: Config,
  runId: string,
  flag: string,
  created: Set<string>,
) {
  const results = [];
  for (const variant of variants(flag)) {
    for (const fixture of FIXTURE_LIST) {
      const folder = variant.usePreset
        ? "content_submissions"
        : "moliseis_hygiene_check";
      const publicId = `${folder}/${await sha256Hex(
        `${runId}|${variant.name}|${fixture.file}`,
      )}`;
      // Registered before the upload, so a lost response is still cleaned up.
      created.add(publicId);
      try {
        const uploaded = await upload(
          config,
          fixture,
          publicId,
          variant.transformation,
          { usePreset: variant.usePreset },
        );
        const bytes = await download(uploaded.secureUrl);
        const record = await exifTool(bytes);
        const personal = personalMetadataTags(record);
        const shown = visualSize(record);
        const expected = !variant.transformation?.includes("c_limit") &&
            fixture.file === "jpeg_large.jpg"
          ? { width: 2600, height: 1800 }
          : fixture.visual;
        // Allow one pixel of resize rounding.
        const sizeOk = shown !== null &&
          Math.abs(shown.width - expected.width) <= 1 &&
          Math.abs(shown.height - expected.height) <= 1;
        let pixels: boolean | null = true;
        if (fixture.file === "jpeg_orientation.jpg") {
          pixels = orientationByPixels(bytes, record);
          if (pixels === null) {
            // Stored in another format: check the pixels of a JPEG delivery.
            const jpg = await download(
              uploaded.secureUrl.replace("/upload/", "/upload/f_jpg/"),
            );
            pixels = orientationByPixels(jpg, await exifTool(jpg));
          }
        }
        const orientationOk = sizeOk && pixels === true;
        results.push({
          variant: variant.name,
          fixture: fixture.file,
          stored_format: uploaded.format,
          stored_size: `${uploaded.width}x${uploaded.height}`,
          visual_size: shown ? `${shown.width}x${shown.height}` : "unknown",
          orientation_ok: orientationOk,
          orientation_pixels: pixels ?? "not_jpeg",
          personal_metadata: personal,
          pass: personal.length === 0 && orientationOk,
        });
      } catch (error) {
        results.push({
          variant: variant.name,
          fixture: fixture.file,
          error: error instanceof Error ? error.message : "unknown error",
          pass: false,
        });
      }
    }
  }
  return results;
}

async function destroyChecks(
  config: Config,
  runId: string,
  flag: string,
  created: Set<string>,
  cdnLimitSeconds: number,
) {
  const fixture = FIXTURE_LIST[0];
  const transformation = `w_2048,h_2048,c_limit,${flag}`;
  const publicId = `content_submissions/${await sha256Hex(
    `${runId}|destroy`,
  )}`;
  const report: Record<string, unknown> = {};

  created.add(publicId);
  const first = await upload(config, fixture, publicId, transformation);
  await download(first.secureUrl); // Warm the CDN before invalidating it.

  // asset_id first: it names one incarnation, so a stale retry cannot reach a
  // re-upload. public_id is the fallback that invalidated on 2026-12-19.
  const attempts: DestroyAttempt[] = [];
  for (const path of ["destroy", "image/destroy"] as const) {
    attempts.push(await destroyByAssetIdUploadApi(config, first.assetId, path));
    if (DESTROYED.has(attempts.at(-1)!.result)) break;
  }
  if (!attempts.some((attempt) => DESTROYED.has(attempt.result))) {
    attempts.push({
      method: "upload_api_destroy_public_id",
      status: 200,
      result: await cleanupByPublicId(config, publicId),
    });
  }
  report.destroy_attempts = attempts;
  report.lookup_after_destroy = (await lookup(config, publicId)) === null
    ? "absent"
    : "still_present";
  // Before the re-upload: afterwards the same URL serves the new object.
  report.cdn = await secondsUntilCdnStops(
    first.secureUrl,
    cdnLimitSeconds,
  );

  const second = await upload(config, fixture, publicId, transformation);
  report.reupload_has_new_asset_id = second.assetId !== first.assetId;

  // A stale retry by asset_id must not touch the new object; by public_id it
  // would, so no retry is attempted.
  const working = attempts.find((attempt) => DESTROYED.has(attempt.result))
    ?.method;
  if (working?.startsWith("upload_api_asset_id:")) {
    report.stale_retry = await destroyByAssetIdUploadApi(
      config,
      first.assetId,
      working.slice("upload_api_asset_id:".length) as
        | "destroy"
        | "image/destroy",
    );
    const afterRetry = await lookup(config, publicId);
    report.new_object_survives_stale_retry = afterRetry?.asset_id ===
      second.assetId;
  }
  try {
    await download(second.secureUrl);
    report.new_object_downloadable = true;
  } catch {
    report.new_object_downloadable = false;
  }

  // Backup keeps earlier versions; without it the versions list is absent or empty.
  const withVersions = await lookup(config, publicId, true);
  const versions = withVersions?.versions;
  report.backup_versions_listed = Array.isArray(versions)
    ? versions.length
    : "not_reported";

  report.pass = destroyPassed(report);
  return report;
}

/** Signature ages tried: the plan assumes Cloudinary refuses any older than one hour. */
export const SIGNATURE_AGES_SECONDS = [3300, 3900, 7200];

export type SignatureResult = {
  age_seconds: number;
  accepted: boolean;
  error?: string;
};

/** Valid for at most one hour: accepted at 55 minutes, refused as stale past 60. */
export function signatureValidityPassed(results: SignatureResult[]): boolean {
  return results.length === SIGNATURE_AGES_SECONDS.length &&
    results.every((result) =>
      result.accepted === (result.age_seconds < 3600) &&
      // A refusal counts only when Cloudinary names the stale timestamp.
      (result.accepted || /stale/i.test(result.error ?? ""))
    );
}

async function signatureChecks(
  config: Config,
  runId: string,
  flag: string,
  created: Set<string>,
): Promise<SignatureResult[]> {
  const results: SignatureResult[] = [];
  for (const ageSeconds of SIGNATURE_AGES_SECONDS) {
    const publicId = `content_submissions/${await sha256Hex(
      `${runId}|signature|${ageSeconds}`,
    )}`;
    created.add(publicId);
    try {
      await upload(
        config,
        FIXTURE_LIST[0],
        publicId,
        `w_2048,h_2048,c_limit,${flag}`,
        { ageSeconds },
      );
      results.push({ age_seconds: ageSeconds, accepted: true });
    } catch (error) {
      // Cloudinary's refusal text ("Stale request ...") carries no secret.
      const message = error instanceof Error ? error.message : "";
      results.push({
        age_seconds: ageSeconds,
        accepted: false,
        error: message.startsWith("upload failed") ? message : "request_failed",
      });
    }
  }
  return results;
}

class SignatureOnly extends Error {}

function parseArgs(args: string[]) {
  let flag = "fl_force_strip,f_webp";
  let skipDestroy = false;
  let signatureOnly = false;
  let cdnLimitSeconds = 300;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--flag") flag = args[++i] ?? "";
    else if (args[i] === "--skip-destroy") skipDestroy = true;
    else if (args[i] === "--signature-only") signatureOnly = true;
    else if (args[i] === "--cdn-wait") cdnLimitSeconds = Number(args[++i]);
    else throw new Error(`Unknown argument ${args[i]}`);
  }
  if (!/^[a-z]+_[a-z0-9_]+(,[a-z]+_[a-z0-9_]+)*$/.test(flag)) {
    throw new Error(
      "--flag must be a transformation such as fl_force_strip,f_webp",
    );
  }
  if (!Number.isSafeInteger(cdnLimitSeconds) || cdnLimitSeconds < 0) {
    throw new Error("--cdn-wait must be a whole number of seconds");
  }
  return { flag, skipDestroy, signatureOnly, cdnLimitSeconds };
}

if (import.meta.main) {
  const { flag, skipDestroy, signatureOnly, cdnLimitSeconds } = parseArgs(
    Deno.args,
  );
  const config: Config = {
    cloudName: requiredEnv("CLOUDINARY_CLOUD_NAME"),
    apiKey: requiredEnv("CLOUDINARY_API_KEY"),
    apiSecret: requiredEnv("CLOUDINARY_API_SECRET"),
    uploadPreset: requiredEnv("CLOUDINARY_CONTENT_UPLOAD_PRESET"),
  };
  const runId = crypto.randomUUID();
  const created = new Set<string>();
  const report: Record<string, unknown> = { flag };
  let cleanupFailed = false;
  try {
    report.signatures = await signatureChecks(config, runId, flag, created);
    report.signature_valid_at_most_one_hour = signatureValidityPassed(
      report.signatures as SignatureResult[],
    );
    if (signatureOnly) throw new SignatureOnly();
    report.preset = await presetSettings(config);
    report.metadata = await metadataChecks(config, runId, flag, created);
    if (!skipDestroy) {
      report.destroy = await destroyChecks(
        config,
        runId,
        flag,
        created,
        cdnLimitSeconds,
      );
    }
  } catch (error) {
    if (!(error instanceof SignatureOnly)) {
      report.error = error instanceof Error ? error.message : "unknown error";
    }
  } finally {
    const cleanup: Record<string, number> = {};
    for (const publicId of created) {
      let result: string;
      try {
        result = await cleanupByPublicId(config, publicId);
      } catch {
        result = "request_failed";
      }
      // "not found" is expected for objects already destroyed or never stored.
      if (!DESTROYED.has(result) && !NOT_FOUND.has(result)) {
        cleanupFailed = true;
      }
      cleanup[result] = (cleanup[result] ?? 0) + 1;
    }
    report.cleanup = cleanup;
    report.cleanup_hint =
      `Objects carry the tag ${CHECK_TAG} if any must be removed by hand.`;
  }
  if (Array.isArray(report.metadata)) {
    // Old signatures send `current`; if they keep metadata, the manual audit
    // must run at least one hour after the deploy.
    report.old_signatures_stripped = report.metadata
      .filter((result) => result.variant.startsWith("current"))
      .every((result) => result.pass);
  }
  console.log(JSON.stringify(report, null, 2));
  const signaturePass = report.signature_valid_at_most_one_hour === true;
  const metadataPass = signatureOnly || Array.isArray(report.metadata) &&
      report.metadata
        .filter((result) => !result.variant.startsWith("current"))
        .every((result) => result.pass);
  const destroyPass = skipDestroy || signatureOnly ||
    (isRecord(report.destroy) && report.destroy.pass === true);
  if (
    report.error || !signaturePass || !metadataPass || !destroyPass ||
    cleanupFailed
  ) {
    Deno.exit(1);
  }
}
