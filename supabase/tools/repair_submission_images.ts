// Recoverable local batch for step 1.13 of submission_image_hygiene_runbook.md:
// replaces the photos of pending submissions that block the audit with sanitized
// copies, through the deployed Admin and upload endpoints. It prints counts and
// codes only; every detail stays in the private workspace.
import {
  auditUrls,
  exifTool,
  originalUrl,
  summarize,
} from "./audit_image_metadata.ts";
import { parseCloudinaryUploadSource } from "../functions/_shared/cloudinary.ts";

/**
 * The last checkpoint of a repair. Each one is written before the next remote
 * change starts, so a resume knows which change may have happened:
 * - planned: nothing was done;
 * - saved: the original file is in the workspace;
 * - uploaded: the receipt is known, an association may exist;
 * - replacing: the original may be gone, only the saved file is certain;
 * - associated: the new photo is on the submission, not verified;
 * - verified: the new photo is clean, the original may be gone;
 * - done: both were confirmed on the submission;
 * - settled: closed by the operator after a manual repair.
 */
type State =
  | "planned"
  | "saved"
  | "uploaded"
  | "replacing"
  | "associated"
  | "verified"
  | "done"
  | "settled";

type Receipt = {
  url: string;
  width: number;
  height: number;
  mime_type: string;
  duration_seconds: null;
};

export type Entry = {
  submission_id: number;
  asset_id: number;
  url: string;
  state: State;
  /** Why the last attempt was refused. The entry then waits for `--retry`. */
  problem: string | null;
  /** The photos of the submission in the export: none is the new one. */
  known_ids: number[];
  original?: {
    file: string;
    sha256: string;
    width: number;
    height: number;
    /** What a person must compare by eye. */
    look_at: string[];
  };
  receipt?: Receipt;
  replacement?: { id: number; url: string };
};

export type Manifest = {
  project: string;
  cloud: string;
  planned_at: string;
  entries: Entry[];
};

type Submission = {
  status: string;
  assets: { id: number; url: string }[];
};

export type Dependencies = {
  fetch: typeof fetch;
  inspect: (bytes: Uint8Array) => Promise<Record<string, unknown>>;
  token: () => string | undefined;
  apiKey: () => string | undefined;
  now: () => number;
  log: (line: string) => void;
};

/**
 * Ends the run with a code that is safe to print. `refused` is a definite
 * answer, recorded on the entry; any other stop leaves the outcome open.
 */
export class Stop extends Error {
  constructor(readonly code: string, readonly refused = false) {
    super(code);
  }
}
const refuse = (code: string) => new Stop(code, true);

const VERSION = 1;
const MAX_PHOTOS = 5;
const MAX_BATCH = 25;
const REQUEST_TIMEOUT_MS = 120_000;
const EXPORT_MAX_AGE_SECONDS = 3600;
const EXPORT_HEADER = "submission_id,asset_id,associations,exported_at,url";
// The formats that the server accepts for a copy.
const EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "image/gif": "gif",
};

// Private workspace ----------------------------------------------------------

async function sha256(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Atomic and flushed: after a crash the file is the old or the new one. */
async function writeDurably(path: string, bytes: Uint8Array): Promise<void> {
  const temporary = `${path}.tmp`;
  await Deno.writeFile(temporary, bytes, { mode: 0o600 });
  using file = await Deno.open(temporary, { write: true });
  await file.sync();
  await Deno.rename(temporary, path);
  using folder = await Deno.open(path.slice(0, path.lastIndexOf("/")));
  await folder.sync();
}

const encode = (value: string) => new TextEncoder().encode(value);

export async function saveManifest(
  workspace: string,
  manifest: Manifest,
): Promise<void> {
  const body = JSON.stringify(manifest);
  await writeDurably(
    `${workspace}/manifest.json`,
    encode(JSON.stringify(
      { version: VERSION, sha256: await sha256(encode(body)), body: manifest },
      null,
      2,
    )),
  );
}

/** The digest catches a truncated, damaged or edited file, not a forged one. */
export async function loadManifest(workspace: string): Promise<Manifest> {
  let text: string;
  try {
    text = await Deno.readTextFile(`${workspace}/manifest.json`);
  } catch {
    throw new Stop("manifest_missing");
  }
  let file: { version?: unknown; sha256?: unknown; body?: Manifest };
  try {
    file = JSON.parse(text) ?? {};
  } catch {
    throw new Stop("manifest_corrupt");
  }
  if (file.version !== VERSION) throw new Stop("manifest_incompatible");
  if (
    !file.body ||
    file.sha256 !== await sha256(encode(JSON.stringify(file.body)))
  ) throw new Stop("manifest_corrupt");
  return file.body;
}

/** One command at a time per workspace. The system frees the lock on a crash. */
export async function withWorkspace<T>(
  workspace: string,
  action: () => Promise<T>,
): Promise<T> {
  let info: Deno.FileInfo;
  try {
    info = await Deno.stat(workspace);
  } catch {
    throw new Stop("workspace_missing");
  }
  if (!info.isDirectory || ((info.mode ?? 0) & 0o077) !== 0) {
    throw new Stop("workspace_not_private");
  }
  const lock = await Deno.open(`${workspace}/lock`, {
    create: true,
    write: true,
    mode: 0o600,
  });
  const locked = lock.lock(true);
  let timer: ReturnType<typeof setTimeout> | undefined;
  const taken = await Promise.race([
    locked.then(() => true),
    new Promise<false>((resolve) => {
      timer = setTimeout(() => resolve(false), 1000);
    }),
  ]);
  clearTimeout(timer);
  if (!taken) {
    locked.then(() => lock.close(), () => {});
    throw new Stop("workspace_in_use");
  }
  try {
    return await action();
  } finally {
    lock.close();
  }
}

// Remote services ------------------------------------------------------------

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
const isId = (value: unknown): value is number =>
  Number.isSafeInteger(value) && (value as number) > 0;

/** A POST that never follows a redirect; null when there is no usable answer. */
async function post(
  dependencies: Dependencies,
  url: string,
  init: RequestInit,
): Promise<{ status: number; body: Record<string, unknown> } | null> {
  try {
    const response = await dependencies.fetch(url, {
      ...init,
      method: "POST",
      redirect: "manual",
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
    const body: unknown = await response.json();
    return isRecord(body) ? { status: response.status, body } : null;
  } catch {
    return null;
  }
}

async function invoke(
  dependencies: Dependencies,
  manifest: Manifest,
  name: "admin-content-submissions" | "prepare-cloudinary-upload",
  request: Record<string, unknown>,
): Promise<{ status: number; code: unknown; body: Record<string, unknown> }> {
  const token = dependencies.token();
  const apiKey = dependencies.apiKey();
  if (!token || !apiKey) throw new Stop("credentials_missing");
  const answer = await post(
    dependencies,
    `https://${manifest.project}.supabase.co/functions/v1/${name}`,
    {
      headers: {
        apikey: apiKey,
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(request),
    },
  );
  if (!answer) throw new Stop("outcome_unknown");
  if (answer.status === 401 || answer.status === 403) {
    throw new Stop("authentication_refused");
  }
  return { ...answer, code: answer.body.code };
}

/** The submission as the server has it now; null when it does not exist. */
async function getSubmission(
  dependencies: Dependencies,
  manifest: Manifest,
  id: number,
): Promise<Submission | null> {
  const { status, code, body } = await invoke(
    dependencies,
    manifest,
    "admin-content-submissions",
    { operation: "getById", submission_id: id },
  );
  if (status === 404 && code === "NOT_FOUND") return null;
  const submission = body.submission;
  if (
    status !== 200 || !isRecord(submission) || submission.id !== id ||
    typeof submission.status !== "string" ||
    !Array.isArray(submission.assets) ||
    !submission.assets.every((asset) =>
      isRecord(asset) && isId(asset.id) && typeof asset.url === "string"
    )
  ) throw new Stop("outcome_unknown");
  return submission as Submission;
}

async function getPending(
  dependencies: Dependencies,
  manifest: Manifest,
  entry: Entry,
): Promise<Submission> {
  const submission = await getSubmission(
    dependencies,
    manifest,
    entry.submission_id,
  );
  if (submission === null) throw refuse("submission_missing");
  if (submission.status !== "pending") throw refuse("submission_not_pending");
  return submission;
}

function hasOriginal(submission: Submission, entry: Entry): boolean {
  const asset = submission.assets.find(({ id }) => id === entry.asset_id);
  if (asset && asset.url !== entry.url) throw refuse("original_changed");
  return asset !== undefined;
}

const hasReplacement = (submission: Submission, entry: Entry) =>
  submission.assets.some(({ id, url }) =>
    id === entry.replacement?.id && url === entry.replacement.url
  );

/** The audit of one stored original, with the bytes that it inspected. */
async function auditStored(dependencies: Dependencies, url: string) {
  let bytes: Uint8Array | undefined;
  let record: Record<string, unknown> | undefined;
  const [audit] = await auditUrls(
    [url],
    (input, init) =>
      dependencies.fetch(input, {
        ...init,
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      }),
    async (downloaded) => {
      bytes = downloaded;
      return record = await dependencies.inspect(downloaded);
    },
  );
  return { ...audit, bytes, record };
}

function imageSize(record: Record<string, unknown>): [number, number] | null {
  const match = /^(\d+) (\d+)$/.exec(String(record["Composite:ImageSize"]));
  return match ? [Number(match[1]), Number(match[2])] : null;
}

// Repair of one photo --------------------------------------------------------

const fileName = (entry: Entry) => `${entry.submission_id}-${entry.asset_id}`;

async function saveOriginal(
  dependencies: Dependencies,
  workspace: string,
  entry: Entry,
): Promise<void> {
  const { status, bytes, record } = await auditStored(dependencies, entry.url);
  if (status === "error") throw refuse("download_failed");
  if (status === "clean") throw refuse("original_already_clean");
  if (!bytes || !record) throw refuse("original_unavailable");
  const extension = EXTENSIONS[String(record["File:MIMEType"])];
  const size = imageSize(record);
  if (!extension || !size) throw refuse("unsupported_format");

  // The server applies the orientation to the pixels of the copy.
  const orientation = Number(record["IFD0:Orientation"] ?? 1);
  const [width, height] = orientation >= 5 ? size.reverse() : size;
  const look_at: string[] = [];
  if (orientation !== 1 || extension === "heic") look_at.push("orientation");
  if (
    [4, 6].includes(Number(record["PNG:ColorType"])) ||
    "PNG:Transparency" in record || extension === "webp" || extension === "gif"
  ) look_at.push("transparency");
  if (extension === "gif") look_at.push("animation");

  const file = `originals/${fileName(entry)}.${extension}`;
  await Deno.mkdir(`${workspace}/originals`, { recursive: true, mode: 0o700 });
  await writeDurably(`${workspace}/${file}`, bytes);
  entry.original = {
    file,
    sha256: await sha256(bytes as Uint8Array<ArrayBuffer>),
    width,
    height,
    look_at,
  };
}

/** The saved original, only if it is still the file that was downloaded. */
async function readOriginal(
  workspace: string,
  entry: Entry,
): Promise<Uint8Array<ArrayBuffer>> {
  try {
    const bytes = await Deno.readFile(`${workspace}/${entry.original!.file}`);
    if (await sha256(bytes) === entry.original!.sha256) return bytes;
  } catch {
    // Reported below.
  }
  throw refuse("saved_original_damaged");
}

function sameSize(
  entry: Entry,
  width: unknown,
  height: unknown,
): boolean {
  const { original } = entry;
  return original === undefined ||
    (width === original.width && height === original.height) ||
    // ExifTool gives a HEIC its size before the rotation of the container.
    (original.file.endsWith(".heic") && width === original.height &&
      height === original.width);
}

/** Uploads the saved original, or finds the same bytes already uploaded. */
async function uploadOriginal(
  dependencies: Dependencies,
  workspace: string,
  manifest: Manifest,
  entry: Entry,
): Promise<void> {
  const bytes = await readOriginal(workspace, entry);
  const hash = entry.original!.sha256;
  const prepared = await invoke(
    dependencies,
    manifest,
    "prepare-cloudinary-upload",
    { content_sha256: hash, max_width: null, max_height: null },
  );
  if (prepared.status !== 200) throw refuse("upload_not_prepared");

  let uploaded: Record<string, unknown>;
  if (prepared.body.outcome === "duplicate" && isRecord(prepared.body.asset)) {
    uploaded = prepared.body.asset;
  } else if (
    prepared.body.outcome === "authorized" && isRecord(prepared.body.fields)
  ) {
    const form = new FormData();
    for (const [key, value] of Object.entries(prepared.body.fields)) {
      form.set(key, String(value));
    }
    form.set("file", new Blob([bytes]));
    const answer = await post(
      dependencies,
      `https://api.cloudinary.com/v1_1/${manifest.cloud}/image/upload`,
      { body: form },
    );
    // The name is the content and is never overwritten, so repeating is safe.
    if (!answer) throw new Stop("outcome_unknown");
    if (answer.status !== 200) throw refuse("upload_refused");
    uploaded = {
      ...answer.body,
      mime_type: answer.body.format === "jpg"
        ? "image/jpeg"
        : `image/${answer.body.format}`,
    };
  } else {
    throw refuse("upload_not_prepared");
  }

  const { secure_url: url, width, height, mime_type } = uploaded;
  if (
    typeof url !== "string" || typeof mime_type !== "string" ||
    parseCloudinaryUploadSource(url, manifest.cloud)?.publicId !==
      `content_submissions/${hash}`
  ) throw refuse("upload_not_recognized");
  // An old upload can still depend on its orientation tag, unlike its copy.
  if (!sameSize(entry, width, height) && !sameSize(entry, height, width)) {
    throw refuse("size_changed");
  }
  entry.receipt = {
    url,
    width: width as number,
    height: height as number,
    mime_type,
    duration_seconds: null,
  };
}

/** Associates the receipt. The server replays an association already made. */
async function associate(
  dependencies: Dependencies,
  workspace: string,
  manifest: Manifest,
  entry: Entry,
  save: () => Promise<void>,
): Promise<{ id: number; url: string } | "limit_reached"> {
  for (let uploadAgain = true;; uploadAgain = false) {
    const { status, code, body } = await invoke(
      dependencies,
      manifest,
      "admin-content-submissions",
      {
        operation: "associateStagedAsset",
        submission_id: entry.submission_id,
        asset: entry.receipt,
      },
    );
    if (code === "ASSET_UNAVAILABLE" && uploadAgain) {
      await uploadOriginal(dependencies, workspace, manifest, entry);
      await save();
      continue;
    }
    switch (code) {
      case "ASSET_LIMIT_REACHED":
        return "limit_reached";
      case "ASSET_UNAVAILABLE":
      case "ASSET_COPY_UNAVAILABLE":
      case "ASSET_METADATA_CONFLICT":
        throw refuse(code.toLowerCase());
      case "INVALID_STATUS_TRANSITION":
      case "NOT_FOUND":
        throw refuse("submission_not_pending");
    }
    const { asset } = body;
    if (
      status !== 200 || !isRecord(asset) || !isId(asset.id) ||
      typeof asset.url !== "string"
    ) throw new Stop("outcome_unknown");
    return { id: asset.id, url: asset.url };
  }
}

/** Deletes the original. The caller reads the submission again afterwards. */
async function deleteOriginal(
  dependencies: Dependencies,
  manifest: Manifest,
  entry: Entry,
): Promise<void> {
  const { status, code } = await invoke(
    dependencies,
    manifest,
    "admin-content-submissions",
    {
      operation: "deleteAsset",
      submission_id: entry.submission_id,
      asset_id: entry.asset_id,
    },
  );
  if (status !== 200 && code !== "ASSET_NOT_FOUND") {
    throw code === "INVALID_STATUS_TRANSITION" || code === "NOT_FOUND"
      ? refuse("submission_not_pending")
      : new Stop("outcome_unknown");
  }
}

/** The new photo must be another row, not used by another repair. */
function assertNewCopy(
  manifest: Manifest,
  entry: Entry,
  replacement: { id: number; url: string },
): void {
  const prefix = `https://res.cloudinary.com/${manifest.cloud}/image/upload/v`;
  if (
    entry.known_ids.includes(replacement.id) ||
    manifest.entries.some((other) =>
      other !== entry && other.replacement?.id === replacement.id
    )
  ) throw refuse("replay_of_another_photo");
  if (
    !replacement.url.startsWith(prefix) ||
    !/^[1-9]\d*\/submissions\/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.webp$/
      .test(replacement.url.slice(prefix.length))
  ) throw refuse("replacement_not_a_copy");
}

/** Audits the stored original of the copy, and keeps it for the comparison. */
async function verifyReplacement(
  dependencies: Dependencies,
  workspace: string,
  entry: Entry,
): Promise<void> {
  const { status, bytes, record } = await auditStored(
    dependencies,
    entry.replacement!.url,
  );
  if (status === "error" || status === "unavailable") {
    throw new Stop("replacement_not_inspected");
  }
  if (status !== "clean") throw refuse("replacement_not_clean");
  const size = imageSize(record!);
  if (record!["File:MIMEType"] !== "image/webp" || !size) {
    throw refuse("replacement_not_a_copy");
  }
  if (!sameSize(entry, ...size)) throw refuse("size_changed");
  await Deno.mkdir(`${workspace}/copies`, { recursive: true, mode: 0o700 });
  await writeDurably(`${workspace}/copies/${fileName(entry)}.webp`, bytes!);
}

/** Continues one repair from its checkpoint, after reading the remote state. */
async function repairEntry(
  dependencies: Dependencies,
  workspace: string,
  manifest: Manifest,
  entry: Entry,
): Promise<void> {
  const save = () => saveManifest(workspace, manifest);
  const advance = async (state: State) => {
    entry.state = state;
    entry.problem = null;
    await save();
  };
  const pending = () => getPending(dependencies, manifest, entry);
  const add = () => associate(dependencies, workspace, manifest, entry, save);

  const current = await getSubmission(
    dependencies,
    manifest,
    entry.submission_id,
  );
  if (
    current?.status === "rejected" &&
    (entry.state !== "planned" || hasOriginal(current, entry))
  ) {
    // Nothing of it can be published, and its photos cannot be changed.
    delete entry.replacement;
    return await advance("settled");
  }

  if (["planned", "saved", "uploaded"].includes(entry.state)) {
    const submission = await pending();
    if (!hasOriginal(submission, entry)) throw refuse("original_missing");
    if (entry.state === "planned") {
      if (!isResolvable(entry.url, manifest.cloud)) {
        throw refuse("unsupported_reference");
      }
      await saveOriginal(dependencies, workspace, entry);
      await advance("saved");
    }
  }

  if (entry.state === "saved") {
    await uploadOriginal(dependencies, workspace, manifest, entry);
    await advance("uploaded");
  }

  let added: { id: number; url: string } | "limit_reached" | undefined;
  if (entry.state === "uploaded") {
    // The original can be this very upload. The server would then replay the
    // original for ever: no copy can be added before it is gone.
    const isThisUpload = originalUrl(entry.url)!
      .endsWith(`/content_submissions/${entry.original!.sha256}`);
    // At the limit the refusal comes after the copy, so it proves that the
    // photo can be copied before the original is deleted.
    added = isThisUpload ? "limit_reached" : await add();
    if (added === "limit_reached") await advance("replacing");
  }
  if (entry.state === "replacing") {
    if (hasOriginal(await pending(), entry)) {
      await readOriginal(workspace, entry);
      await deleteOriginal(dependencies, manifest, entry);
      if (hasOriginal(await pending(), entry)) {
        throw new Stop("original_not_deleted");
      }
    }
    added = await add();
    if (added === "limit_reached") throw refuse("place_taken");
  }
  if (added) {
    assertNewCopy(manifest, entry, added as { id: number; url: string });
    entry.replacement = added as { id: number; url: string };
    await advance("associated");
  }

  if (entry.state === "associated") {
    await verifyReplacement(dependencies, workspace, entry);
    await advance("verified");
  }

  if (entry.state === "verified") {
    let submission = await pending();
    if (!hasReplacement(submission, entry)) throw refuse("replacement_missing");
    if (hasOriginal(submission, entry)) {
      await deleteOriginal(dependencies, manifest, entry);
      submission = await pending();
    }
    if (!hasReplacement(submission, entry)) throw refuse("replacement_missing");
    if (hasOriginal(submission, entry)) throw new Stop("original_not_deleted");
    await advance("done");
  }
}

// Commands -------------------------------------------------------------------

type Row = { submission_id: number; asset_id: number; url: string };

/** Every row carries the total, so a shortened export cannot pass. */
export function parseExport(text: string, nowSeconds: number): Row[] {
  const [header, ...lines] = text.trimEnd().split(/\r?\n/);
  if (header.replaceAll('"', "") !== EXPORT_HEADER) {
    throw new Stop("export_not_recognized");
  }
  const rows = lines.map((line) => {
    const match =
      /^"?(\d+)"?,"?(\d+)"?,"?(\d+)"?,"?(\d+)"?,(?:"((?:[^"]|"")+)"|([^",]+))$/
        .exec(line);
    if (!match) throw new Stop("export_not_recognized");
    return {
      submission_id: Number(match[1]),
      asset_id: Number(match[2]),
      associations: Number(match[3]),
      exported_at: Number(match[4]),
      url: match[5]?.replaceAll('""', '"') ?? match[6],
    };
  });
  if (
    rows.length === 0 ||
    rows.some((row) =>
      row.associations !== rows.length ||
      row.exported_at !== rows[0].exported_at
    ) || new Set(rows.map((row) => row.asset_id)).size !== rows.length
  ) throw new Stop("export_incomplete");
  const age = nowSeconds - rows[0].exported_at;
  if (age > EXPORT_MAX_AGE_SECONDS || age < -300) {
    throw new Stop("export_stale");
  }
  return rows.map(({ submission_id, asset_id, url }) => (
    { submission_id, asset_id, url }
  )).sort((a, b) =>
    a.submission_id - b.submission_id || a.asset_id - b.asset_id
  );
}

/** An image of our own Cloudinary account whose stored original is certain. */
function isResolvable(url: string, cloud: string): boolean {
  return URL.canParse(url) &&
    originalUrl(url)?.split("/")[3] === encodeURIComponent(cloud);
}

function countBy(values: string[]): Record<string, number> {
  const counts: Record<string, number> = {};
  for (const value of values) counts[value] = (counts[value] ?? 0) + 1;
  return counts;
}

function progress(manifest: Manifest) {
  const { entries } = manifest;
  return {
    entries: entries.length,
    unresolved: entries.filter(isOpen).length,
    by_state: countBy(entries.map(({ state }) => state)),
    problems: countBy(
      entries.flatMap(({ problem, state }) =>
        problem && state !== "settled" ? [problem] : []
      ),
    ),
  };
}
const isOpen = ({ state }: Entry) => state !== "done" && state !== "settled";

export async function plan(
  dependencies: Dependencies,
  workspace: string,
  options: { project: string; cloud: string; exportFile: string },
) {
  if (
    await Deno.stat(`${workspace}/manifest.json`).then(() => true, () => false)
  ) throw new Stop("manifest_exists");
  const rows = parseExport(
    await Deno.readTextFile(options.exportFile),
    dependencies.now() / 1000,
  );
  const urls = [...new Set(rows.map(({ url }) => url))];
  const audits = [];
  for (const url of urls) {
    const { status, categories } = URL.canParse(url)
      ? await auditStored(dependencies, url)
      : { status: "unverified" as const, categories: [] };
    audits.push({ url, status, categories });
    if (audits.length % 25 === 0) {
      dependencies.log(`audited ${audits.length} of ${urls.length}`);
    }
  }
  // A failed download says nothing about the photo.
  if (audits.some(({ status }) => status === "error")) {
    throw new Stop("audit_incomplete");
  }

  const statuses = new Map(audits.map(({ url, status }) => [url, status]));
  const submissions = Map.groupBy(rows, (row) => row.submission_id);
  const entries = rows.flatMap((row): Entry[] => {
    const status = statuses.get(row.url)!;
    if (status === "clean" || status === "out_of_scope") return [];
    const problem = !isResolvable(row.url, options.cloud)
      ? "unsupported_reference"
      : status === "unavailable"
      ? "original_unavailable"
      : null;
    const known_ids = submissions.get(row.submission_id)!
      .map(({ asset_id }) => asset_id);
    return [{ ...row, state: "planned", problem, known_ids }];
  });
  const manifest: Manifest = {
    project: options.project,
    cloud: options.cloud,
    planned_at: new Date(dependencies.now()).toISOString(),
    entries,
  };
  await saveManifest(workspace, manifest);

  const planned = new Set(entries.map(({ asset_id }) => asset_id));
  const affected = submissions.values()
    .toArray().filter((photos) =>
      photos.some((row) => planned.has(row.asset_id))
    );
  const { by_status, by_category } = summarize(audits);
  return {
    project: options.project,
    population: { associations: rows.length, urls: urls.length },
    audit: { by_status, by_category },
    to_repair: {
      associations: entries.length,
      urls: new Set(entries.map(({ url }) => url)).size,
      submissions: affected.length,
      submissions_at_limit:
        affected.filter((photos) => photos.length >= MAX_PHOTOS).length,
      // A new photo goes last. The order holds only if no clean photo, which
      // stays where it is, comes after a replaced one.
      submissions_with_new_order:
        affected.filter((photos) =>
          photos.some((row, index) =>
            planned.has(row.asset_id) &&
            photos.slice(index).some((after) => !planned.has(after.asset_id))
          )
        ).length,
    },
    blocked: countBy(entries.flatMap(({ problem }) => problem ?? [])),
  };
}

function checkTarget(manifest: Manifest, project: string): void {
  if (manifest.project !== project) throw new Stop("project_mismatch");
}

export type Selection = {
  project: string;
  limit: number;
  submission?: number;
  retry?: boolean;
};

async function selectBatch(workspace: string, options: Selection) {
  const manifest = await loadManifest(workspace);
  checkTarget(manifest, options.project);
  if (!isId(options.limit) || options.limit > MAX_BATCH) {
    throw new Stop("limit_not_allowed");
  }
  const mayLackPhoto = ({ state }: Entry) =>
    ["replacing", "associated", "verified"].includes(state);
  const open = manifest.entries.filter(isOpen);
  // A submission that may lack its photo, or have it twice, goes before
  // anything else, whatever the operator selected.
  const urgent = open.filter(mayLackPhoto);
  const others = open.filter((entry) =>
    !mayLackPhoto(entry) && (options.retry || entry.problem === null) &&
    (options.submission === undefined ||
      entry.submission_id === options.submission)
  ).sort((a, b) =>
    Number(a.state === "planned") - Number(b.state === "planned")
  );
  return { manifest, batch: [...urgent, ...others].slice(0, options.limit) };
}

/** What `execute` would start with. It only reads the submissions. */
export async function dryRun(
  dependencies: Dependencies,
  workspace: string,
  options: Selection,
) {
  const { manifest, batch } = await selectBatch(workspace, options);
  const actions = [];
  for (const entry of batch) {
    const submission = await getSubmission(
      dependencies,
      manifest,
      entry.submission_id,
    );
    actions.push(
      submission?.status !== "pending"
        ? "submission_not_pending"
        : entry.state !== "planned"
        ? `resume_from_${entry.state}`
        : !hasOriginal(submission, entry)
        ? "original_missing"
        : submission.assets.length >= MAX_PHOTOS
        ? "delete_then_add"
        : "add_then_delete",
    );
  }
  return {
    dry_run: true,
    project: manifest.project,
    selected: batch.length,
    actions: countBy(actions),
    ...progress(manifest),
  };
}

export async function execute(
  dependencies: Dependencies,
  workspace: string,
  options: Selection,
) {
  const { manifest, batch } = await selectBatch(workspace, options);
  let completed = 0;
  let stopped: string | null = null;
  for (const [index, entry] of batch.entries()) {
    try {
      await repairEntry(dependencies, workspace, manifest, entry);
      completed++;
      dependencies.log(`${index + 1} of ${batch.length}: done`);
    } catch (error) {
      // Any failure ends the batch: the next one could fail the same way.
      if (!(error instanceof Stop)) throw error;
      stopped = error.code;
      if (error.refused) {
        entry.problem = error.code;
        await saveManifest(workspace, manifest);
      }
      dependencies.log(`${index + 1} of ${batch.length}: ${error.code}`);
      break;
    }
  }
  return {
    dry_run: false,
    project: manifest.project,
    selected: batch.length,
    completed,
    stopped,
    ...progress(manifest),
  };
}

/** Closes an entry that a person repaired, only if the server agrees. */
export async function settle(
  dependencies: Dependencies,
  workspace: string,
  options: {
    project: string;
    submission: number;
    asset: number;
    replacement?: number;
    removed?: boolean;
  },
) {
  const manifest = await loadManifest(workspace);
  checkTarget(manifest, options.project);
  const entry = manifest.entries.find((candidate) =>
    candidate.submission_id === options.submission &&
    candidate.asset_id === options.asset && isOpen(candidate)
  );
  if (!entry) throw new Stop("entry_not_open");
  const submission = await getSubmission(
    dependencies,
    manifest,
    entry.submission_id,
  );
  if (submission?.status === "accepted") throw new Stop("submission_accepted");
  if (submission?.status === "pending") {
    if (hasOriginal(submission, entry)) {
      throw new Stop("original_still_present");
    }
    if ((options.replacement === undefined) !== (options.removed === true)) {
      throw new Stop("replacement_or_removed_required");
    }
    if (options.replacement !== undefined) {
      const replacement = submission.assets.find(({ id }) =>
        id === options.replacement
      );
      if (!replacement) throw new Stop("replacement_missing");
      const checked = {
        ...entry,
        // A person compared it: the Admin app can have reduced its size.
        original: undefined,
        replacement: { id: replacement.id, url: replacement.url },
      };
      assertNewCopy(
        { ...manifest, entries: manifest.entries.filter((e) => e !== entry) },
        checked,
        checked.replacement,
      );
      await verifyReplacement(dependencies, workspace, checked);
      entry.replacement = checked.replacement;
    } else {
      delete entry.replacement;
    }
  } else {
    // Rejected or deleted: nothing of it can be published. A missing one is
    // confirmed by hand, because another project would answer the same.
    if (submission === null && !options.removed) {
      throw new Stop("submission_missing");
    }
    delete entry.replacement;
  }
  entry.state = "settled";
  await saveManifest(workspace, manifest);
  return progress(manifest);
}

/** Compares every closed entry with the server: the manifest proves nothing. */
export async function check(
  dependencies: Dependencies,
  workspace: string,
  options: { project: string },
) {
  const manifest = await loadManifest(workspace);
  checkTarget(manifest, options.project);
  let inconsistent = 0;
  for (const entry of manifest.entries) {
    if (isOpen(entry)) continue;
    const submission = await getSubmission(
      dependencies,
      manifest,
      entry.submission_id,
    );
    if (submission === null) {
      if (entry.state !== "settled" || entry.replacement) inconsistent++;
      continue;
    }
    // A rejected submission publishes nothing.
    if (submission.status === "rejected") continue;
    if (
      submission.assets.some(({ id }) => id === entry.asset_id) ||
      (entry.replacement && !hasReplacement(submission, entry))
    ) inconsistent++;
  }
  const summary = progress(manifest);
  return {
    accepted: summary.unresolved === 0 && inconsistent === 0,
    inconsistent,
    ...summary,
  };
}

const USAGE =
  `Usage: repair_submission_images.ts <command> <workspace> --project <ref>
  plan   --cloud <name> --export <associations.csv>
  run    [--limit <1-${MAX_BATCH}, default 3>] [--submission <id>] [--retry] [--execute]
  settle --submission <id> --asset <id> (--replacement <id> | --removed)
  check`;

/** Every argument must be known: a mistyped option never runs as another. */
export function parseArguments(args: string[], command: string) {
  const values: Record<string, string> = {};
  const flags = new Set<string>();
  const allowed: Record<string, [string[], string[]]> = {
    plan: [["project", "cloud", "export"], []],
    run: [["project", "limit", "submission"], ["execute", "retry"]],
    settle: [["project", "submission", "asset", "replacement"], ["removed"]],
    check: [["project"], []],
  };
  const [withValue, withoutValue] = allowed[command] ?? [[], []];
  for (let index = 0; index < args.length; index++) {
    const name = args[index].replace(/^--/, "");
    const value = args[index + 1];
    if (withoutValue.includes(name) && args[index] === `--${name}`) {
      flags.add(name);
    } else if (
      withValue.includes(name) && args[index] === `--${name}` && value &&
      !value.startsWith("--") && !(name in values)
    ) {
      values[name] = value;
      index++;
    } else throw new Stop("usage");
  }
  const id = (name: string) => {
    if (!(name in values)) return undefined;
    if (!/^[1-9]\d*$/.test(values[name])) throw new Stop("usage");
    return Number(values[name]);
  };
  if (!/^[a-z0-9]{20}$/.test(values.project ?? "")) throw new Stop("usage");
  return { values, flags, id };
}

export async function main(
  args: string[],
  dependencies: Dependencies,
): Promise<unknown> {
  const [command, workspace, ...rest] = args;
  if (!workspace?.startsWith("/")) throw new Stop("usage");
  const { values, flags, id } = parseArguments(rest, command);
  const { project } = values;
  return await withWorkspace(workspace, async () => {
    switch (command) {
      case "plan":
        if (!/^[\w-]+$/.test(values.cloud ?? "") || !values.export) {
          throw new Stop("usage");
        }
        return await plan(dependencies, workspace, {
          project,
          cloud: values.cloud,
          exportFile: values.export,
        });
      case "run":
        return await (flags.has("execute") ? execute : dryRun)(
          dependencies,
          workspace,
          {
            project,
            limit: id("limit") ?? 3,
            submission: id("submission"),
            retry: flags.has("retry"),
          },
        );
      case "settle": {
        const submission = id("submission");
        const asset = id("asset");
        if (!submission || !asset) throw new Stop("usage");
        return await settle(dependencies, workspace, {
          project,
          submission,
          asset,
          replacement: id("replacement"),
          removed: flags.has("removed"),
        });
      }
      case "check":
        return await check(dependencies, workspace, { project });
      default:
        throw new Stop("usage");
    }
  });
}

if (import.meta.main) {
  try {
    const result = await main(Deno.args, {
      fetch,
      inspect: exifTool,
      token: () => Deno.env.get("ADMIN_ACCESS_TOKEN"),
      apiKey: () => Deno.env.get("SUPABASE_PUBLISHABLE_KEY"),
      now: Date.now,
      log: console.error,
    }) as { accepted?: boolean; stopped?: string | null };
    console.log(JSON.stringify(result, null, 2));
    if (result.accepted === false || result.stopped) Deno.exit(1);
  } catch (error) {
    // The message of any other error can hold a private URL or path.
    const code = error instanceof Stop
      ? error.code
      : `unexpected ${error instanceof Error ? error.name : "error"}`;
    console.error(code === "usage" ? USAGE : `stopped: ${code}`);
    Deno.exit(1);
  }
}
