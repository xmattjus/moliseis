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
 * - done: both were confirmed on the submission. Nobody compared the pictures;
 * - accepted: a person saw that the new photo shows the original;
 * - contested: a person refused a closed repair. Only `settle` closes it again;
 * - removed: the photo was left out on purpose, with a recorded decision;
 * - rejected: the submission was rejected, so nothing of it is published.
 */
type State =
  | "planned"
  | "saved"
  | "uploaded"
  | "replacing"
  | "associated"
  | "verified"
  | "done"
  | "accepted"
  | "contested"
  | "removed"
  | "rejected";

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
    width?: number;
    height?: number;
    /** What a person must compare by eye. */
    look_at: string[];
  };
  receipt?: Receipt;
  replacement?: { id: number; url: string };
  /** Who decided to leave the photo out, and why. */
  removal?: string;
  /** Who decided to leave it out although its original cannot be saved, and why. */
  without_original?: string;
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

const VERSION = 2;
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

export async function sha256(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Atomic and flushed: after a crash the file is the old or the new one. */
export async function writeDurably(
  path: string,
  bytes: Uint8Array,
): Promise<void> {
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
export async function auditStored(
  dependencies: Pick<Dependencies, "fetch" | "inspect">,
  url: string,
) {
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

export function imageSize(
  record: Record<string, unknown>,
): [number, number] | null {
  const match = /^(\d+) (\d+)$/.exec(String(record["Composite:ImageSize"]));
  return match ? [Number(match[1]), Number(match[2])] : null;
}

// Repair of one photo --------------------------------------------------------

const fileName = (entry: Entry) => `${entry.submission_id}-${entry.asset_id}`;

/** Keeps the original file. It never replaces one with other content. */
async function storeOriginal(
  workspace: string,
  entry: Entry,
  bytes: Uint8Array,
  record: Record<string, unknown>,
): Promise<void> {
  const mime = String(record["File:MIMEType"]);
  if (!mime.startsWith("image/")) throw refuse("original_not_an_image");
  const hash = await sha256(bytes as Uint8Array<ArrayBuffer>);
  if (entry.original && entry.original.sha256 !== hash) {
    throw refuse("original_differs");
  }
  // The server applies the orientation to the pixels of the copy.
  const orientation = Number(record["IFD0:Orientation"] ?? 1);
  const size = imageSize(record);
  const [width, height] = (orientation >= 5 ? size?.reverse() : size) ?? [];
  const extension = EXTENSIONS[mime] ?? "bin";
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
  entry.original = { file, sha256: hash, width, height, look_at };
  delete entry.without_original;
}

async function saveOriginal(
  dependencies: Dependencies,
  workspace: string,
  entry: Entry,
): Promise<void> {
  const { status, bytes, record } = await auditStored(dependencies, entry.url);
  if (status === "error") throw refuse("download_failed");
  if (!bytes || !record) throw refuse("original_unavailable");
  // Before any refusal: a repair by hand needs the file too.
  await storeOriginal(workspace, entry, bytes, record);
  if (status === "clean" && !isUploadName(entry.url)) {
    throw refuse("original_already_clean");
  }
  if (
    entry.original!.width === undefined || entry.original!.file.endsWith(".bin")
  ) throw refuse("unsupported_format");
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

const isSaved = (workspace: string, entry: Entry) =>
  readOriginal(workspace, entry).then(() => true, () => false);

export function sameSize(
  entry: {
    original?: Pick<
      NonNullable<Entry["original"]>,
      "file" | "width" | "height"
    >;
  },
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

/**
 * Uploads the saved original under a name that only this repair uses. The name
 * of its bytes is shared with the apps, whose digest nobody verifies: it can
 * hold another picture, or make the server answer with another photo.
 */
async function uploadOriginal(
  dependencies: Dependencies,
  workspace: string,
  manifest: Manifest,
  entry: Entry,
): Promise<void> {
  const bytes = await readOriginal(workspace, entry);
  const name = await sha256(encode(
    `repair/${entry.submission_id}/${entry.asset_id}/${entry.original!.sha256}`,
  ));
  const prepared = await invoke(
    dependencies,
    manifest,
    "prepare-cloudinary-upload",
    { content_sha256: name, max_width: null, max_height: null },
  );
  if (prepared.status !== 200) throw refuse("upload_not_prepared");

  let uploaded: Record<string, unknown>;
  // A duplicate is the upload of an earlier run, whose answer was lost.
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
    // The upload is never overwritten, so repeating is safe.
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
      `content_submissions/${name}`
  ) throw refuse("upload_not_recognized");
  if (!sameSize(entry, width, height)) throw refuse("size_changed");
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

/**
 * The new photo must be another row, not used by another repair. An answer with
 * a known row says nothing about its picture: it is not proof of a duplicate.
 */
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
  ) throw refuse("photo_not_new");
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
    return await advance("rejected");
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
    // At the limit the refusal comes after the copy, so it proves that the
    // photo can be copied before the original is deleted.
    added = await add();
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
      // It can be days since it was saved, and this is its last other copy.
      await readOriginal(workspace, entry);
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

/** Promotion refuses these names, even when the image is clean. */
const isUploadName = (url: string) =>
  URL.canParse(url) &&
  /\/content_submissions\/[^/]+$/.test(originalUrl(url) ?? "");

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
    to_compare: entries.filter(({ state }) => state === "done").length,
    by_state: countBy(entries.map(({ state }) => state)),
    problems: countBy(entries.flatMap(({ problem }) => problem ?? [])),
  };
}
const isOpen = ({ state }: Entry) =>
  !["done", "accepted", "removed", "rejected"].includes(state);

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
    if (
      status === "out_of_scope" ||
      (status === "clean" && !isUploadName(row.url))
    ) return [];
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
  // A contested repair is for a person: the same steps gave the wrong picture.
  const open = manifest.entries.filter((entry) =>
    isOpen(entry) && entry.state !== "contested"
  );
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

/** What `execute` would do to a photo, if its submission does not change. */
function nextAction(
  manifest: Manifest,
  entry: Entry,
  submission: Submission | null,
): string {
  if (submission?.status !== "pending") return "submission_not_pending";
  const original = hasOriginal(submission, entry);
  switch (entry.state) {
    case "replacing":
      return original ? "delete_then_add" : "add_missing_photo";
    case "associated":
    case "verified":
      return original ? "verify_then_delete" : "confirm";
  }
  if (!original) return "original_missing";
  if (!isResolvable(entry.url, manifest.cloud)) return "unsupported_reference";
  if (submission.assets.length < MAX_PHOTOS) return "add_then_delete";
  // At the limit, one of the photos can be the copy of a lost answer.
  return entry.state === "uploaded" &&
      submission.assets.some(({ id }) => !entry.known_ids.includes(id))
    ? "undetermined"
    : "delete_then_add";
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
    actions.push(nextAction(manifest, entry, submission));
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

type Target = { project: string; submission: number; asset: number };

async function findEntry(workspace: string, options: Target) {
  const manifest = await loadManifest(workspace);
  checkTarget(manifest, options.project);
  const entry = manifest.entries.find((candidate) =>
    candidate.submission_id === options.submission &&
    candidate.asset_id === options.asset
  );
  if (!entry) throw new Stop("entry_not_found");
  return { manifest, entry };
}

/** Saves the original of a repair by hand: downloaded, or from a local file. */
export async function save(
  dependencies: Dependencies,
  workspace: string,
  options: Target & { file?: string },
) {
  const { manifest, entry } = await findEntry(workspace, options);
  if (options.file !== undefined) {
    const bytes = await Deno.readFile(options.file);
    await storeOriginal(
      workspace,
      entry,
      bytes,
      await dependencies.inspect(bytes),
    );
  } else if (!await isSaved(workspace, entry)) {
    const { bytes, record } = await auditStored(dependencies, entry.url);
    if (!bytes || !record) throw new Stop("original_unavailable");
    await storeOriginal(workspace, entry, bytes, record);
  }
  await saveManifest(workspace, manifest);
  return progress(manifest);
}

/**
 * Closes an entry that a person repaired, only if the server agrees and the
 * original is saved for the comparison and the review of its usage conditions.
 */
export async function settle(
  dependencies: Dependencies,
  workspace: string,
  options: Target & {
    replacement?: number;
    removed?: string;
    withoutOriginal?: string;
  },
) {
  const { manifest, entry } = await findEntry(workspace, options);
  if (!isOpen(entry)) throw new Stop("entry_not_open");
  const submission = await getSubmission(
    dependencies,
    manifest,
    entry.submission_id,
  );
  if (submission?.status === "accepted") throw new Stop("submission_accepted");
  if (submission?.status === "rejected") {
    delete entry.replacement;
    entry.state = "rejected";
  } else {
    if (
      (options.replacement === undefined) === (options.removed === undefined)
    ) {
      throw new Stop("replacement_or_removed_required");
    }
    if (options.withoutOriginal !== undefined) {
      if (await isSaved(workspace, entry)) throw new Stop("original_is_saved");
      // The decision is about the publication, not about what the copy shows.
      if (options.replacement !== undefined) {
        throw new Stop("original_needed_to_compare");
      }
      entry.without_original = options.withoutOriginal;
    } else if (
      options.replacement !== undefined || entry.without_original === undefined
    ) {
      if (!entry.original) throw new Stop("original_not_saved");
      await readOriginal(workspace, entry);
    }
    // A missing one is confirmed as removed, because another project would
    // answer the same.
    if (submission === null && options.removed === undefined) {
      throw new Stop("submission_missing");
    }
    if (submission && hasOriginal(submission, entry)) {
      throw new Stop("original_still_present");
    }
    // An earlier copy can stay only if it is the one that closes the entry,
    // and never after a person refused it.
    if (
      submission?.assets.some(({ id }) => id === entry.replacement?.id) &&
      (entry.state === "contested" ||
        options.replacement !== entry.replacement?.id)
    ) throw new Stop("earlier_copy_still_present");
    if (options.replacement !== undefined) {
      const replacement = submission!.assets.find(({ id }) =>
        id === options.replacement
      );
      if (!replacement) throw new Stop("replacement_missing");
      const checked = {
        ...entry,
        // A person compares it: the Admin app can have reduced its size.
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
      entry.state = "done";
    } else {
      delete entry.replacement;
      entry.removal = options.removed;
      entry.state = "removed";
    }
  }
  entry.problem = null;
  await saveManifest(workspace, manifest);
  return progress(manifest);
}

/** Reopens a closed repair whose result a person refuses. */
export async function contest(workspace: string, options: Target) {
  const { manifest, entry } = await findEntry(workspace, options);
  if (isOpen(entry) || entry.state === "rejected") {
    throw new Stop("entry_not_closed");
  }
  entry.state = "contested";
  delete entry.removal;
  await saveManifest(workspace, manifest);
  return progress(manifest);
}

/**
 * Records that a person compared every copy still to compare with its original.
 * They must be the pairs of the list that the person used, not only as many: a
 * copy replaced meanwhile is another pair.
 */
export async function accept(
  workspace: string,
  options: { project: string; count: number; compared: string },
) {
  const manifest = await loadManifest(workspace);
  checkTarget(manifest, options.project);
  const compared = manifest.entries.filter(({ state }) => state === "done");
  if (compared.length !== options.count) throw new Stop("count_mismatch");
  const list = await Deno.readTextFile(options.compared);
  // Submission, photo, state, problem, what to look at, new photo.
  const listed = list.split("\n").map((line) => line.split("\t"))
    .filter(([, , state]) => state === "done")
    .map(([submission, asset, , , , copy]) => `${submission}/${asset}/${copy}`);
  const pairs = compared.map((entry) =>
    `${entry.submission_id}/${entry.asset_id}/${entry.replacement?.id}`
  );
  if (listed.sort().join() !== pairs.sort().join()) {
    throw new Stop("pairs_mismatch");
  }
  for (const entry of compared) {
    await readOriginal(workspace, entry);
    entry.state = "accepted";
  }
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
  const originals = { saved: 0, without_original: 0, missing: 0 };
  for (const entry of manifest.entries) {
    if (isOpen(entry)) continue;
    const submission = await getSubmission(
      dependencies,
      manifest,
      entry.submission_id,
    );
    if (entry.state === "rejected") {
      if (submission && submission.status !== "rejected") inconsistent++;
      continue;
    }
    // The review of the usage conditions needs each file. Only a photo left out
    // can go without: a copy was compared with it.
    if (entry.state === "removed" && entry.without_original !== undefined) {
      originals.without_original++;
    } else if (await isSaved(workspace, entry)) originals.saved++;
    else originals.missing++;
    // A rejected submission publishes nothing.
    if (submission?.status === "rejected") continue;
    if (
      submission === null
        ? entry.state !== "removed"
        : submission.assets.some(({ id }) => id === entry.asset_id) ||
          (entry.state !== "removed" && !hasReplacement(submission, entry))
    ) inconsistent++;
  }
  const summary = progress(manifest);
  return {
    accepted: summary.unresolved === 0 && summary.to_compare === 0 &&
      inconsistent === 0 && originals.missing === 0,
    inconsistent,
    originals,
    ...summary,
  };
}

const USAGE =
  `Usage: repair_submission_images.ts <command> <workspace> --project <ref>
  plan   --cloud <name> --export <associations.csv>
  run    [--limit <1-${MAX_BATCH}, default 3>] [--submission <id>] [--retry] [--execute]
  accept --compared <open-entries.tsv> --count <pairs that a person compared>
  contest --submission <id> --asset <id>
  save   --submission <id> --asset <id> [--file <original>]
  settle --submission <id> --asset <id>
         (--replacement <id> | --removed <decision> [--without-original <decision>])
  check`;

/** Every argument must be known: a mistyped option never runs as another. */
export function parseArguments(args: string[], command: string) {
  const values: Record<string, string> = {};
  const flags = new Set<string>();
  const allowed: Record<string, [string[], string[]]> = {
    plan: [["project", "cloud", "export"], []],
    run: [["project", "limit", "submission"], ["execute", "retry"]],
    accept: [["project", "count", "compared"], []],
    contest: [["project", "submission", "asset"], []],
    save: [["project", "submission", "asset", "file"], []],
    settle: [[
      "project",
      "submission",
      "asset",
      "replacement",
      "removed",
      "without-original",
    ], []],
    check: [["project"], []],
  };
  const [withValue, withoutValue] = allowed[command] ?? [[], []];
  for (let index = 0; index < args.length; index++) {
    const name = args[index].replace(/^--/, "");
    const value = args[index + 1]?.trim();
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
      case "accept": {
        const count = id("count");
        if (!count || !values.compared) throw new Stop("usage");
        return await accept(workspace, {
          project,
          count,
          compared: values.compared,
        });
      }
      case "contest":
      case "save":
      case "settle": {
        const submission = id("submission");
        const asset = id("asset");
        if (!submission || !asset) throw new Stop("usage");
        const target = { project, submission, asset };
        if (command === "contest") return await contest(workspace, target);
        if (command === "save") {
          return await save(dependencies, workspace, {
            ...target,
            file: values.file,
          });
        }
        return await settle(dependencies, workspace, {
          ...target,
          replacement: id("replacement"),
          removed: values.removed,
          withoutOriginal: values["without-original"],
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
