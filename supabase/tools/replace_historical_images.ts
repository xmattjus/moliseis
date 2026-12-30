// Operator tool of the change replace-historical-images: copies each historical
// image without its metadata, moves the rows to the copy, then destroys the
// original. historical_image_replacement_runbook.md says how to run it. It prints
// counts, codes and times only; every detail stays in two private folders.
import { createHash } from "node:crypto";
import type { Sql, TransactionSql } from "npm:postgres@3.4.5";

import {
  attemptCloudinaryDestroy,
  CloudinaryAdminError,
  type CloudinaryAllowance,
  type CloudinaryConfig,
  type CloudinaryDestroyOutcome,
  type CloudinaryImageCopy,
  type CloudinaryImageDetails,
  type CloudinaryStoredImage,
  CloudinaryUploadError,
  copyVerifiedOriginal,
  listAllCloudinaryImages,
  lookupCloudinaryImages,
  readCloudinaryImageDetails,
  readCloudinaryUsage,
} from "../functions/_shared/cloudinary.ts";
import {
  auditUrls,
  checkRetiredUrlEverywhere,
  checkReusedUploadUrls,
  DELIVERY_NETWORKS,
  exifTool,
  isThirdParty,
  originalUrl,
  type RetiredUrlCheck,
  summarize,
  unknownNetwork,
} from "./audit_image_metadata.ts";
import { compactProfile } from "./audit_image_metadata_fixtures.ts";
import {
  auditStored,
  imageSize,
  sameSize,
  sha256,
  Stop,
  withWorkspace,
  writeDurably,
} from "./repair_submission_images.ts";

// State ----------------------------------------------------------------------

type Table = "media" | "submissions_assets";

/** One row as the database has it now. */
export type CurrentRow = {
  table: Table;
  id: number;
  /** For example `place:1`, `event:2` or `submission:3`. */
  parent: string;
  url: string;
  width: number;
  height: number;
  mime_type: string | null;
  deleted: boolean;
  /** What the functions of the database read in the URL. */
  managed: string | null;
  ambiguous: boolean;
};

/** Everything that can name an image, read by one statement. */
export type Snapshot = {
  totals: { media: number; submissions_assets: number; urls: number };
  rows: CurrentRow[];
  submissions: { id: number; status: string; target: string | null }[];
  /** The names of external_event_image_uploads. */
  imports: string[];
  /** Other text that can hold a Cloudinary URL. */
  texts: string[];
};

export type CleanupWindow = {
  open: boolean;
  /** A bounded reason, safe to print. */
  reason: string;
  next_start: string | null;
};

export type Replacement = {
  key: string;
  /** The image that the rows must still name: the original, or a wrong copy. */
  expected: string;
  /** A correction reaches every row of a copy, whatever its parent is now. */
  correction: boolean;
  rows: { table: Table; id: number; parent: string; url: string }[];
  copy: Pick<CloudinaryImageCopy, "url" | "width" | "height"> & {
    created_at: string;
  };
  cloud: string;
};

export type Store = {
  snapshot: () => Promise<Snapshot>;
  cleanupWindow: () => Promise<CleanupWindow>;
  /** `replaced`, or why nothing was written. Throws when nobody knows. */
  replace: (request: Replacement) => Promise<string>;
};

type PlannedRow = {
  table: Table;
  id: number;
  parent: string;
  url: string;
  width: number;
  height: number;
  mime_type: string | null;
  deleted: boolean;
  new_url: string | null;
  /** Somebody else took it away, or it does not name the image any more. */
  removed: boolean;
};

/**
 * - made: its answer is recorded, no check has passed;
 * - checked: it can replace the image once a person accepts it, if one must;
 * - refused: a check or a person refused it;
 * - abandoned: too old, or made without the person that it turned out to need.
 */
type Copy = {
  url: string;
  width: number;
  height: number;
  created_at: string;
  state: "made" | "checked" | "refused" | "abandoned";
  file: string | null;
  sha256: string | null;
  /** Why a person must compare it. Empty: nobody must. */
  look_at: string[];
  accepted: boolean;
};

type Holder = {
  entry: number;
  /** `submission:<id>`, or `catalogue` for media that no submission explains. */
  key: string;
  status: string | null;
  rows: PlannedRow[];
  copies: Copy[];
  /** An automatic comparison already asked for a person. */
  needs_person: boolean;
  /** Why the last copy was refused. Only `--entry` tries again. */
  problem: string | null;
};

type RetiredUrl = {
  url: string;
  /** Stored in a row or derived, so somebody can have requested it. */
  delivered: boolean;
  /** The status before the destroy; null when nobody asked or answered. */
  served_before: number | null;
  asked_before: boolean;
  closed: { as: "unavailable" | "reused"; at: string } | null;
  statuses: (number | null)[];
};

type Original = {
  asset_id: string;
  public_id: string;
  version: number;
  format: string;
  etag: string;
  created_at: string;
  original: { file: string; sha256: string; width?: number; height?: number };
  audit: string;
  look_at: string[];
  /** Why its rows and its image must stay. `text` and `import` can go away. */
  blocked: string[];
  evidence: {
    fields: Record<string, unknown>;
    tags: string[];
    context: Record<string, string>;
    fbmd: boolean;
  } | null;
  holders: Holder[];
  urls: RetiredUrl[];
  pilot: boolean;
  /** Every point of the gate held, except that its name can hold another image. */
  gate_held: boolean;
  destroys: { at: string; outcome: CloudinaryDestroyOutcome | null }[];
  gone_at: string | null;
  /** The entry whose wrong copy this is. It has the file of the original. */
  superseded: number | null;
};

export type Manifest = {
  plan_id: string;
  /** Every write advances it, so the newer of the two folders is known. */
  counter: number;
  project: string;
  cloud: string;
  planned_at: string;
  originals: Original[];
  hotlinks: string[];
  /** Delivery networks that answered and that this tool cannot ask. */
  unknown_networks: string[];
  pilot_closed_at: string | null;
};

export type Comparison = {
  frames: [number, number];
  same_size: boolean;
  /** The largest mean difference of a channel, of 255. */
  difference: number;
  same_transparency: boolean;
};
type Picture = { path: string; format: string };

export type Dependencies = {
  config: CloudinaryConfig;
  store: Store;
  fetch: typeof fetch;
  inspect: (bytes: Uint8Array) => Promise<Record<string, unknown>>;
  compare: (original: Picture, copy: Picture) => Promise<Comparison>;
  now: () => number;
  sleep: (milliseconds: number) => Promise<void>;
};

const VERSION = 1;
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
/** The database accepts a copy for one hour: this leaves time to commit. */
const COPY_USABLE_MS = 55 * MINUTE;
const GROUP_FOR_A_PERSON = 5;
const DESTROY_BATCH = 20;
/** Admin API calls that are left to the app and to everybody else. */
const RESERVE = 200;
const PARALLEL_DOWNLOADS = 4;
const COLOUR_LIMIT = 4;
const MAX_BYTES = 10 * 1024 * 1024;
const MAX_PIXELS = 25_000_000;
const MAX_FRAME_PIXELS = 50_000_000;
const LOOKUP_WAITS_MS = [30_000, 90_000, 180_000];
const URL_WAITS_MS = [15_000, 30_000, MINUTE, 2 * MINUTE, 5 * MINUTE];

const UPLOAD_NAME = /^content_submissions\/[0-9a-f]{64}$/;
const isUpload = (name: string) => name.startsWith("content_submissions/");
const SIGNED = /\/s--[\w-]+--\//;
const EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "image/gif": "gif",
};

const deliveryUrl = (
  cloud: string,
  name: string,
  version?: number,
  extension?: string,
) =>
  `https://res.cloudinary.com/${cloud}/image/upload/${
    version === undefined ? "" : `v${version}/`
  }${name.split("/").map(encodeURIComponent).join("/")}${
    extension === undefined ? "" : `.${extension}`
  }`;

const rowKey = ({ table, id }: { table: Table; id: number }) =>
  `${table}:${id}`;

async function inParallel<T, R>(
  items: T[],
  action: (item: T) => Promise<R>,
): Promise<R[]> {
  const results: R[] = new Array(items.length);
  const failures: unknown[] = [];
  let next = 0;
  const worker = async () => {
    while (next < items.length && failures.length === 0) {
      const index = next++;
      try {
        results[index] = await action(items[index]);
      } catch (error) {
        failures.push(error);
      }
    }
  };
  // Those that started end first: their answers can still name a network.
  await Promise.all(Array.from({ length: PARALLEL_DOWNLOADS }, worker));
  if (failures.length > 0) throw failures[0];
  return results;
}

const count = (values: string[]) => {
  const counts: Record<string, number> = {};
  for (const value of values.sort()) counts[value] = (counts[value] ?? 0) + 1;
  return counts;
};

// Private folders ------------------------------------------------------------

const encode = (value: string) => new TextEncoder().encode(value);
const pretty = (value: unknown) => encode(JSON.stringify(value, null, 2));

/** Null when there is none. A damaged one is never treated as missing. */
async function readManifest(folder: string): Promise<Manifest | null> {
  let text: string;
  try {
    text = await Deno.readTextFile(`${folder}/manifest.json`);
  } catch (error) {
    if (error instanceof Deno.errors.NotFound) return null;
    throw new Stop("manifest_unreadable");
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

async function writeManifest(folder: string, body: Manifest): Promise<void> {
  await writeDurably(
    `${folder}/manifest.json`,
    pretty({
      version: VERSION,
      sha256: await sha256(encode(JSON.stringify(body))),
      body,
    }),
  );
}

/**
 * What change 3 and a restore of the database need after the disposal. It has
 * no picture, position, device or capture time, and proves no permission.
 */
export function provenance(manifest: Manifest) {
  return {
    plan_id: manifest.plan_id,
    cloud: manifest.cloud,
    originals: manifest.originals.map((original) => ({
      name: original.public_id,
      asset_id: original.asset_id,
      // Before the closure, an image that still exists keeps its rows.
      destroy_requested: original.destroys.length > 0,
      ...original.evidence,
      holders: original.holders.map(({ key, rows, copies }) => ({
        holder: key,
        rows,
        // A backup can also bring back a copy that was corrected.
        wrong_copies: copies.filter(({ state }) => state === "refused")
          .map(({ url }) => url),
      })),
    })),
  };
}

type Folders = [string, string];

async function writeProvenance(
  folder: string,
  manifest: Manifest,
): Promise<void> {
  const path = `${folder}/provenance.json`;
  const extract = pretty(provenance(manifest));
  const old = await Deno.readTextFile(path).catch(() => null);
  if (old !== new TextDecoder().decode(extract)) {
    await writeDurably(path, extract);
  }
}

async function writeBoth(
  folders: Folders,
  file: string,
  bytes: Uint8Array,
): Promise<void> {
  for (const folder of folders) {
    const path = `${folder}/${file}`;
    await Deno.mkdir(path.slice(0, path.lastIndexOf("/")), {
      recursive: true,
      mode: 0o700,
    });
    await writeDurably(path, bytes);
  }
}

/** Every durable write: one folder, then the other, never both at once. */
async function save(folders: Folders, manifest: Manifest): Promise<void> {
  manifest.counter++;
  for (const folder of folders) {
    await writeManifest(folder, manifest);
    await writeProvenance(folder, manifest);
  }
}

/** A saved file, only if it is still the one that was recorded. */
async function readSaved(
  folder: string,
  saved: { file: string | null; sha256: string | null },
): Promise<Uint8Array<ArrayBuffer> | null> {
  try {
    const bytes = await Deno.readFile(`${folder}/${saved.file}`);
    return await sha256(bytes) === saved.sha256 ? bytes : null;
  } catch {
    return null;
  }
}

/**
 * The state of both folders. A difference of one write is a crash between the
 * two. Only `plan` restores a folder that was lost, and nothing accepts any
 * other difference: nobody knows then what was already done.
 */
async function openManifest(
  folders: Folders,
  target: { project: string; cloud: string },
  restore: boolean,
): Promise<Manifest | null> {
  const found = [
    await readManifest(folders[0]),
    await readManifest(folders[1]),
  ];
  const [first, second] = found;
  if (!first && !second) {
    if (!restore) throw new Stop("manifest_missing");
    // Files of another plan can be the only ones left: never write over them.
    for (const folder of folders) {
      for await (const { name } of Deno.readDir(folder)) {
        if (["originals", "copies", "provenance.json"].includes(name)) {
          throw new Stop("folders_not_empty");
        }
      }
    }
    return null;
  }
  if ((!first || !second) && !restore) throw new Stop("folder_incomplete");
  if (first && second) {
    const distance = Math.abs(first.counter - second.counter);
    if (
      first.plan_id !== second.plan_id || distance > 1 ||
      (distance === 0 && JSON.stringify(first) !== JSON.stringify(second))
    ) throw new Stop("folders_differ");
  }
  const manifest = (first?.counter ?? -1) >= (second?.counter ?? -1)
    ? first!
    : second!;
  if (manifest.project !== target.project || manifest.cloud !== target.cloud) {
    throw new Stop("wrong_target");
  }
  for (const [index, folder] of folders.entries()) {
    if (found[index]) continue;
    // The wrong folder: its files can be the only ones of another plan.
    const extract = await Deno.readTextFile(`${folder}/provenance.json`)
      .catch(() => null);
    if (extract !== null && !extract.includes(manifest.plan_id)) {
      throw new Stop("folders_differ");
    }
    for (const { original } of manifest.originals) {
      const exists = await Deno.stat(`${folder}/${original.file}`)
        .then(() => true, () => false);
      if (exists && !await readSaved(folder, original)) {
        throw new Stop("folders_differ");
      }
    }
  }
  const lost = new Set<Original>();
  if (restore) {
    for (const each of manifest.originals) {
      const { original } = each;
      const copies = [
        await readSaved(folders[0], original),
        await readSaved(folders[1], original),
      ];
      const intact = copies[0] ?? copies[1];
      if (!intact) lost.add(each);
      else if (copies.includes(null)) {
        await writeBoth(folders, original.file, intact);
      }
    }
  }
  for (const [index, folder] of folders.entries()) {
    if (found[index]?.counter !== manifest.counter) {
      await writeManifest(folder, manifest);
    }
    await writeProvenance(folder, manifest);
  }
  if (restore) {
    // Only now: the folders have the same content until the next whole save.
    for (const each of manifest.originals) {
      each.blocked = each.blocked.filter((reason) => reason !== "saved_file");
      if (lost.has(each)) each.blocked.push("saved_file");
    }
  }
  manifest.unknown_networks = manifest.unknown_networks.filter((name) =>
    !DELIVERY_NETWORKS.some(({ metric }) => metric.test(name))
  );
  return manifest;
}

/** Both folders, locked together, so that two commands never share one. */
async function withFolders<T>(
  folders: Folders,
  action: () => Promise<T>,
): Promise<T> {
  let resolved: string[];
  try {
    resolved = await Promise.all(
      folders.map((folder) => Deno.realPath(folder)),
    );
  } catch {
    throw new Stop("workspace_missing");
  }
  const [first, second] = resolved.map((folder) => `${folder}/`);
  if (first.startsWith(second) || second.startsWith(first)) {
    throw new Stop("folders_not_separate");
  }
  return await withWorkspace(
    folders[0],
    () => withWorkspace(folders[1], action),
  );
}

// References -----------------------------------------------------------------

export type Reference = CurrentRow & {
  name: string;
  version: number | null;
  holder: string;
};

/**
 * Every Cloudinary image that the rows name, and the hotlinks. A URL that does
 * not tell its image for certain stops everything.
 */
export function resolveReferences(
  snapshot: Snapshot,
  cloud: string,
): { references: Reference[]; hotlinks: string[] } {
  const { totals, rows, submissions } = snapshot;
  const inTable = (table: Table) =>
    new Set(rows.filter((row) => row.table === table).map(({ id }) => id)).size;
  if (
    inTable("media") !== totals.media ||
    inTable("submissions_assets") !== totals.submissions_assets ||
    rows.length !== totals.media + totals.submissions_assets ||
    new Set(rows.map(({ url }) => url)).size !== totals.urls
  ) throw new Stop("counts_differ");
  const promoted = new Map(
    submissions.flatMap(({ id, target }) =>
      target === null ? [] : [[target, `submission:${id}`]]
    ),
  );
  const references: Reference[] = [];
  const hotlinks: string[] = [];
  for (const row of rows) {
    if (row.ambiguous || !URL.canParse(row.url)) {
      throw new Stop("reference_ambiguous");
    }
    if (isThirdParty(row.url)) {
      hotlinks.push(row.url);
      continue;
    }
    const resolved = originalUrl(row.url);
    if (resolved === null) throw new Stop("reference_ambiguous");
    const [, owner, , , ...path] = new URL(resolved).pathname.split("/").map(
      decodeURIComponent,
    );
    if (owner !== cloud) throw new Stop("reference_to_another_account");
    const version = /^v(\d+)$/.exec(path[0])?.[1];
    const name = path.slice(version === undefined ? 0 : 1).join("/");
    if (row.managed !== null && row.managed !== name) {
      throw new Stop("reference_ambiguous");
    }
    references.push({
      ...row,
      name,
      version: version === undefined ? null : Number(version),
      holder: row.table === "submissions_assets"
        ? row.parent
        : promoted.get(row.parent) ?? "catalogue",
    });
  }
  return { references, hotlinks };
}

/** Whether text outside the image columns names this image of Cloudinary. */
export function isNamedInText(texts: string[], name: string): boolean {
  const plain = (text: string) => {
    // A URL in JSON inside a text can have its slashes escaped, in two ways.
    let value = text.replace(
      /\\+u([0-9a-f]{4})/gi,
      (_, code) => String.fromCharCode(parseInt(code, 16)),
    ).replaceAll("\\", "");
    for (let previous = ""; previous !== value;) {
      previous = value;
      value = value.replace(/(?:%[0-9a-f]{2})+/gi, (escaped) => {
        try {
          return decodeURIComponent(escaped);
        } catch {
          return escaped;
        }
      });
    }
    return value.normalize("NFC").toLowerCase();
  };
  const wanted = plain(name);
  return texts.some((text) => {
    const value = plain(text);
    return value.includes("cloudinary") && value.includes(wanted);
  });
}

const isImported = (snapshot: Snapshot, name: string) =>
  snapshot.imports.some((id) => id.toLowerCase() === name.toLowerCase());

/** Why a replacement must write nothing, from the rows under its locks. */
export function replacementRefusal(
  request: Replacement,
  snapshot: Snapshot,
): string | null {
  const { references } = resolveReferences(snapshot, request.cloud);
  const describe = ({ table, id, parent, url }: Replacement["rows"][number]) =>
    JSON.stringify([table, id, parent, url]);
  const current = references.filter(({ name, holder }) =>
    name === request.expected && (request.correction || holder === request.key)
  );
  if (
    request.rows.length === 0 ||
    current.map(describe).sort().join() !==
      request.rows.map(describe).sort().join() ||
    isNamedInText(snapshot.texts, request.expected) ||
    isImported(snapshot, request.expected)
  ) return "references_changed";
  if (!/\/submissions\/[0-9a-f-]{36}\.webp$/.test(request.copy.url)) {
    return "copy_name_refused";
  }
  if (snapshot.rows.some(({ url }) => url === request.copy.url)) {
    return "copy_already_used";
  }
  return null;
}

// Database -------------------------------------------------------------------

/** One statement, so that every count and row is of the same moment. */
export async function readSnapshot(
  sql: Sql | TransactionSql,
): Promise<Snapshot> {
  const [{ snapshot }] = await sql<{ snapshot: Snapshot }[]>`
    with rows as (
      select 'media' as "table", id,
        coalesce('place:' || place_id, 'event:' || event_id) as parent,
        url, width, height, null as mime_type, deleted_at is not null as deleted
      from public.media
      union all
      select 'submissions_assets', id, 'submission:' || content_submission_id,
        url, width, height, mime_type, false
      from public.submissions_assets
    ), texts as (
      select to_jsonb(value)::text as text from public.places as value
      union all
      select to_jsonb(value)::text from public.events as value
      union all
      select to_jsonb(value)::text from public.cities as value
      union all
      select to_jsonb(value)::text from public.content_submissions as value
      union all
      select to_jsonb(value)::text from public.external_event_records as value
      union all
      select (to_jsonb(value) - 'url')::text from public.media as value
    )
    select jsonb_build_object(
      'totals', jsonb_build_object(
        'media', (select count(*) from public.media),
        'submissions_assets', (select count(*) from public.submissions_assets),
        'urls', (select count(distinct url) from rows)
      ),
      'rows', (
        select coalesce(jsonb_agg(
          to_jsonb(rows) || jsonb_build_object(
            'managed', public.managed_image_public_id(url),
            'ambiguous', public.is_ambiguous_managed_image_url(url)
          ) order by "table", id
        ), '[]') from rows
      ),
      'submissions', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'id', id,
          'status', status,
          'target', coalesce(
            'place:' || promoted_place_id, 'event:' || promoted_event_id
          )
        ) order by id), '[]') from public.content_submissions
      ),
      'imports', (
        select coalesce(jsonb_agg(public_id), '[]')
        from public.external_event_image_uploads
      ),
      'texts', (
        select coalesce(jsonb_agg(text), '[]') from texts
        where text ~* 'cloudinary|%[0-9a-f]{2}|\\\\u[0-9a-f]{4}'
      )
    ) as snapshot
  `;
  return snapshot;
}

/**
 * Whether the scheduled cleanup leaves room for a replacement or a destroy. The
 * runbook has the same statement, and a test keeps the two equal.
 */
export const CLEANUP_WINDOW_SQL = `with job as (
  select active,
    regexp_match(schedule, '^([0-9]{1,2}) ([0-9]{1,2}) \\* \\* \\*$')::int[] as at,
    coalesce(current_setting('cron.timezone', true), 'GMT') in ('GMT', 'UTC') as utc
  from cron.job where jobname = 'cleanup-submission-images'
), today as (
  select active and utc and at is not null as daily,
    (date_trunc('day', now() at time zone 'UTC')
      + make_interval(hours => at[2], mins => at[1])) at time zone 'UTC' as start
  from job
), schedule as (
  select daily,
    case when start <= now() then start else start - interval '1 day' end as last_start,
    case when start <= now() then start + interval '1 day' else start end as next_start
  from today
), last_run as (
  select id, started_at, complete and ended_at is not null as ended
  from public.submission_image_cleanup_runs
  where mode = 'scheduled' and not dry_run
  order by id desc limit 1
), verdict as (
  select schedule.next_start,
    case
      when schedule.daily is not true then 'job_not_active'
      when last_run.ended is not true or last_run.started_at < schedule.last_start
        then 'last_run_not_complete'
      when exists (
        select 1 from public.submission_image_cleanup_runs as run
        where run.id <> last_run.id and run.started_at > now() - interval '10 minutes'
      ) then 'other_run_recent'
      when schedule.next_start < now() + interval '30 minutes' then 'next_start_close'
      else 'open'
    end as reason
  from (select 1) as always
  left join schedule on true
  left join last_run on true
)
select reason = 'open' as open, reason, next_start from verdict`;

/** Rolls a transaction back for a known reason. */
class Refusal extends Error {
  constructor(readonly code: string) {
    super(code);
  }
}

export function createStore(sql: Sql): Store {
  return {
    snapshot: () => readSnapshot(sql),
    cleanupWindow: async () => {
      const [window] = await sql.unsafe<
        { open: boolean; reason: string; next_start: Date | null }[]
      >(CLEANUP_WINDOW_SQL);
      return {
        open: window.open,
        reason: window.reason,
        next_start: window.next_start?.toISOString() ?? null,
      };
    },
    replace: async (request) => {
      const ids = (table: Table) =>
        request.rows.filter((row) => row.table === table).map(({ id }) => id)
          .sort((a, b) => a - b);
      const { url, width, height, created_at } = request.copy;
      try {
        await sql.begin("isolation level read committed", async (tx) => {
          await tx`set local lock_timeout = '10s'`;
          await tx`set local statement_timeout = '30s'`;
          // The lock of promotion and of every asset function comes first.
          const submission = /^submission:(\d+)$/.exec(request.key)?.[1];
          if (submission !== undefined) {
            const locked = await tx`
              select 1 from public.content_submissions
              where id = ${submission} for update
            `;
            if (locked.length !== 1) throw new Refusal("references_changed");
          }
          await tx`
            select 1 from public.submissions_assets
            where id = any(${ids("submissions_assets")}::bigint[])
            order by id for update
          `;
          await tx`
            select 1 from public.media
            where id = any(${ids("media")}::bigint[])
            order by id for update
          `;
          // A new statement, so it sees what others committed before the locks.
          const refusal = replacementRefusal(request, await readSnapshot(tx));
          if (refusal !== null) throw new Refusal(refusal);
          const assets = await tx`
            update public.submissions_assets set
              source_receipt = case
                when source_receipt is null and
                  public.managed_image_public_id(url) like 'content\\_submissions/%'
                then jsonb_build_object(
                  'url', url, 'width', width, 'height', height,
                  'mime_type', mime_type, 'duration_seconds', duration_seconds
                )
                else source_receipt
              end,
              url = ${url}, width = ${width}, height = ${height},
              mime_type = 'image/webp'
            where id = any(${ids("submissions_assets")}::bigint[])
          `;
          const media = await tx`
            update public.media
            set url = ${url}, width = ${width}, height = ${height}
            where id = any(${ids("media")}::bigint[])
          `;
          if (assets.count + media.count !== request.rows.length) {
            throw new Refusal("references_changed");
          }
          // Last, because the locks can wait: the window of add_submission_assets.
          const [{ usable }] = await tx<{ usable: boolean }[]>`
            select ${created_at}::timestamptz > clock_timestamp() - interval '1 hour'
              and ${created_at}::timestamptz
                <= clock_timestamp() + interval '5 minutes' as usable
          `;
          if (!usable) throw new Refusal("copy_too_old");
        });
        return "replaced";
      } catch (error) {
        if (error instanceof Refusal) return error.code;
        if (error instanceof Stop) return error.code;
        throw error;
      }
    },
  };
}

// Pictures -------------------------------------------------------------------

/** What can be known before the copy: these always wait for a person. */
export function lookAt(
  record: Record<string, unknown>,
  format: string,
): string[] {
  const names = Object.keys(record);
  const reasons: string[] = [];
  if (format === "heic") reasons.push("heic");
  if (
    names.some((name) =>
      /:(AnimationLoopCount|AnimationFrames|FrameCount)$/.test(name)
    )
  ) reasons.push("animation");
  // The audit removes this field only for a profile that it knows by heart.
  if (names.some((name) => /^ICC.*:DeviceManufacturer$/.test(name))) {
    reasons.push("profile");
  }
  return reasons;
}

/**
 * The verdict on a comparison: `refused` when the copy cannot be the picture,
 * else what a person must look at. Null is a comparison that could not run.
 */
export function judgeComparison(
  comparison: Comparison | null,
  format: string,
): { refused: string | null; look_at: string[] } {
  if (comparison === null) return { refused: null, look_at: ["not_compared"] };
  const { frames, same_size, difference, same_transparency } = comparison;
  if (frames[0] !== frames[1]) {
    return { refused: "frames_changed", look_at: [] };
  }
  if (!same_size) {
    // Two programs can disagree on the rotation inside a HEIC container.
    return format === "heic"
      ? { refused: null, look_at: ["not_compared"] }
      : { refused: "size_changed", look_at: [] };
  }
  return {
    refused: null,
    look_at: [
      ...(same_transparency ? [] : ["transparency"]),
      ...(difference <= COLOUR_LIMIT ? [] : ["colour"]),
    ],
  };
}

type Frame = { width: number; height: number; pixels: Uint8Array };

/** Every frame of a file as ImageMagick shows it, in sRGB with transparency. */
async function render(
  { path, format }: Picture,
  profile: string,
): Promise<Frame[]> {
  const { success, stdout } = await new Deno.Command("convert", {
    args: [
      `${format}:${path}`,
      // Only these can hold several frames, each only a part of the picture.
      ...(["gif", "webp"].includes(format) ? ["-coalesce"] : []),
      // The header of the output would hold the comment of the file.
      "+set",
      "comment",
      "-auto-orient",
      "-profile",
      `icc:${profile}`,
      "-colorspace",
      "sRGB",
      "-alpha",
      "set",
      "-depth",
      "8",
      "pam:-",
    ],
    stdout: "piped",
    stderr: "null",
  }).output();
  if (!success) throw new Error("convert failed");
  const frames: Frame[] = [];
  for (let at = 0; at < stdout.length;) {
    const header = new TextDecoder("latin1").decode(
      stdout.subarray(at, at + 200),
    );
    const match =
      /^P7\nWIDTH (\d+)\nHEIGHT (\d+)\nDEPTH 4\nMAXVAL 255\nTUPLTYPE RGB_ALPHA\nENDHDR\n/
        .exec(header);
    if (!match) throw new Error("convert returned an unexpected image");
    const [width, height] = [Number(match[1]), Number(match[2])];
    const from = at + match[0].length;
    at = from + width * height * 4;
    if (at > stdout.length) throw new Error("convert returned a part");
    frames.push({ width, height, pixels: stdout.subarray(from, at) });
  }
  if (frames.length === 0) throw new Error("convert returned nothing");
  return frames;
}

/** Compares two files with ImageMagick. Throws when it cannot read one. */
export async function comparePictures(
  original: Picture,
  copy: Picture,
): Promise<Comparison> {
  const profile = await Deno.makeTempFile({ suffix: ".icc" });
  try {
    await Deno.writeFile(profile, compactProfile);
    const [before, after] = await Promise.all([
      render(original, profile),
      render(copy, profile),
    ]);
    const comparison: Comparison = {
      frames: [before.length, after.length],
      same_size: before.every(({ width, height }, index) =>
        width === (after[index] ?? after[0]).width &&
        height === (after[index] ?? after[0]).height
      ),
      difference: 0,
      same_transparency: true,
    };
    if (before.length !== after.length || !comparison.same_size) {
      return comparison;
    }
    for (const [index, { pixels: a }] of before.entries()) {
      const b = after[index].pixels;
      const [overBlack, overWhite] = [[0, 0, 0], [0, 0, 0]];
      for (let at = 0; at < a.length; at += 4) {
        const [alphaA, alphaB] = [a[at + 3], b[at + 3]];
        if (alphaA !== alphaB) comparison.same_transparency = false;
        for (let channel = 0; channel < 3; channel++) {
          const [x, y] = [a[at + channel], b[at + channel]];
          overBlack[channel] += Math.abs(x * alphaA - y * alphaB);
          overWhite[channel] += Math.abs(
            (x - 255) * alphaA - (y - 255) * alphaB,
          );
        }
      }
      comparison.difference = Math.max(
        comparison.difference,
        ...[...overBlack, ...overWhite].map((sum) =>
          sum / 255 / (a.length / 4)
        ),
      );
    }
    return comparison;
  } finally {
    await Deno.remove(profile);
  }
}

/** The frames of a file, for the limit of the plan on all of them. */
function frameCount(
  bytes: Uint8Array,
  record: Record<string, unknown>,
): number {
  if (record["File:MIMEType"] !== "image/webp") {
    return Number(record["GIF:FrameCount"] ?? 1);
  }
  // ExifTool does not count them: each is one ANMF chunk of the container.
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let frames = 0;
  for (let at = 12; at + 8 <= bytes.length;) {
    if (view.getUint32(at) === 0x414e4d46) frames++;
    const size = view.getUint32(at + 4, true);
    at += 8 + size + size % 2;
  }
  return Math.max(frames, 1);
}

// Session --------------------------------------------------------------------

type Options = { project: string };

/** One command: its manifest, and the Admin API calls that are left. */
class Session {
  allowance: CloudinaryAllowance | null = null;
  askedAt = 0;
  savedNetworks: number;

  readonly dependencies: Dependencies;

  constructor(
    dependencies: Dependencies,
    readonly folders: Folders,
    readonly manifest: Manifest,
  ) {
    this.savedNetworks = manifest.unknown_networks.length;
    this.dependencies = {
      ...dependencies,
      // Here, because any answer can be the only one that names a network.
      fetch: async (input, init) => {
        const response = await dependencies.fetch(input, init);
        const { hostname } = new URL(
          input instanceof Request ? input.url : input,
        );
        const network = hostname === "api.cloudinary.com"
          ? null
          : unknownNetwork(response);
        const { unknown_networks } = manifest;
        if (network && !unknown_networks.includes(network)) {
          unknown_networks.push(network);
        }
        return response;
      },
    };
  }

  static async open(
    dependencies: Dependencies,
    folders: Folders,
    { project }: Options,
  ): Promise<Session> {
    const manifest = await openManifest(
      folders,
      { project, cloud: dependencies.config.cloudName },
      false,
    );
    return new Session(dependencies, folders, manifest!);
  }

  save = async () => {
    await save(this.folders, this.manifest);
    this.savedNetworks = this.manifest.unknown_networks.length;
  };

  /** A network stays known, also when it answers no more. */
  async saveNetworks(): Promise<void> {
    if (
      // The first plan leaves no manifest when it stops.
      this.manifest.counter > 0 &&
      this.manifest.unknown_networks.length > this.savedNetworks
    ) await this.save();
  }

  /** Also when the requests stop the command: no later answer may name it. */
  async withNetworksSaved<T>(requests: () => Promise<T>): Promise<T> {
    let result: T;
    try {
      result = await requests();
    } catch (error) {
      try {
        await this.saveNetworks();
      } catch {
        throw new Stop(`${safeCode(error)} network_not_saved`);
      }
      throw error;
    }
    await this.saveNetworks();
    return result;
  }

  /** The rows as they are now, by ID. */
  async read(): Promise<Current> {
    const snapshot = await this.dependencies.store.snapshot();
    return {
      snapshot,
      ...resolveReferences(snapshot, this.manifest.cloud),
    };
  }

  /** An Admin API answer, which also says how many calls are left. */
  async ask<T extends { allowance: CloudinaryAllowance }>(
    call: (
      common: { config: CloudinaryConfig; fetchImpl: typeof fetch },
    ) => Promise<T>,
  ): Promise<T> {
    const { config, fetch } = this.dependencies;
    try {
      const answer = await call({ config, fetchImpl: fetch });
      this.allowance = answer.allowance;
      this.askedAt = this.dependencies.now();
      return answer;
    } catch (error) {
      if (!(error instanceof CloudinaryAdminError)) throw error;
      throw new Stop(
        error.reason === "http_420"
          ? `allowance_used renews_at=${error.allowance?.renewsAt ?? "unknown"}`
          : error.reason === "allowance_low"
          ? `allowance_low renews_at=${error.allowance?.renewsAt ?? "unknown"}`
          : `cloudinary_${error.reason}`,
      );
    }
  }

  /**
   * The start of a phase: goes on only with the calls that it needs, plus those
   * that the app and the others can need in the same hour.
   */
  async phase(calls: number): Promise<void> {
    // Others use the calls too, for example while this tool waits.
    if (this.dependencies.now() - this.askedAt > MINUTE) {
      await this.ask(readCloudinaryUsage);
    }
    const { remaining, renewsAt } = this.allowance!;
    if (remaining < calls + RESERVE) {
      throw new Stop(`allowance_low renews_at=${renewsAt}`);
    }
  }

  /** The details of one image, whose pages nobody can count before. */
  async details(publicId: string): Promise<CloudinaryImageDetails | null> {
    const { remaining, renewsAt } = this.allowance!;
    if (remaining <= RESERVE) {
      throw new Stop(`allowance_low renews_at=${renewsAt}`);
    }
    const { image } = await this.ask((common) =>
      readCloudinaryImageDetails({ ...common, publicId, reserve: RESERVE })
    );
    return image;
  }

  async lookup(
    originals: Original[],
  ): Promise<Map<string, CloudinaryStoredImage>> {
    const found = new Map<string, CloudinaryStoredImage>();
    for (let from = 0; from < originals.length; from += 100) {
      const { images } = await this.ask((common) =>
        lookupCloudinaryImages({
          ...common,
          publicIds: originals.slice(from, from + 100).map(({ public_id }) =>
            public_id
          ),
        })
      );
      for (const [name, image] of images) found.set(name, image);
    }
    return found;
  }

  async requireWindow(): Promise<void> {
    const { open, reason, next_start } = await this.dependencies.store
      .cleanupWindow();
    if (!open) {
      throw new Stop(`cleanup_window_${reason} next_start=${next_start}`);
    }
  }
}

type Current = {
  snapshot: Snapshot;
  references: Reference[];
  hotlinks: string[];
};

const holdersOf = (manifest: Manifest) =>
  manifest.originals.flatMap((original) =>
    original.holders.map((holder) => ({ original, holder }))
  );

const nameOfCopy = (url: string) =>
  /\/(submissions\/[0-9a-f-]{36})\.webp$/.exec(url)?.[1] ?? url;

type HolderState =
  | { kind: "replaced"; copy: Copy }
  | { kind: "original" | "removed" | "changed" };

/** What the rows of a holder say, which is all that counts. */
function stateOf(
  original: Original,
  holder: Holder,
  { references }: Current,
): HolderState {
  const byKey = new Map(references.map((row) => [rowKey(row), row]));
  const planned = holder.rows.filter(({ removed }) => !removed);
  const present = planned.flatMap((row) => byKey.get(rowKey(row)) ?? []);
  const naming = references.filter(({ name, holder: key }) =>
    name === original.public_id && key === holder.key
  );
  const copy = holder.copies.find(({ url }) => url === present[0]?.url);
  if (copy && present.every(({ url }) => url === copy.url)) {
    return { kind: "replaced", copy };
  }
  if (present.length === 0 && naming.length === 0) return { kind: "removed" };
  const describe = ({ table, id, parent, url }: PlannedRow | Reference) =>
    JSON.stringify([table, id, parent, url]);
  return planned.map(describe).sort().join() ===
      naming.map(describe).sort().join()
    ? { kind: "original" }
    : { kind: "changed" };
}

/** Records in the manifest what the rows of a closed holder say. */
function settle(holder: Holder, state: HolderState, current: Current): void {
  if (state.kind !== "replaced" && state.kind !== "removed") return;
  const present = new Set(current.references.map(rowKey));
  for (const row of holder.rows) {
    if (!present.has(rowKey(row))) row.removed = true;
    else if (state.kind === "replaced") row.new_url = state.copy.url;
  }
}

const isAccepted = (copy: Copy) =>
  copy.state === "checked" && (copy.look_at.length === 0 || copy.accepted);

// plan -----------------------------------------------------------------------

const retiredUrl = (url: string, delivered: boolean): RetiredUrl => ({
  url,
  delivered,
  served_before: null,
  asked_before: false,
  closed: null,
  statuses: [],
});

function retiredUrls(
  cloud: string,
  { publicId, version, format }: CloudinaryStoredImage,
  delivered: string[],
): RetiredUrl[] {
  const urls = new Map(delivered.map((url) => [url, true]));
  for (const each of [version, undefined]) {
    for (const extension of [undefined, format]) {
      const url = deliveryUrl(cloud, publicId, each, extension);
      if (!urls.has(url)) urls.set(url, false);
    }
  }
  return [...urls].map(([url, delivered]) => retiredUrl(url, delivered));
}

/** A URL whose removal nobody can prove, among those that were delivered. */
function blockingUrl(
  cloud: string,
  name: string,
  urls: string[],
): string[] {
  const reasons = new Set<string>();
  const forms = [undefined, 1].map((version) =>
    deliveryUrl(cloud, name, version)
  );
  for (const url of urls) {
    if (SIGNED.test(url)) {
      reasons.add("signed_url");
      continue;
    }
    const { hostname } = URL.canParse(url) ? new URL(url) : { hostname: "" };
    const image = hostname === "res.cloudinary.com" ? originalUrl(url) : "";
    // Null is an unusual form, that anybody can request: it has its own 404.
    if (
      image !== null && !forms.includes(image.replace(/\/v\d+\//, "/v1/"))
    ) reasons.add("derived_url");
  }
  return [...reasons];
}

const RIGHTS =
  /:(Artist|Author|XPAuthor|By-line|By-lineTitle|Contact|Contributor|Creator(?:Work\w+)?|Credit|CreditLine|Copyright|CopyrightFlag|CopyrightInfoURL|CopyrightNotice|CopyrightOwner\w*|CopyrightStatus|ImageCreator\w*|ImageSupplier\w*|Instructions|License|Licensor\w*|Marked|Owner|OwnerName|CameraOwnerName|Rights|Source|SpecialInstructions|UsageTerms|WebStatement|AttributionName|AttributionURL)$/;

function evidenceOf(
  record: Record<string, unknown>,
  { tags, context }: { tags: string[]; context: Record<string, string> },
): Original["evidence"] {
  return {
    fields: Object.fromEntries(
      Object.entries(record).filter(([name]) =>
        RIGHTS.test(name) && !name.startsWith("ICC")
      ),
    ),
    tags,
    context,
    fbmd: Object.values(record).some((value) => String(value).includes("FBMD")),
  };
}

/** Moves the rows of the snapshot into the holders of the manifest. */
function assignRows(manifest: Manifest, current: Current): void {
  const byName = Map.groupBy(current.references, ({ name }) => name);
  const byKey = new Map(current.references.map((row) => [rowKey(row), row]));
  const statuses = new Map(
    current.snapshot.submissions.map(({ id, status }) => [
      `submission:${id}`,
      status,
    ]),
  );
  let entry = Math.max(
    0,
    ...holdersOf(manifest).map(({ holder }) => holder.entry),
  );
  const planned = (row: Reference): PlannedRow => ({
    table: row.table,
    id: row.id,
    parent: row.parent,
    url: row.url,
    width: row.width,
    height: row.height,
    mime_type: row.mime_type,
    deleted: row.deleted,
    new_url: null,
    removed: false,
  });
  for (const original of manifest.originals) {
    // The rows of a wrong copy belong to the holder that corrects it.
    if (original.superseded !== null) continue;
    const groups = Map.groupBy(
      byName.get(original.public_id) ?? [],
      ({ holder }) => holder,
    );
    for (const holder of original.holders) {
      holder.status = statuses.get(holder.key) ?? null;
      const state = stateOf(original, holder, current);
      if (state.kind === "replaced") {
        settle(holder, state, current);
        for (const row of holder.rows) {
          row.parent = byKey.get(rowKey(row))?.parent ?? row.parent;
        }
        // For example the media of a promotion after the replacement.
        for (const row of byName.get(nameOfCopy(state.copy.url)) ?? []) {
          if (!holder.rows.some((each) => rowKey(each) === rowKey(row))) {
            holder.rows.push({ ...planned(row), new_url: row.url });
          }
        }
        continue;
      }
      const group = new Map(
        (groups.get(holder.key) ?? []).map((row) => [rowKey(row), row]),
      );
      groups.delete(holder.key);
      holder.rows = holder.rows.filter((row) => {
        const now = byKey.get(rowKey(row));
        // A row that still names the original moved to another holder.
        return row.removed || group.has(rowKey(row)) ||
          now?.name !== original.public_id;
      }).map((row) => {
        const now = group.get(rowKey(row));
        group.delete(rowKey(row));
        return now ? planned(now) : { ...row, removed: true };
      });
      holder.rows.push(...[...group.values()].map(planned));
    }
    for (const [key, rows] of groups) {
      original.holders.push({
        entry: ++entry,
        key,
        status: statuses.get(key) ?? null,
        rows: rows.map(planned),
        copies: [],
        needs_person: false,
        problem: null,
      });
    }
    // A row can hold another form of the URL than those already known.
    for (const { url } of byName.get(original.public_id) ?? []) {
      const known = original.urls.find((each) => each.url === url);
      if (known) known.delivered = true;
      else original.urls.push(retiredUrl(url, true));
    }
  }
}

/**
 * Reads everything and changes nothing outside the two folders. A second run is
 * a refresh: it keeps the plan ID, adds what is new and drops no original.
 */
export async function plan(
  dependencies: Dependencies,
  folders: Folders,
  { project }: Options,
) {
  const cloud = dependencies.config.cloudName;
  const old = await openManifest(folders, { project, cloud }, true);
  const manifest: Manifest = old ?? {
    plan_id: crypto.randomUUID(),
    counter: 0,
    project,
    cloud,
    planned_at: new Date(dependencies.now()).toISOString(),
    originals: [],
    hotlinks: [],
    unknown_networks: [],
    pilot_closed_at: null,
  };
  const session = new Session(dependencies, folders, manifest);
  try {
    return await refresh(session, old !== null);
  } catch (error) {
    if (old || manifest.unknown_networks.length === 0) throw error;
    // The first plan leaves no manifest when it stops, so nothing keeps it.
    throw new Stop(`${safeCode(error)} network_not_saved`);
  }
}

async function refresh(session: Session, refreshed: boolean) {
  const { dependencies, folders, manifest } = session;
  const { cloud } = manifest;
  const snapshot = await dependencies.store.snapshot();
  const current: Current = {
    snapshot,
    ...resolveReferences(snapshot, cloud),
  };
  const usage = await session.ask(readCloudinaryUsage);
  await session.phase(Math.ceil(usage.images / 500) + 1);
  const listing = await session.ask(listAllCloudinaryImages);
  const listed = new Map(
    listing.images.map((image) => [image.publicId, image]),
  );

  const known = new Map(
    manifest.originals.map((original) => [original.public_id, original]),
  );
  const copies = new Set(
    holdersOf(manifest).flatMap(({ holder }) =>
      holder.copies.map(({ url }) => nameOfCopy(url))
    ),
  );
  for (const { name, version } of current.references) {
    const image = listed.get(name);
    if (!image) throw new Stop("reference_not_stored");
    if (version !== image.version) throw new Stop("version_differs");
    const original = known.get(name);
    if (original && original.asset_id !== image.assetId) {
      throw new Stop("identity_changed");
    }
  }

  const names = new Set(current.references.map(({ name }) => name));
  const added: { image: CloudinaryStoredImage; audit: Audited }[] = [];
  const audits: string[] = [];
  let uncleanCopies = 0;
  type Audited = Awaited<ReturnType<typeof auditStored>>;
  await session.withNetworksSaved(() =>
    inParallel(
      [...names].filter((name) => !known.has(name)),
      async (name) => {
        const image = listed.get(name)!;
        const audit = await auditStored(
          dependencies,
          deliveryUrl(cloud, name, image.version),
        );
        if (!audit.bytes) throw new Stop("original_not_read");
        audits.push(audit.status);
        const clean = audit.status === "clean";
        if (/^submissions\//.test(name)) {
          if (clean) return;
          // A copy that passed before is corrected, never planned as an original.
          if (!copies.has(name)) throw new Stop("copy_not_clean");
          uncleanCopies++;
        } else if (isUpload(name) || !clean) added.push({ image, audit });
      },
    )
  );
  added.sort((a, b) => a.image.publicId < b.image.publicId ? -1 : 1);

  // Each can have more than one page of derived images.
  await session.phase(added.length + 10);
  const files: { file: string; bytes: Uint8Array }[] = [];
  for (const { image, audit } of added) {
    const { publicId, assetId, version } = image;
    const details = await session.details(publicId);
    if (
      details?.assetId !== assetId || details.version !== version
    ) throw new Stop("identity_changed");
    const bytes = audit.bytes as Uint8Array<ArrayBuffer>;
    const record = audit.record ?? {};
    const size = imageSize(record);
    const frames = frameCount(bytes, record);
    const blocked: string[] = [];
    if (EXTENSIONS[String(record["File:MIMEType"])] !== details.format) {
      blocked.push("format");
    }
    if (size === null) blocked.push("size_unknown");
    const pixels = size === null ? 0 : size[0] * size[1];
    if (
      bytes.length > MAX_BYTES || pixels > MAX_PIXELS ||
      (frames > 1 && pixels * frames > MAX_FRAME_PIXELS)
    ) blocked.push("limits");
    // The saved file is then not the stored original, whatever it shows.
    if (createHash("md5").update(bytes).digest("hex") !== details.etag) {
      blocked.push("etag");
    }
    if (publicId.includes("+")) blocked.push("name");
    const stored = current.references.filter(({ name }) => name === publicId)
      .map(({ url }) => url);
    const delivered = [...new Set([...stored, ...details.derivedUrls])];
    blocked.push(...blockingUrl(cloud, publicId, delivered));
    // Cloudinary applies the orientation to the pixels of the copy.
    if (size && Number(record["IFD0:Orientation"] ?? 1) >= 5) size.reverse();
    const file = `originals/${manifest.originals.length + 1}.${details.format}`;
    files.push({ file, bytes });
    manifest.originals.push({
      asset_id: assetId,
      public_id: publicId,
      version,
      format: details.format,
      etag: details.etag,
      created_at: details.createdAt,
      original: {
        file,
        sha256: await sha256(bytes),
        width: size?.[0],
        height: size?.[1],
      },
      audit: audit.status,
      look_at: lookAt(record, details.format),
      blocked,
      evidence: evidenceOf(record, details),
      holders: [],
      urls: retiredUrls(cloud, details, delivered),
      pilot: false,
      gate_held: false,
      destroys: [],
      gone_at: null,
      superseded: null,
    });
  }

  assignRows(manifest, current);
  const hotlinks = [...new Set(current.hotlinks)];
  const newHotlinks =
    hotlinks.filter((url) => !manifest.hotlinks.includes(url)).length;
  manifest.hotlinks = hotlinks;
  for (const original of manifest.originals) {
    original.blocked = original.blocked.filter((reason) =>
      reason !== "text" && reason !== "import"
    );
    if (isNamedInText(snapshot.texts, original.public_id)) {
      original.blocked.push("text");
    }
    if (isImported(snapshot, original.public_id)) {
      original.blocked.push("import");
    }
  }
  for (const { file, bytes } of files) await writeBoth(folders, file, bytes);
  await session.save();

  const planned = manifest.originals.filter(({ superseded }) =>
    superseded === null
  );
  const rows = holdersOf(manifest).flatMap(({ holder }) => holder.rows)
    .filter(({ removed }) => !removed);
  return {
    plan_id: manifest.plan_id,
    refreshed,
    references: snapshot.rows.length,
    distinct_urls: snapshot.totals.urls,
    hotlinks: current.hotlinks.length,
    new_hotlinks: newHotlinks,
    in_scope: current.references.length,
    referenced_images: names.size,
    stored_images: listing.images.length,
    originals: planned.length,
    uploads: planned.filter(({ public_id }) => isUpload(public_id)).length,
    holders: holdersOf(manifest).length,
    rows: count(rows.map(({ table }) => table)),
    audited: count(audits),
    copies_not_clean: uncleanCopies,
    for_a_person: planned.filter(({ look_at }) => look_at.length > 0).length,
    blocked: count(planned.flatMap(({ blocked }) => blocked)),
    plan_used_percent: usage.used,
    calls_left: session.allowance!.remaining,
  };
}

// replace and accept ---------------------------------------------------------

const ageOf = (session: Session, { created_at }: { created_at: string }) =>
  session.dependencies.now() - Date.parse(created_at);

/** The checks of a copy before its replacement. A crash repeats them all. */
async function checkCopy(
  session: Session,
  original: Original,
  holder: Holder,
  copy: Copy,
): Promise<void> {
  const { dependencies, folders } = session;
  const refuse = (problem: string) => {
    copy.state = "refused";
    holder.problem = problem;
  };
  const audit = await auditStored(dependencies, copy.url);
  if (!audit.bytes || !audit.record) {
    // Nobody read it, so nothing is known about it: another run makes a new one.
    copy.state = "abandoned";
    await session.save();
    throw new Stop("copy_not_read");
  }
  const size = imageSize(audit.record);
  if (audit.status !== "clean") refuse("copy_not_clean");
  else if (
    audit.record["File:MIMEType"] !== "image/webp" ||
    size?.[0] !== copy.width || size[1] !== copy.height ||
    !sameSize(original, copy.width, copy.height)
  ) refuse("size_changed");
  else {
    const bytes = audit.bytes as Uint8Array<ArrayBuffer>;
    const file = `copies/${holder.entry}-${
      nameOfCopy(copy.url).slice(-12)
    }.webp`;
    await writeBoth(folders, file, bytes);
    copy.file = file;
    const digest = await sha256(bytes);
    // An acceptance is of the bytes that the person saw.
    if (copy.sha256 !== digest) copy.accepted = false;
    copy.sha256 = digest;
    const comparison = await dependencies.compare(
      {
        path: `${folders[0]}/${original.original.file}`,
        format: original.format,
      },
      { path: `${folders[0]}/${file}`, format: "webp" },
    ).catch(() => null);
    const { refused, look_at } = judgeComparison(comparison, original.format);
    if (refused) refuse(refused);
    else {
      copy.look_at = [
        ...new Set([...copy.look_at, ...original.look_at, ...look_at]),
      ];
      copy.state = "checked";
      if (copy.look_at.length > 0) holder.needs_person = true;
    }
  }
  await session.save();
  // Now, or after a crash a person would accept an older list.
  await writeList(session);
}

/** A new copy, from the saved file only, recorded before any check. */
async function makeCopy(
  session: Session,
  original: Original,
  holder: Holder,
  look_at: string[] = [],
): Promise<Copy> {
  const { config, fetch } = session.dependencies;
  await session.requireWindow();
  const bytes = await readSaved(session.folders[0], original.original);
  if (
    !bytes ||
    createHash("md5").update(bytes).digest("hex") !== sourceOf(
        session.manifest,
        original,
      ).etag
  ) throw new Stop("saved_file_damaged");
  let made: CloudinaryImageCopy;
  try {
    made = await copyVerifiedOriginal({ bytes, config, fetchImpl: fetch });
  } catch (error) {
    if (!(error instanceof CloudinaryUploadError)) throw error;
    // Its name is lost, and nothing references it: the cleanup removes it.
    throw new Stop(
      error.reason === "http_420"
        ? `allowance_used renews_at=${session.allowance?.renewsAt ?? "unknown"}`
        : `copy_${error.reason.replace(/[^\w]+/g, "_")}`,
    );
  }
  const copy: Copy = {
    url: made.url,
    width: made.width,
    height: made.height,
    created_at: made.createdAt,
    state: "made",
    file: null,
    sha256: null,
    // A person refused one: only a person can say that this one is right.
    look_at:
      holder.copies.some(({ state, look_at }) =>
          state === "refused" && look_at.length > 0
        )
        ? [...look_at, "refused_before"]
        : look_at,
    accepted: false,
  };
  holder.copies.push(copy);
  holder.problem = null;
  await session.save();
  await checkCopy(session, original, holder, copy);
  return copy;
}

/** The original whose file a superseded copy uses; for any other, itself. */
const sourceOf = (manifest: Manifest, original: Original): Original =>
  original.superseded === null
    ? original
    : holdersOf(manifest).find(({ holder }) =>
      holder.entry === original.superseded
    )!.original;

/** The code of an error of a statement, empty for one of the connection. */
function databaseCode(error: unknown): string {
  const { name, code } = (error ?? {}) as { name?: unknown; code?: unknown };
  return name === "PostgresError" && /^\w{5}$/.test(String(code))
    ? String(code)
    : "";
}

/** One transaction, then the rows: an answer alone proves nothing. */
async function commit(
  session: Session,
  original: Original,
  holder: Holder,
  copy: Copy,
  wrong: Copy | null,
): Promise<string> {
  const { store } = session.dependencies;
  for (let again = true;; again = false) {
    await session.requireWindow();
    const written = holder.rows.filter(({ removed }) => !removed);
    let outcome: string;
    let failure: unknown = null;
    try {
      outcome = await store.replace({
        key: holder.key,
        expected: wrong ? nameOfCopy(wrong.url) : original.public_id,
        correction: wrong !== null,
        rows: written.map(({ table, id, parent, url }) => ({
          table,
          id,
          parent,
          url: wrong?.url ?? url,
        })),
        copy: {
          url: copy.url,
          width: copy.width,
          height: copy.height,
          created_at: copy.created_at,
        },
        cloud: session.manifest.cloud,
      });
    } catch (error) {
      outcome = "outcome_unknown";
      failure = error;
    }
    const current = await session.read();
    const state = stateOf(original, holder, current);
    if (state.kind === "replaced" && state.copy === copy) {
      settle(holder, state, current);
      for (const row of written) row.new_url = copy.url;
      holder.problem = null;
      await session.save();
      return "replaced";
    }
    const unchanged = wrong
      ? state.kind === "replaced" && state.copy === wrong
      : state.kind === "original";
    if (failure !== null && unchanged) {
      if (again) continue;
      const code = databaseCode(failure);
      // For example a missing permission: the next holder would fail like it.
      if (/^(25|28|42)/.test(code)) throw failure;
      // A value or a rule of these rows: the next holder can still pass.
      if (/^(22|23|P0)/.test(code)) {
        holder.problem = `database_${code}`;
        await session.save();
        return holder.problem;
      }
    }
    if (outcome === "replaced") {
      // An Admin deleted the photo right after: the extract still needs its URL.
      settle(holder, state, current);
      for (const row of written) row.new_url = copy.url;
      await session.save();
      return state.kind === "removed" ? "replaced" : "references_changed";
    }
    if (outcome === "copy_too_old") {
      copy.state = "abandoned";
      await session.save();
    }
    return outcome;
  }
}

/** The pairs that wait for a person, for the person and for `accept`. */
const waitingPairs = (manifest: Manifest) =>
  holdersOf(manifest).flatMap(({ original, holder }) =>
    holder.copies.filter((copy) =>
      copy.state === "checked" && !isAccepted(copy)
    ).map((copy) => ({ original, holder, copy }))
  );

const LIST_HEADER = "entry\toriginal\tcopy\tlook_at\toriginal_file\tcopy_file";
const pairLine = ({ original, holder, copy }: {
  original: Original;
  holder: Holder;
  copy: Copy;
}) =>
  [
    holder.entry,
    original.original.sha256,
    copy.sha256,
    copy.look_at.join(","),
    original.original.file,
    copy.file,
  ].join("\t");

async function writeList(session: Session): Promise<void> {
  await writeDurably(
    `${session.folders[0]}/compare.tsv`,
    encode(
      [LIST_HEADER, ...waitingPairs(session.manifest).map(pairLine), ""]
        .join("\n"),
    ),
  );
}

async function abandonOldCopies(session: Session): Promise<void> {
  for (const { holder } of holdersOf(session.manifest)) {
    const held = new Set(holder.rows.map(({ new_url }) => new_url));
    for (const copy of holder.copies) {
      if (
        (copy.state === "made" || copy.state === "checked") &&
        !held.has(copy.url) && ageOf(session, copy) > COPY_USABLE_MS
      ) copy.state = "abandoned";
    }
  }
}

function replacementCounts(session: Session, current: Current) {
  const holders = holdersOf(session.manifest);
  return {
    entries: count(holders.map(({ original, holder }) => {
      const state = stateOf(original, holder, current);
      if (state.kind !== "original") return state.kind;
      if (original.blocked.length > 0) return "blocked";
      return holder.problem ? "refused" : "open";
    })),
    problems: count(holders.flatMap(({ holder }) => holder.problem ?? [])),
    to_compare: waitingPairs(session.manifest).length,
  };
}

export async function replace(
  dependencies: Dependencies,
  folders: Folders,
  options: Options & { execute: boolean; entry?: number; correct?: number },
) {
  const session = await Session.open(dependencies, folders, options);
  const { manifest } = session;
  let current = await session.read();
  const target = options.correct ?? options.entry;
  if (
    target !== undefined &&
    !holdersOf(manifest).some(({ holder }) => holder.entry === target)
  ) throw new Stop("entry_missing");
  if (!options.execute) {
    return { executed: false, ...replacementCounts(session, current) };
  }

  // A correction that committed, but whose answer and rows nobody read.
  const committed = options.correct !== undefined &&
    holdersOf(manifest).some(({ original, holder }) => {
      const state = stateOf(original, holder, current);
      return holder.entry === options.correct && state.kind === "replaced" &&
        state.copy.look_at.includes("correction") &&
        holder.rows.some(({ removed, new_url }) =>
          !removed && new_url !== state.copy.url
        );
    });
  // The rows are read again after any interruption, so that the extract has the
  // new URL of a replacement whose answer nobody recorded.
  for (const { original, holder } of holdersOf(manifest)) {
    settle(holder, stateOf(original, holder, current), current);
  }
  await abandonOldCopies(session);
  await session.save();
  await session.requireWindow();
  await session.phase(options.correct === undefined ? 0 : 3);
  const outcomes: string[] = [];
  const report = async () => {
    await writeList(session);
    current = await session.read();
    return {
      executed: true,
      outcomes: count(outcomes),
      ...replacementCounts(session, current),
    };
  };

  if (options.correct !== undefined) {
    outcomes.push(
      committed ? "replaced" : await correct(session, current, options.correct),
    );
    return await report();
  }

  const open = holdersOf(manifest).filter(({ original, holder }) =>
    (target === undefined
      ? holder.problem === null
      : holder.entry === target) &&
    original.blocked.length === 0 &&
    stateOf(original, holder, current).kind === "original"
  );
  const pending: typeof open = [];
  for (const each of open) {
    const copy = each.holder.copies.findLast(({ state }) =>
      state === "made" || state === "checked"
    );
    if (!copy) {
      pending.push(each);
      continue;
    }
    await checkCopy(session, each.original, each.holder, copy);
    if (copy.state === "checked" && isAccepted(copy)) {
      outcomes.push(
        await commit(session, each.original, each.holder, copy, null),
      );
    }
  }
  // Nothing new while a person looks: their copies get older in the meantime.
  if (waitingPairs(manifest).length > 0) return await report();

  const needsPerson = ({ original, holder }: typeof open[number]) =>
    original.look_at.length > 0 || holder.needs_person;
  for (const each of pending.filter((each) => !needsPerson(each))) {
    const { original, holder } = each;
    const copy = await makeCopy(session, original, holder);
    if (copy.state !== "checked") outcomes.push(holder.problem!);
    else if (isAccepted(copy)) {
      outcomes.push(await commit(session, original, holder, copy, null));
    } else {
      // It goes last, with the others that a person compares together.
      copy.state = "abandoned";
      await session.save();
      outcomes.push("needs_person");
    }
  }
  for (const { original, holder } of pending.filter(needsPerson)) {
    if (waitingPairs(manifest).length >= GROUP_FOR_A_PERSON) break;
    const copy = await makeCopy(session, original, holder);
    if (copy.state !== "checked") outcomes.push(holder.problem!);
    else if (isAccepted(copy)) {
      outcomes.push(await commit(session, original, holder, copy, null));
    }
  }
  return await report();
}

/**
 * Replaces the wrong copy of one holder, first with a new pair for a person,
 * then, on a second run, in the rows. The wrong copy was served, so it gets an
 * entry of its own before the rows change, and is retired like an original.
 */
async function correct(
  session: Session,
  current: Current,
  entry: number,
): Promise<string> {
  const { manifest } = session;
  const { original, holder } = holdersOf(manifest).find(({ holder }) =>
    holder.entry === entry
  )!;
  const state = stateOf(original, holder, current);
  if (state.kind !== "replaced") throw new Stop("entry_not_replaced");
  const wrong = state.copy;
  const candidate = holder.copies.findLast((copy) =>
    copy !== wrong && (copy.state === "made" || copy.state === "checked")
  );
  if (!candidate) {
    // Before anything else, so that it is retired whatever happens to its rows.
    const name = nameOfCopy(wrong.url);
    if (!manifest.originals.some(({ public_id }) => public_id === name)) {
      const image = await session.details(name);
      if (image === null) throw new Stop("copy_missing");
      const delivered = [...new Set([wrong.url, ...image.derivedUrls])];
      manifest.originals.push({
        asset_id: image.assetId,
        public_id: name,
        version: image.version,
        format: image.format,
        etag: image.etag,
        created_at: image.createdAt,
        original: original.original,
        audit: "copy",
        look_at: [],
        blocked: blockingUrl(manifest.cloud, name, delivered),
        evidence: null,
        holders: [],
        urls: retiredUrls(manifest.cloud, image, delivered),
        pilot: false,
        gate_held: false,
        destroys: [],
        gone_at: null,
        superseded: entry,
      });
    }
    wrong.state = "refused";
    await session.save();
    const copy = await makeCopy(session, original, holder, ["correction"]);
    return copy.state === "checked" ? "needs_person" : holder.problem!;
  }
  await checkCopy(session, original, holder, candidate);
  if (candidate.state !== "checked") return holder.problem!;
  if (!isAccepted(candidate)) return "needs_person";

  return await commit(session, original, holder, candidate, wrong);
}

/**
 * Records the pairs that a person compared: the lines of the list that are left.
 * A pair whose line was deleted is refused, and its rows stay as they are.
 */
export async function accept(
  dependencies: Dependencies,
  folders: Folders,
  options: Options & { compared: string; count: number },
) {
  const session = await Session.open(dependencies, folders, options);
  let text: string;
  try {
    text = await Deno.readTextFile(options.compared);
  } catch {
    throw new Stop("list_missing");
  }
  const [header, ...rest] = text.split(/\r?\n/);
  const lines = rest.filter((line) => line !== "");
  if (header !== LIST_HEADER || new Set(lines).size !== lines.length) {
    throw new Stop("list_not_recognized");
  }
  if (lines.length !== options.count) throw new Stop("count_mismatch");
  const pairs = waitingPairs(session.manifest);
  if (lines.some((line) => !pairs.some((pair) => pairLine(pair) === line))) {
    throw new Stop("pairs_mismatch");
  }
  for (const pair of pairs) {
    const { original, holder, copy } = pair;
    if (lines.includes(pairLine(pair))) {
      // The person looked at these files, and at no others.
      if (
        !await readSaved(session.folders[0], original.original) ||
        !await readSaved(session.folders[0], copy)
      ) throw new Stop("saved_file_damaged");
      copy.accepted = true;
    } else {
      copy.state = "refused";
      holder.problem = "refused_by_person";
    }
  }
  await session.save();
  await writeList(session);
  return { accepted: lines.length, refused: pairs.length - lines.length };
}

// retire ---------------------------------------------------------------------

const isPlanned = (original: Original, image?: CloudinaryStoredImage) =>
  image?.assetId === original.asset_id;
const isRetired = (original: Original) =>
  original.gone_at !== null && original.urls.every(({ closed }) => closed);

/**
 * The points of the gate that do not hold, from what is true right now. Without
 * `image`, all but the one that its name holds the planned image.
 */
async function gate(
  session: Session,
  original: Original,
  current: Current,
  image?: CloudinaryStoredImage,
): Promise<string[]> {
  const { manifest, folders, dependencies } = session;
  const failures: string[] = [];
  if (original.blocked.length > 0) failures.push("blocked");

  const source = sourceOf(manifest, original);
  // For a wrong copy, the holder that had it, now on another one.
  const holders = original.superseded === null
    ? original.holders
    : source.holders.filter(({ entry }) => entry === original.superseded);
  if (
    holders.length === 0 || !holders.every((holder) => {
      const state = stateOf(source, holder, current);
      return state.kind === "removed" ||
        (state.kind === "replaced" && isAccepted(state.copy));
    })
  ) failures.push("holders_open");
  if (current.references.some(({ name }) => name === original.public_id)) {
    failures.push("referenced");
  }
  if (isNamedInText(current.snapshot.texts, original.public_id)) {
    failures.push("named_in_text");
  }

  for (const folder of folders) {
    const bytes = await readSaved(folder, original.original);
    if (
      !bytes ||
      createHash("md5").update(bytes).digest("hex") !== source.etag
    ) {
      failures.push("saved_file");
      break;
    }
  }
  if (
    image && (!isPlanned(original, image) || image.version !== original.version)
  ) failures.push("identity");

  const recorded = new Set(original.urls.map(({ url }) => url));
  const { cloud } = manifest;
  const { public_id, version, format } = original;
  const needed = [
    deliveryUrl(cloud, public_id),
    deliveryUrl(cloud, public_id, undefined, format),
    deliveryUrl(cloud, public_id, version),
    deliveryUrl(cloud, public_id, version, format),
    // A row that was found later can have come with a copy, not the original.
    ...original.holders.flatMap(({ rows, copies }) =>
      rows.map(({ url }) => url).filter((url) =>
        !copies.some((copy) => copy.url === url)
      )
    ),
  ];
  if (!needed.every((url) => recorded.has(url))) failures.push("urls_missing");
  if (!(await dependencies.store.cleanupWindow()).open) {
    failures.push("cleanup_window");
  }
  // As in change 2A, for whoever destroys a copy.
  if (original.superseded !== null && !(ageOf(session, original) > HOUR)) {
    failures.push("copy_too_recent");
  }
  return failures;
}

/** Records once that the gate held for an image that is already gone. */
async function holdGate(
  session: Session,
  original: Original,
): Promise<string[]> {
  if (original.gate_held) return [];
  const failures = await gate(session, original, await session.read());
  original.gate_held = failures.length === 0;
  return failures;
}

async function markGone(
  session: Session,
  original: Original,
  outcomes: string[],
): Promise<void> {
  outcomes.push(...await holdGate(session, original), "gone");
  original.gone_at = new Date(session.dependencies.now()).toISOString();
  await session.save();
}

/** The whole gate, the intention on both disks, then one destroy. */
async function destroyOnce(
  session: Session,
  original: Original,
  image: CloudinaryStoredImage,
  outcomes: string[],
): Promise<boolean> {
  const { config, fetch, now } = session.dependencies;
  const failures = await gate(session, original, await session.read(), image);
  if (failures.length > 0) {
    outcomes.push(...failures);
    return false;
  }
  original.gate_held = true;
  const destroy: Original["destroys"][number] = {
    at: new Date(now()).toISOString(),
    outcome: null,
  };
  original.destroys.push(destroy);
  await session.save();
  destroy.outcome = await attemptCloudinaryDestroy({
    publicId: original.public_id,
    config,
    fetchImpl: fetch,
  });
  await session.save();
  return true;
}

/**
 * Looks the names up until they do not hold the planned image. The answer of a
 * destroy decides only one thing: after a definite refusal waiting is useless.
 */
async function awaitRemoval(
  session: Session,
  asked: Original[],
  outcomes: string[],
): Promise<void> {
  let waiting = asked;
  for (const repeat of [true, false]) {
    let images = new Map<string, CloudinaryStoredImage>();
    for (const wait of [0, ...LOOKUP_WAITS_MS]) {
      if (waiting.length === 0) return;
      if (wait > 0) await session.dependencies.sleep(wait);
      images = await session.lookup(waiting);
      const still: Original[] = [];
      for (const original of waiting) {
        if (!isPlanned(original, images.get(original.public_id))) {
          await markGone(session, original, outcomes);
        } else if (original.destroys.at(-1)!.outcome === "failed") {
          outcomes.push("destroy_refused");
        } else still.push(original);
      }
      waiting = still;
    }
    if (!repeat) break;
    const again: Original[] = [];
    for (const original of waiting) {
      const image = images.get(original.public_id)!;
      if (await destroyOnce(session, original, image, outcomes)) {
        again.push(original);
      }
    }
    waiting = again;
  }
  outcomes.push(...waiting.map(() => "still_stored"));
}

/** One request of each URL on every network, with the exception for uploads. */
async function checkUrls(
  session: Session,
  original: Original,
  urls: RetiredUrl[],
  reuse: boolean,
): Promise<RetiredUrlCheck[]> {
  const { fetch, inspect, now } = session.dependencies;
  const checks = await inParallel(
    urls,
    ({ url }) => checkRetiredUrlEverywhere(url, fetch),
  );
  // Before the proof of a reuse, where an operator can interrupt the command.
  await session.saveNetworks();
  // An unusual form cannot be compared with the new image: it waits for a 404.
  const served = urls.filter(({ url }, index) =>
    checks[index].outcome === "unresolved" &&
    checks[index].statuses.includes(200) && originalUrl(url) !== null
  );
  if (!reuse || !UPLOAD_NAME.test(original.public_id) || served.length === 0) {
    return checks;
  }
  const reused = await session.withNetworksSaved(() =>
    checkReusedUploadUrls({
      publicId: original.public_id,
      assetId: original.asset_id,
      gateHeld: original.gate_held,
      urls: served.map(({ url }) => url),
    }, {
      readImage: () => session.details(original.public_id),
      fetch,
      inspect,
      now,
    })
  );
  return checks.map((check, index) => {
    const at = served.indexOf(urls[index]);
    return at < 0 || reused[at].outcome !== "reused" ? check : reused[at];
  });
}

/** Requests the open URLs again after each wait. What stays open is recorded. */
async function closeUrls(
  session: Session,
  originals: Original[],
  waits: number[],
): Promise<void> {
  const { manifest, dependencies } = session;
  for (const [attempt, wait] of [0, ...waits].entries()) {
    const open = originals.filter((original) => !isRetired(original));
    if (open.length === 0) return;
    if (wait > 0) await dependencies.sleep(wait);
    for (const original of open) {
      await holdGate(session, original);
      const urls = original.urls.filter(({ closed }) => !closed);
      // The proof of a reuse needs two Admin calls, so not at every attempt.
      const checks = await checkUrls(
        session,
        original,
        urls,
        attempt === 0 || attempt === waits.length,
      );
      for (const [index, url] of urls.entries()) {
        const { outcome, statuses } = checks[index];
        url.statuses = statuses;
        // With a network that nobody can ask, no URL is known to be closed.
        if (
          outcome !== "unresolved" && manifest.unknown_networks.length === 0
        ) {
          url.closed = {
            as: outcome,
            at: new Date(dependencies.now()).toISOString(),
          };
        }
      }
      await session.save();
    }
  }
}

/** Adds what somebody requested after the plan. False if it is gone already. */
async function addDeliveredUrls(
  session: Session,
  original: Original,
): Promise<boolean> {
  const { public_id, urls, blocked } = original;
  const image = await session.details(public_id);
  if (!image || image.assetId !== original.asset_id) return false;
  const added = image.derivedUrls.filter((url) =>
    !urls.some((known) => known.url === url)
  );
  if (added.length === 0) return true;
  urls.push(...added.map((url) => retiredUrl(url, true)));
  blocked.push(...blockingUrl(session.manifest.cloud, public_id, added));
  await session.save();
  return true;
}

/** Records which URLs worked: a 404 of one that never did proves little. */
async function recordServedBefore(
  session: Session,
  original: Original,
): Promise<void> {
  const urls = original.urls.filter((url) =>
    url.delivered && !url.asked_before
  );
  if (urls.length === 0) return;
  await inParallel(urls, async (url) => {
    try {
      const response = await session.dependencies.fetch(url.url, {
        cache: "no-store",
        redirect: "manual",
        signal: AbortSignal.timeout(MINUTE),
      });
      await response.body?.cancel();
      url.served_before = response.status;
    } catch {
      url.served_before = null;
    }
    url.asked_before = true;
  });
  await session.save();
}

const KINDS = [
  ({ public_id }: Original) => !isUpload(public_id),
  ({ public_id }: Original) => isUpload(public_id),
];

/**
 * The first batch: one root image and one upload. No other destroy is sent until
 * every URL of both is closed, because nobody saw yet that this works for a name
 * without a slash.
 */
async function pilotBatch(
  session: Session,
  outcomes: string[],
): Promise<Original[]> {
  const { manifest } = session;
  const planned = manifest.originals.filter(({ superseded }) =>
    superseded === null
  );
  const batch: Original[] = [];
  for (const isKind of KINDS) {
    const ofKind = planned.filter(isKind);
    if (ofKind.length === 0) continue;
    const started = ofKind.find(({ pilot, destroys, gone_at }) =>
      pilot && (destroys.length > 0 || gone_at !== null)
    );
    const candidates = started
      ? [started]
      : ofKind.toSorted((a, b) =>
        Number(a.public_id.includes("/")) - Number(b.public_id.includes("/"))
      );
    let chosen = started;
    const refusals: string[] = [];
    for (const original of started ? [] : candidates) {
      const failures = await gate(session, original, await session.read());
      if (failures.length === 0) {
        chosen = original;
        break;
      }
      refusals.push(...failures);
    }
    if (!chosen) {
      outcomes.push(...refusals);
      return [];
    }
    batch.push(chosen);
  }
  for (const original of manifest.originals) {
    original.pilot = batch.includes(original);
  }
  await session.save();
  return batch;
}

async function retireBatch(
  session: Session,
  batch: Original[],
  outcomes: string[],
): Promise<void> {
  const { now } = session.dependencies;
  const uploads = batch.filter(KINDS[1]).length;
  const stored = batch.filter(({ gone_at }) => gone_at === null);
  await session.phase(
    2 * (LOOKUP_WAITS_MS.length + 1) + 1 + 4 * uploads + stored.length,
  );
  for (const original of stored) {
    const served = await addDeliveredUrls(session, original);
    if (served && original.destroys.length === 0) {
      await recordServedBefore(session, original);
    }
  }
  const images = await session.lookup(stored);
  const asked: Original[] = [];
  const longestWait = LOOKUP_WAITS_MS.reduce((sum, wait) => sum + wait, 0);
  for (const original of stored) {
    const image = images.get(original.public_id);
    const last = original.destroys.at(-1);
    if (!image || !isPlanned(original, image)) {
      await markGone(session, original, outcomes);
    } else if (
      // A request of an earlier run can still take effect: only look, for now.
      last && last.outcome !== "failed" &&
      now() - Date.parse(last.at) < longestWait
    ) asked.push(original);
    else if (await destroyOnce(session, original, image, outcomes)) {
      asked.push(original);
    }
  }
  await awaitRemoval(session, asked, outcomes);
  await closeUrls(
    session,
    batch.filter(({ gone_at }) => gone_at !== null),
    URL_WAITS_MS,
  );
}

export async function retire(
  dependencies: Dependencies,
  folders: Folders,
  options: Options & { execute: boolean },
) {
  const session = await Session.open(dependencies, folders, options);
  const { manifest } = session;
  const current = await session.read();
  const outcomes: string[] = [];
  const report = () => ({
    executed: options.execute,
    pilot_closed: manifest.pilot_closed_at !== null,
    outcomes: count(outcomes),
    originals: count(
      manifest.originals.map((original) =>
        isRetired(original)
          ? "retired"
          : original.gone_at !== null
          ? "gone_with_open_urls"
          : original.destroys.length > 0
          ? "destroy_sent"
          : "stored"
      ),
    ),
    urls: count(
      manifest.originals.filter(({ gone_at }) => gone_at !== null).flatMap((
        { urls },
      ) => urls.map(({ closed }) => closed?.as ?? "open")),
    ),
    // A 404 now proves little for a URL that was already not served before.
    never_served: manifest.originals.flatMap(({ urls }) => urls).filter((
      { asked_before, served_before },
    ) => asked_before && served_before !== 200).length,
    unknown_networks: manifest.unknown_networks.length,
  });
  if (!options.execute) {
    for (const original of manifest.originals) {
      if (original.gone_at !== null) continue;
      const failures = await gate(session, original, current);
      outcomes.push(...(failures.length > 0 ? failures : ["ready"]));
    }
    return report();
  }

  for (const { original, holder } of holdersOf(manifest)) {
    settle(holder, stateOf(original, holder, current), current);
  }
  await session.requireWindow();
  // A lookup that was wrong once must not end the retirement of an image.
  const gone = manifest.originals.filter(({ gone_at }) => gone_at !== null);
  await session.phase(Math.ceil(gone.length / 100));
  const images = await session.lookup(gone);
  for (const original of gone) {
    if (!isPlanned(original, images.get(original.public_id))) continue;
    original.gone_at = null;
    for (const url of original.urls) url.closed = null;
  }
  await session.save();
  if (manifest.pilot_closed_at === null) {
    const batch = await pilotBatch(session, outcomes);
    if (batch.length > 0) await retireBatch(session, batch, outcomes);
    if (batch.length === 0 || !batch.every(isRetired)) {
      outcomes.push("pilot_open");
    } else {
      manifest.pilot_closed_at = new Date(dependencies.now()).toISOString();
      await session.save();
    }
    // The others need an authorization of their own, given after this result.
    return report();
  }

  const ready: Original[] = [];
  for (const original of manifest.originals) {
    if (original.gone_at !== null) continue;
    const failures = await gate(session, original, await session.read());
    if (failures.length > 0) outcomes.push(...failures);
    else ready.push(original);
  }
  for (let from = 0; from < ready.length; from += DESTROY_BATCH) {
    await retireBatch(
      session,
      ready.slice(from, from + DESTROY_BATCH),
      outcomes,
    );
  }
  // The last pass, also over what an earlier run left open.
  const openUploads =
    manifest.originals.filter((original) =>
      original.gone_at !== null && !isRetired(original) && KINDS[1](original)
    ).length;
  if (openUploads > 0) await session.phase(2 * openUploads);
  await closeUrls(
    session,
    manifest.originals.filter(({ gone_at }) => gone_at !== null),
    [],
  );
  return report();
}

// check ----------------------------------------------------------------------

/**
 * Reads everything again and trusts no recorded success. Each criterion that
 * fails is an exception with its reason, and keeps the change open.
 */
export async function check(
  dependencies: Dependencies,
  folders: Folders,
  options: Options & { planId: string },
) {
  const session = await Session.open(dependencies, folders, options);
  const { manifest } = session;
  const exceptions: { code: string; about: string }[] = [];
  const add = (code: string, about: string) => exceptions.push({ code, about });
  const report = async (counts: Record<string, unknown>) => {
    await writeDurably(`${folders[0]}/exceptions.json`, pretty(exceptions));
    return {
      accepted: exceptions.length === 0,
      plan_id: manifest.plan_id,
      exceptions: count(exceptions.map(({ code }) => code)),
      ...counts,
    };
  };
  if (manifest.plan_id !== options.planId) {
    add("plan_id_differs", manifest.plan_id);
  }

  const usage = await session.ask(readCloudinaryUsage);
  const uploads = manifest.originals.filter(KINDS[1]).length;
  await session.phase(Math.ceil(usage.images / 500) + 1 + 2 * uploads);
  const snapshot = await dependencies.store.snapshot();
  let current: Current;
  try {
    current = {
      snapshot,
      ...resolveReferences(snapshot, manifest.cloud),
    };
  } catch (error) {
    if (!(error instanceof Stop)) throw error;
    add(`inventory_${error.code}`, "");
    return await report({ references: snapshot.rows.length });
  }
  const { images } = await session.ask(listAllCloudinaryImages);
  const listed = new Map(images.map((image) => [image.publicId, image]));
  for (const { name, version, url } of current.references) {
    if (isUpload(name)) add("upload_referenced", url);
    if (listed.get(name)?.version !== version) add("reference_not_stored", url);
  }

  const byKey = new Map(current.references.map((row) => [rowKey(row), row]));
  for (const { original, holder } of holdersOf(manifest)) {
    const about = `entry ${holder.entry}`;
    const state = stateOf(original, holder, current);
    if (state.kind === "original" || state.kind === "changed") {
      add("rows_not_replaced", about);
    }
    if (state.kind !== "replaced") continue;
    if (state.copy.state === "refused") add("copy_refused", about);
    else if (!isAccepted(state.copy)) add("copy_not_accepted", about);
    for (const row of holder.rows) {
      const now = byKey.get(rowKey(row));
      if (now && now.url !== row.new_url) add("extract_url_missing", about);
    }
  }

  for (const original of manifest.originals) {
    const about = original.public_id;
    for (const reason of original.blocked) add(`blocked_${reason}`, about);
    if (isPlanned(original, listed.get(original.public_id))) {
      add("original_stored", about);
    }
    if (current.references.some(({ name }) => name === original.public_id)) {
      add("original_referenced", about);
    }
    if (isNamedInText(snapshot.texts, original.public_id)) {
      add("original_named_in_text", about);
    }
    for (const folder of folders) {
      if (!await readSaved(folder, original.original)) {
        add("saved_file_missing", about);
      }
    }
    if (original.superseded === null && original.evidence === null) {
      add("extract_missing", about);
    }
    if (isPlanned(original, listed.get(original.public_id))) {
      // Not requested: it could put into the CDN a form that nobody used.
      for (const { url } of original.urls) add("url_open", url);
      continue;
    }
    const checks = await checkUrls(session, original, original.urls, true);
    for (const [index, { outcome }] of checks.entries()) {
      if (outcome === "unresolved") add("url_open", original.urls[index].url);
    }
  }
  const extract = new TextDecoder().decode(pretty(provenance(manifest)));
  for (const folder of folders) {
    const saved = await Deno.readTextFile(`${folder}/provenance.json`)
      .catch(() => null);
    if (saved !== extract) add("extract_missing", folder);
  }

  // The images are shared by several URLs, but every URL is counted.
  const entries = (await inParallel(
    [...new Set(snapshot.rows.map(({ url }) => url))],
    (url) =>
      auditUrls(
        [url],
        (input, init) =>
          session.dependencies.fetch(input, {
            ...init,
            signal: AbortSignal.timeout(2 * MINUTE),
          }),
        dependencies.inspect,
      ),
  )).flat();
  // After the last request, because any answer counts.
  for (const network of manifest.unknown_networks) {
    add("network_unknown", network);
  }
  await session.saveNetworks();
  const audit = summarize(entries);
  for (const { url, status } of entries) {
    if (status !== "clean" && status !== "out_of_scope") {
      add(`audit_${status}`, url);
    }
    // Nobody reviewed it: the plan showed the others.
    if (status === "out_of_scope" && !manifest.hotlinks.includes(url)) {
      add("hotlink_not_reviewed", url);
    }
  }
  if (audit.total !== snapshot.totals.urls || audit.in_scope === 0) {
    add("audit_total", "");
  }
  return await report({
    references: snapshot.rows.length,
    originals: manifest.originals.length,
    retired_urls: manifest.originals.flatMap(({ urls }) => urls).length,
    audit: {
      total: audit.total,
      in_scope: audit.in_scope,
      verified: audit.verified,
      by_status: audit.by_status,
    },
    calls_left: session.allowance!.remaining,
  });
}

// Command line ---------------------------------------------------------------

const USAGE =
  `Usage: replace_historical_images.ts <command> <folder> <folder> --project <ref>
  plan
  replace [--entry <entry> | --correct <entry>] [--execute]
  accept  --compared <compare.tsv> --count <pairs that a person accepted>
  retire  [--execute]
  check   --plan-id <ID of the first plan>`;

const OPTIONS: Record<string, string[]> = {
  plan: [],
  replace: ["entry", "correct", "execute"],
  accept: ["compared", "count"],
  retire: ["execute"],
  check: ["plan-id"],
};

/** Every argument must be known: a mistyped option never runs as another. */
export async function main(
  args: string[],
  dependencies: Dependencies,
): Promise<unknown> {
  const [command, first, second, ...rest] = args;
  const allowed = Object.hasOwn(OPTIONS, command ?? "")
    ? ["project", ...OPTIONS[command]]
    : [];
  const values: Record<string, string> = {};
  for (let index = 0; index < rest.length; index++) {
    const name = rest[index].replace(/^--/, "");
    if (
      !allowed.includes(name) || rest[index] !== `--${name}` || name in values
    ) throw new Stop("usage");
    if (name === "execute") values[name] = "yes";
    else {
      const value = rest[++index] ?? "";
      if (!value || value.startsWith("--")) throw new Stop("usage");
      values[name] = value;
    }
  }
  const integer = (name: string) => {
    if (!(name in values)) return undefined;
    if (!/^\d{1,9}$/.test(values[name])) throw new Stop("usage");
    return Number(values[name]);
  };
  const { project } = values;
  if (
    allowed.length === 0 || !/^[a-z0-9]{20}$/.test(project ?? "") ||
    !first?.startsWith("/") || !second?.startsWith("/")
  ) throw new Stop("usage");
  const folders: Folders = [first, second].map((folder) =>
    folder.replace(/\/+$/, "")
  ) as Folders;
  const execute = "execute" in values;
  const [entry, correct, pairs] = ["entry", "correct", "count"].map(integer);
  if (
    (entry !== undefined && correct !== undefined) ||
    (command === "accept" && (pairs === undefined || !values.compared)) ||
    (command === "check" && !values["plan-id"])
  ) throw new Stop("usage");
  return await withFolders(folders, async () => {
    switch (command) {
      case "plan":
        return await plan(dependencies, folders, { project });
      case "replace":
        return await replace(dependencies, folders, {
          project,
          execute,
          entry,
          correct,
        });
      case "accept":
        return await accept(dependencies, folders, {
          project,
          compared: values.compared,
          count: pairs!,
        });
      case "retire":
        return await retire(dependencies, folders, { project, execute });
      default:
        return await check(dependencies, folders, {
          project,
          planId: values["plan-id"],
        });
    }
  });
}

/** A code that is safe to print. A message can hold a URL, a name or a path. */
export function safeCode(error: unknown): string {
  if (error instanceof Stop) return error.code;
  const { code } = (error ?? {}) as { code?: unknown };
  return `unexpected ${error instanceof Error ? error.name : "error"}${
    typeof code === "string" && /^\w{1,30}$/.test(code) ? ` ${code}` : ""
  }`;
}

/** The connection must be the one of the project that the command names. */
export function belongsToProject(connection: string, project: string): boolean {
  if (!URL.canParse(connection)) return false;
  const { hostname, username } = new URL(connection);
  return hostname === `db.${project}.supabase.co` ||
    (hostname.endsWith(".pooler.supabase.com") &&
      username.endsWith(`.${project}`));
}

if (import.meta.main) {
  let sql: Sql | undefined;
  try {
    const required = (name: string) => {
      const value = Deno.env.get(name);
      if (!value) throw new Stop(`missing_${name}`);
      return value;
    };
    const connection = required("SUPABASE_DB_URL");
    const project = Deno.args[Deno.args.indexOf("--project") + 1];
    if (!belongsToProject(connection, project)) {
      throw new Stop("database_of_another_project");
    }
    const { default: postgres } = await import("npm:postgres@3.4.5");
    sql = postgres(connection, {
      max: 1,
      prepare: false,
      ssl: "require",
      onnotice: () => {},
    });
    const result = await main(Deno.args, {
      config: {
        cloudName: required("CLOUDINARY_CLOUD_NAME"),
        apiKey: required("CLOUDINARY_API_KEY"),
        apiSecret: required("CLOUDINARY_API_SECRET"),
      },
      store: createStore(sql),
      fetch,
      inspect: exifTool,
      compare: comparePictures,
      now: Date.now,
      sleep: (milliseconds) =>
        new Promise((resolve) => setTimeout(resolve, milliseconds)),
    });
    console.log(JSON.stringify(result, null, 2));
    if ((result as { accepted?: unknown }).accepted === false) {
      Deno.exitCode = 1;
    }
  } catch (error) {
    const code = safeCode(error);
    console.error(code === "usage" ? USAGE : `stopped: ${code}`);
    Deno.exitCode = 1;
  } finally {
    await sql?.end();
  }
}
