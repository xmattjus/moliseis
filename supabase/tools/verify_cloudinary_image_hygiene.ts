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
];

type ExifToolRecord = Record<string, unknown>;

/** Personal metadata ExifTool still reports: sentinel text, GPS or capture time. */
export function personalMetadataTags(record: ExifToolRecord): string[] {
  return Object.entries(record)
    .filter(([key, value]) => {
      if (key === "SourceFile" || key.startsWith("System:")) return false;
      if (key.startsWith("File:") || key.startsWith("ExifTool:")) return false;
      const text = String(value);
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
  { usePreset = true, overwrite = false } = {},
): Promise<Uploaded> {
  const signable: Record<string, string> = {
    public_id: publicId,
    timestamp: String(Math.floor(Date.now() / 1000)),
    overwrite: String(overwrite),
    tags: CHECK_TAG,
  };
  // The historical rewrite overwrites in place and purges the CDN copy.
  if (overwrite) signable.invalidate = "true";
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

/** Upload API destroy addressed by asset_id, with CDN invalidation. */
async function destroyByAssetIdUploadApi(
  config: Config,
  assetId: string,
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
  const response = await fetch(apiUrl(config, "image/destroy"), {
    method: "POST",
    body: form,
  });
  const body = await readJson(response);
  return {
    method: "upload_api_destroy_asset_id",
    status: response.status,
    result: isRecord(body) && typeof body.result === "string"
      ? body.result
      : errorSummary(response.status, body),
  };
}

/** Admin API bulk delete addressed by asset_id, with CDN invalidation. */
async function destroyByAssetIdAdminApi(
  config: Config,
  assetId: string,
): Promise<DestroyAttempt> {
  const query = new URLSearchParams();
  query.append("asset_ids[]", assetId);
  query.set("invalidate", "true");
  const response = await fetch(apiUrl(config, `resources?${query}`), {
    method: "DELETE",
    headers: { Authorization: basicAuth(config) },
  });
  const body = await readJson(response);
  const deleted = isRecord(body) && isRecord(body.deleted)
    ? body.deleted[assetId]
    : undefined;
  return {
    method: "admin_api_delete_asset_ids",
    status: response.status,
    result: typeof deleted === "string"
      ? deleted
      : errorSummary(response.status, body),
  };
}

/** Upload API destroy by public_id, used only to remove this script's objects. */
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
  let transientErrors = 0;
  while ((Date.now() - start) / 1000 <= limitSeconds) {
    let outcome: PollOutcome;
    try {
      outcome = await check(await fetchImpl(url, { cache: "no-store" }));
    } catch {
      outcome = "transient";
    }
    if (outcome === "done") {
      return {
        seconds: Math.round((Date.now() - start) / 1000),
        transientErrors,
      };
    }
    if (outcome === "transient") transientErrors++;
    await new Promise((resolve) => setTimeout(resolve, intervalMs));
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
  return attempts.some((attempt) => DESTROYED.has(attempt.result)) &&
    report.lookup_after_destroy === "absent" &&
    typeof cdn?.seconds === "number" &&
    report.reupload_has_new_asset_id === true &&
    stale !== undefined && NOT_FOUND.has(stale.result) &&
    report.new_object_survives_stale_retry === true &&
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
        const pixels = fixture.file === "jpeg_orientation.jpg"
          ? orientationByPixels(bytes, record)
          : true;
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

  const attempts: DestroyAttempt[] = [
    await destroyByAssetIdUploadApi(config, first.assetId),
  ];
  if (attempts[0].result !== "ok") {
    attempts.push(await destroyByAssetIdAdminApi(config, first.assetId));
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

  // A stale retry of the first destruction must not touch the new object.
  const working = attempts.find((attempt) => DESTROYED.has(attempt.result))
    ?.method;
  const staleRetry = working === "admin_api_delete_asset_ids"
    ? await destroyByAssetIdAdminApi(config, first.assetId)
    : await destroyByAssetIdUploadApi(config, first.assetId);
  report.stale_retry = staleRetry;
  const afterRetry = await lookup(config, publicId);
  report.new_object_survives_stale_retry = afterRetry?.asset_id ===
    second.assetId;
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

/**
 * The historical rewrite: overwrite in place with the flag and `invalidate`,
 * then require that the new URL and the old, cached URL both stop exposing
 * the original metadata.
 */
async function overwriteChecks(
  config: Config,
  runId: string,
  flag: string,
  created: Set<string>,
  cdnLimitSeconds: number,
) {
  const fixture = FIXTURE_LIST[0];
  const publicId = `content_submissions/${await sha256Hex(
    `${runId}|overwrite`,
  )}`;
  const report: Record<string, unknown> = {};
  created.add(publicId);
  // Without the preset, so the original keeps its metadata even after the
  // preset gains the flag; otherwise the check would prove nothing.
  const first = await upload(config, fixture, publicId, null, {
    usePreset: false,
  });
  const firstRecord = await exifTool(await download(first.secureUrl));
  report.original_had_metadata = personalMetadataTags(firstRecord).length > 0;

  const rewritten = await upload(config, fixture, publicId, flag, {
    usePreset: false,
    overwrite: true,
  });
  report.same_asset_id = rewritten.assetId === first.assetId;
  report.new_url_differs = rewritten.secureUrl !== first.secureUrl;
  report.new_url_clean = personalMetadataTags(
    await exifTool(await download(rewritten.secureUrl)),
  ).length === 0;
  report.old_url = await pollUntil(
    first.secureUrl,
    cdnLimitSeconds,
    async (response) => {
      if (response.status === 404) {
        await response.body?.cancel();
        return "done";
      }
      if (!response.ok) {
        await response.body?.cancel();
        return "transient";
      }
      const bytes = new Uint8Array(await response.arrayBuffer());
      return personalMetadataTags(await exifTool(bytes)).length === 0
        ? "done"
        : "wait";
    },
  );
  report.pass = report.original_had_metadata === true &&
    report.new_url_clean === true &&
    typeof (report.old_url as { seconds: number | null }).seconds === "number";
  return report;
}

function parseArgs(args: string[]) {
  let flag = "fl_force_strip";
  let skipDestroy = false;
  let cdnLimitSeconds = 300;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--flag") flag = args[++i] ?? "";
    else if (args[i] === "--skip-destroy") skipDestroy = true;
    else if (args[i] === "--cdn-wait") cdnLimitSeconds = Number(args[++i]);
    else throw new Error(`Unknown argument ${args[i]}`);
  }
  if (!/^fl_[a-z_]+$/.test(flag)) throw new Error("--flag must be fl_<name>");
  if (!Number.isSafeInteger(cdnLimitSeconds) || cdnLimitSeconds < 0) {
    throw new Error("--cdn-wait must be a whole number of seconds");
  }
  return { flag, skipDestroy, cdnLimitSeconds };
}

if (import.meta.main) {
  const { flag, skipDestroy, cdnLimitSeconds } = parseArgs(Deno.args);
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
    report.preset = await presetSettings(config);
    report.metadata = await metadataChecks(config, runId, flag, created);
    if (!skipDestroy) {
      report.overwrite = await overwriteChecks(
        config,
        runId,
        flag,
        created,
        cdnLimitSeconds,
      );
      report.destroy = await destroyChecks(
        config,
        runId,
        flag,
        created,
        cdnLimitSeconds,
      );
    }
  } catch (error) {
    report.error = error instanceof Error ? error.message : "unknown error";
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
    // Evidence for the rollout barrier: old signatures send `current`.
    report.old_signatures_stripped = report.metadata
      .filter((result) => result.variant.startsWith("current"))
      .every((result) => result.pass);
  }
  console.log(JSON.stringify(report, null, 2));
  const metadataPass = Array.isArray(report.metadata) &&
    report.metadata
      .filter((result) => !result.variant.startsWith("current"))
      .every((result) => result.pass);
  const destroyPass = skipDestroy ||
    (isRecord(report.destroy) && report.destroy.pass === true &&
      isRecord(report.overwrite) && report.overwrite.pass === true);
  if (report.error || !metadataPass || !destroyPass || cleanupFailed) {
    Deno.exit(1);
  }
}
