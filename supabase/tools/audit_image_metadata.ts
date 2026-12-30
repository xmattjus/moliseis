// Read-only audit of personal metadata in referenced images. It downloads each
// URL from the public CDN and inspects it with ExifTool. It prints counts only;
// the per-URL list for manual work goes to a local file that must stay private.
import { createHash } from "node:crypto";

type ExifToolRecord = Record<string, unknown>;

type Category =
  | "location"
  | "author"
  | "device"
  | "capture_time"
  | "description"
  | "unreviewed";

// Tag names (after the ExifTool group) that reveal each category.
const TAGS: Record<Exclude<Category, "unreviewed">, RegExp> = {
  location:
    /^(GPS.*|City|Country|CountryCode|Location|LocationCreated|LocationShown|Sub-location|Province-State|State)$/,
  author:
    /^(Artist|Creator|By-line|OwnerName|CameraOwnerName|Copyright|Rights|CopyrightNotice|Author)$/,
  device:
    /^(Make|Model|SerialNumber|BodySerialNumber|LensSerialNumber|InternalSerialNumber|CameraSerialNumber|LensModel|LensMake)$/,
  capture_time:
    /^(DateTimeOriginal|CreateDate|DateCreated|DigitalCreationDate|DateTimeDigitized|SubSecDateTimeOriginal)$/,
  // Free text can hold anything; flagged for manual review.
  description:
    /^(UserComment|ImageDescription|Description|Caption-Abstract|Comment|Title|ObjectName|Headline|Keywords|Subject|XPComment|XPTitle|XPSubject|XPKeywords|XPAuthor)$/,
};

// Technical metadata that a stripped image keeps. Anything else that is not a
// known personal tag is "unreviewed": unknown is never treated as clean.
const TECHNICAL_GROUPS = /^(File|Composite|JFIF|RIFF|GIF|ICC.*)$/;
// Human text inside ICC profiles can name a person; it is reviewed by hand,
// except that of the verified profiles below.
const ICC_TEXT =
  /^(ProfileCopyright|ProfileDescription|ProfileCreator|DeviceManufacturer|DeviceModel|DeviceMfgDesc|DeviceModelDesc|ViewingCondDesc)$/;
/**
 * SHA-256 of whole ICC profiles made by others for any image, of which every
 * byte is known. Their texts name no person. README.md says how each was
 * checked: never add a digest taken only from a stored photo.
 */
const VERIFIED_ICC_PROFILES = [
  // The sRGB profile of Skia, the graphics library of Chromium browsers.
  "12afb4d9953adee0607d347daee5b78b18d6b3cab2d572b88970703f5edb37bc",
  // sRGB-v2-micro.icc of Compact ICC Profiles.
  "0a8a33aea66a6f154a5642ebe168ef287e73265d9f7b51c42a45e6eedbacda7a",
  // The same with 28 instead of 95 as the size of its description. Malformed for
  // ICC, but no byte of it is unknown.
  "2e2c5534933e71678a324eeb44756735baa15ce9ba71a3fda618f9d64c1ba995",
];
/** The only tags that a verified profile exempts. Each profile has them all. */
const VERIFIED_ICC_TEXTS = [
  "ICC-header:DeviceManufacturer",
  "ICC-header:DeviceModel",
  "ICC-header:ProfileCreator",
  "ICC_Profile:ProfileCopyright",
  "ICC_Profile:ProfileDescription",
];
/**
 * The XMP packet that ExifTool writes for an image whose only metadata is this
 * IPTC code, which says that AI took part in the picture. SHA-256 of the whole
 * packet when the version of ExifTool in it is 13.55. README.md says how to make
 * it again. Only the four digits of that version can change.
 */
const VERIFIED_XMP_PACKET = {
  sha256: "017405071491b034c431ed88ae60fa2740a9c35a87d7d3b0c101ee54c460879b",
  size: 2924,
  version: "13.55",
  versionAt: 115,
  source:
    "http://cv.iptc.org/newscodes/digitalsourcetype/compositeWithTrainedAlgorithmicMedia",
};
/** The only tags that the verified packet exempts. */
const VERIFIED_XMP_TAGS = [
  "XMP-iptcExt:DigitalSourceType",
  "XMP-x:XMPToolkit",
];
const TECHNICAL_PNG =
  /^(ImageWidth|ImageHeight|BitDepth|ColorType|Compression|Filter|Interlace|Gamma|SRGBRendering|PixelsPerUnitX|PixelsPerUnitY|PixelUnits|Palette|Transparency|BackgroundColor|WhitePointX|WhitePointY|RedX|RedY|GreenX|GreenY|BlueX|BlueY)$/;

/** Categories of personal metadata present in an ExifTool record. */
export function personalMetadataCategories(
  record: Record<string, unknown>,
): Category[] {
  const tags = Object.keys(TAGS) as Exclude<Category, "unreviewed">[];
  const found = new Set<Category>();
  for (const [key, value] of Object.entries(record)) {
    if (key === "SourceFile") continue;
    const [group, name] = key.includes(":") ? key.split(":", 2) : ["", key];
    // A GIF or JPEG comment is reported under File; the rest of File is not metadata.
    if (
      group === "System" || group === "ExifTool" ||
      (group === "File" && name !== "Comment")
    ) {
      continue;
    }
    if (value === "" || value === null) continue;
    const matched = tags.filter((category) => TAGS[category].test(name));
    for (const category of matched) found.add(category);
    if (
      matched.length === 0 &&
      (!TECHNICAL_GROUPS.test(group) ||
        (group.startsWith("ICC") && ICC_TEXT.test(name))) &&
      !(group === "PNG" && TECHNICAL_PNG.test(name))
    ) {
      found.add("unreviewed");
    }
  }
  return [...found].sort();
}

export type AuditEntry = {
  url: string;
  status:
    | "clean"
    | "personal"
    | "out_of_scope"
    | "unavailable"
    | "unverified"
    | "served"
    | "error";
  categories: Category[];
};

/**
 * An image hotlinked from another site, which this change does not cover. A URL
 * that names Cloudinary in its host, or cloudinary.com anywhere and however
 * escaped, is not: its image can be ours even if the form is odd.
 */
export function isThirdParty(url: string): boolean {
  const { href, hostname, protocol } = new URL(url);
  let text = href;
  for (let previous = ""; previous !== text;) {
    previous = text;
    text = text.replace(
      /%([0-9a-f]{2})/gi,
      (_, code) => String.fromCharCode(parseInt(code, 16)),
    );
  }
  return /^https?:$/.test(protocol) && !hostname.includes("cloudinary") &&
    !/cloudinary\.com/i.test(text);
}

// The image parameters of Cloudinary's transformation reference.
const TRANSFORMATION =
  /^(?:\$\w+|a|ar|b|bl|bo|c|co|cs|d|dl|dn|dpr|dr|e|f|fl|fn|g|h|if|ki|l|o|pg|q|r|t|u|w|x|y|z)_./;
const isTransformation = (segment: string) =>
  segment.split(",").every((part) => TRANSFORMATION.test(part));

/**
 * The URL of the stored original. Cloudinary is certain to return the uploaded
 * bytes only without a transformation and without an extension, which can be a
 * conversion too: a derived image can be clean while its original is not. Only one form is
 * resolved, `/<cloud>/image/upload/<transformations>/<version>/<public ID>`,
 * where transformations need the version. Null for any other: this is not a
 * parser of every Cloudinary URL, and a wrong guess would pass for clean.
 */
export function originalUrl(url: string): string | null {
  const { hostname, pathname } = new URL(url);
  let path: string[];
  try {
    path = pathname.slice(1).split("/").map((part) => decodeURIComponent(part));
  } catch {
    return null;
  }
  const [cloud, type, delivery, ...rest] = path;
  if (
    hostname !== "res.cloudinary.com" || type !== "image" ||
    delivery !== "upload" || path.some((part) => /^$|[/\\%]/.test(part))
  ) return null;
  const version = rest.findIndex((part) => /^v\d+$/.test(part));
  const before = rest.slice(0, Math.max(version, 0));
  if (/^s--[\w-]+--$/.test(before[0] ?? "")) before.shift();
  if (!before.every(isTransformation)) return null;
  const folders = rest.slice(version + 1);
  // One dot at most, before a known format: another could be in the public ID.
  const name = folders.pop()?.match(
    /^([^.]+)(?:\.(?:jpe?g|png|webp|gif|heic|heif|avif|bmp|tiff?))?$/i,
  )?.[1];
  // Cloudinary reads such a first folder as a transformation, or refuses it.
  if (!name || /^(?:[a-z]{1,3}_|\$|s--)|,/i.test(folders[0] ?? "")) return null;
  return "https://res.cloudinary.com/" + [
    cloud,
    type,
    delivery,
    ...(version < 0 ? [] : [rest[version]]),
    ...folders,
    name,
  ].map(encodeURIComponent).join("/");
}

/** ExifTool read the file as an image without an error or warning. */
export function inspectedImage(record: Record<string, unknown>): boolean {
  return String(record["File:MIMEType"] ?? "").startsWith("image/") &&
    record["ExifTool:Error"] === undefined &&
    record["ExifTool:Warning"] === undefined;
}

/** Audits each URL in turn; a download or ExifTool failure never aborts the run. */
export async function auditUrls(
  urls: string[],
  fetchImpl: typeof fetch = fetch,
  inspect: (bytes: Uint8Array) => Promise<Record<string, unknown>> = exifTool,
): Promise<AuditEntry[]> {
  const entries: AuditEntry[] = [];
  for (const url of urls) {
    try {
      if (isThirdParty(url)) {
        entries.push({ url, status: "out_of_scope", categories: [] });
        continue;
      }
      const original = originalUrl(url);
      if (original === null) {
        entries.push({ url, status: "unverified", categories: [] });
        continue;
      }
      // A redirect could lead to something else than the original.
      const response = await fetchImpl(original, {
        cache: "no-store",
        redirect: "manual",
      });
      if (!response.ok) {
        await response.body?.cancel();
        entries.push({
          url,
          status: response.status === 404 ? "unavailable" : "error",
          categories: [],
        });
        continue;
      }
      const record = await inspect(
        new Uint8Array(await response.arrayBuffer()),
      );
      // Clean needs a complete inspection of an image, not just no findings.
      if (!inspectedImage(record)) {
        entries.push({ url, status: "unverified", categories: [] });
        continue;
      }
      const categories = personalMetadataCategories(record);
      entries.push({
        url,
        status: categories.length > 0 ? "personal" : "clean",
        categories,
      });
    } catch {
      entries.push({ url, status: "error", categories: [] });
    }
  }
  return entries;
}

/**
 * Requests each retired URL exactly as it was stored, transformations
 * included: a 404 proves only that this URL is no longer served.
 */
export async function checkRetiredUrls(
  urls: string[],
  fetchImpl: typeof fetch = fetch,
): Promise<AuditEntry[]> {
  const entries: AuditEntry[] = [];
  for (const url of urls) {
    let status: AuditEntry["status"] = "error";
    try {
      // A redirect is not proof that this exact URL stopped being served.
      const response = await fetchImpl(url, {
        cache: "no-store",
        redirect: "manual",
      });
      await response.body?.cancel();
      if (response.status === 404) status = "unavailable";
      else if (response.ok) status = "served";
    } catch {
      // Unknown: not proof of removal.
    }
    entries.push({ url, status, categories: [] });
  }
  return entries;
}

/**
 * The networks that answer for res.cloudinary.com, each with a cache of its own:
 * the host name of one alone, and how its answers name it in `server-timing`.
 */
export const DELIVERY_NETWORKS = [
  { name: "akamai", host: "resa.cloudinary.com", metric: /^akam(ai)?$/ },
  { name: "cloudflare", host: "resc.cloudinary.com", metric: /^cloudflare$/ },
  { name: "fastly", host: "resf.cloudinary.com", metric: /^fastly$/ },
];
const DELIVERY_TIMEOUT_MS = 60_000;

type DeliveryAnswer = {
  /** Null without a complete answer. */
  status: number | null;
  /** The answer comes from the network that was asked, or from any for `res`. */
  expectedNetwork: boolean;
  /** The network that it names, when the list cannot ask it. */
  unknownNetwork: string | null;
  bytes: Uint8Array | null;
};

/** Requests one URL exactly as it is, then at the host name of each network. */
async function requestEverywhere(
  url: string,
  fetchImpl: typeof fetch,
): Promise<DeliveryAnswer[]> {
  const answers: DeliveryAnswer[] = [];
  for (const expected of [undefined, ...DELIVERY_NETWORKS]) {
    try {
      let target = url;
      if (expected) {
        const address = new URL(url);
        // Another host has other caches, which nothing here can ask.
        if (address.hostname !== "res.cloudinary.com") throw new Error("host");
        address.hostname = expected.host;
        target = address.href;
      }
      const response = await fetchImpl(target, {
        cache: "no-store",
        redirect: "manual",
        signal: AbortSignal.timeout(DELIVERY_TIMEOUT_MS),
      });
      const metric = /(?:^|,)\s*cld-([\w-]+)/i
        .exec(response.headers.get("server-timing") ?? "")?.[1].toLowerCase();
      const network = metric === undefined
        ? undefined
        : DELIVERY_NETWORKS.find((known) => known.metric.test(metric));
      const bytes = new Uint8Array(await response.arrayBuffer());
      answers.push({
        status: response.status,
        expectedNetwork: network !== undefined &&
          (expected === undefined || network === expected),
        unknownNetwork: network === undefined ? metric ?? null : null,
        bytes: response.status === 200 ? bytes : null,
      });
    } catch {
      answers.push({
        status: null,
        expectedNetwork: false,
        unknownNetwork: null,
        bytes: null,
      });
    }
  }
  return answers;
}

export type RetiredUrlCheck = {
  outcome: "unavailable" | "reused" | "unresolved";
  /** Statuses only, safe to record and to count. */
  statuses: (number | null)[];
  /** While there is one, a cache that nobody asked can hold the old image. */
  unknownNetworks: string[];
};

const checked = (
  outcome: RetiredUrlCheck["outcome"],
  answers: DeliveryAnswer[],
  others: DeliveryAnswer[] = [],
): RetiredUrlCheck => ({
  outcome,
  statuses: answers.map(({ status }) => status),
  unknownNetworks: [
    ...new Set(
      [...answers, ...others].flatMap(({ unknownNetwork }) =>
        unknownNetwork ?? []
      ),
    ),
  ],
});

/**
 * A retired URL is unavailable only when it answers 404 exactly as stored and on
 * every delivery network. One answer proves nothing about the other caches.
 */
export async function checkRetiredUrlEverywhere(
  url: string,
  fetchImpl: typeof fetch = fetch,
): Promise<RetiredUrlCheck> {
  const answers = await requestEverywhere(url, fetchImpl);
  return checked(
    answers.every(({ status, expectedNetwork }) =>
        status === 404 && expectedNetwork
      )
      ? "unavailable"
      : "unresolved",
    answers,
  );
}

/** What a name holds now, from the Admin API. */
export type CurrentImage = {
  assetId: string;
  version: number;
  format: string;
  etag: string;
};

/**
 * A transformation whose result can depend on who asks, or that only the account
 * can read: two equal requests of it do not have to give the same bytes.
 */
const DEPENDS_ON_REQUEST = /^(?:(?:f|q|dpr|w|h)_auto|t_|\$)/;

/** A version that nobody asked for before, so no cache can hold its answer. */
function unusedVersion(nowSeconds: number, used: string[]): string {
  const first = 1_000_000_000;
  for (;;) {
    const [random] = crypto.getRandomValues(new BigUint64Array(1));
    const version = `v${
      BigInt(first) + random % BigInt(Math.floor(nowSeconds) - first + 1)
    }`;
    if (!used.includes(version)) return version;
  }
}

const sameBytes = (a: Uint8Array | null, b: Uint8Array | null) =>
  a !== null && b !== null && a.length === b.length &&
  a.every((byte, index) => byte === b[index]);

/**
 * Whether retired URLs of one app upload serve a later upload of the same name,
 * and nothing of the old one. The name is the hash of a file, so a user can bring
 * it back; only a name under content_submissions/ has this exception. Every URL
 * stays unresolved unless all of this holds:
 * - the name holds another image than the retired one, which passed its gate;
 * - the stored original of the new image has its `etag` and is clean;
 * - the URL gives, on every network, the bytes of the new image: those audited,
 *   or those of the same rendition under a version that no cache can know;
 * - after the last answer the name still holds the same image.
 */
export async function checkReusedUploadUrls(
  retired: {
    publicId: string;
    assetId: string;
    /** Every point of its gate held, except that its name holds it. */
    gateHeld: boolean;
    urls: string[];
  },
  dependencies: {
    readImage: () => Promise<CurrentImage | null>;
    fetch: typeof fetch;
    inspect: (bytes: Uint8Array) => Promise<Record<string, unknown>>;
    now: () => number;
  },
): Promise<RetiredUrlCheck[]> {
  const { readImage, inspect, now } = dependencies;
  const unresolved = (): RetiredUrlCheck[] =>
    retired.urls.map(() => checked("unresolved", []));
  const originals = new Set(
    retired.urls.map((url) => URL.canParse(url) ? originalUrl(url) : null)
      .map((url) => url?.replace(/\/v\d+(?=\/)/, "")),
  );
  const [unversioned] = originals;
  if (
    !retired.gateHeld ||
    !/^content_submissions\/[0-9a-f]{64}$/.test(retired.publicId) ||
    originals.size !== 1 ||
    !unversioned?.endsWith(`/image/upload/${retired.publicId}`)
  ) return unresolved();

  const image = await readImage();
  if (image === null || image.assetId === retired.assetId) return unresolved();
  let current: Uint8Array | null = null;
  const [audit] = await auditUrls(
    [
      unversioned.replace(
        `/${retired.publicId}`,
        `/v${image.version}/${retired.publicId}`,
      ),
    ],
    (input, init) =>
      dependencies.fetch(input, {
        ...init,
        signal: AbortSignal.timeout(DELIVERY_TIMEOUT_MS),
      }),
    (bytes) => {
      current = bytes;
      return inspect(bytes);
    },
  );
  if (
    audit.status !== "clean" || current === null ||
    createHash("md5").update(current).digest("hex") !== image.etag
  ) return unresolved();

  const results: RetiredUrlCheck[] = [];
  for (const url of retired.urls) {
    const address = new URL(url);
    // Resolved above: transformations, a version or none, then the two parts of
    // the name.
    const [, cloud, type, delivery, ...rest] = address.pathname.split("/");
    const name = rest.splice(-2);
    const version = /^v\d+$/.test(rest.at(-1) ?? "") ? rest.pop()! : "";
    const transformations = rest;
    const extension = /\.(\w+)$/.exec(address.pathname)?.[1].toLowerCase()
      .replace("jpeg", "jpg");
    const served = await requestEverywhere(url, dependencies.fetch);
    let renditions: DeliveryAnswer[] = [];
    let equivalent: (Uint8Array | null)[] = served.map(() => current);
    if (
      transformations.length > 0 ||
      (extension !== undefined && extension !== image.format)
    ) {
      if (
        transformations.flatMap((part) => decodeURIComponent(part).split(","))
          .some((part) =>
            DEPENDS_ON_REQUEST.test(part) || part.startsWith("s--")
          )
      ) {
        results.push(checked("unresolved", served));
        continue;
      }
      address.pathname = [
        "",
        cloud,
        type,
        delivery,
        ...transformations,
        unusedVersion(now() / 1000, [`v${image.version}`, version]),
        ...name,
      ].join("/");
      renditions = await requestEverywhere(address.href, dependencies.fetch);
      equivalent = renditions.map(({ expectedNetwork, bytes }) =>
        expectedNetwork ? bytes : null
      );
    }
    results.push(checked(
      served.every(({ expectedNetwork, bytes }, index) =>
          expectedNetwork && sameBytes(bytes, equivalent[index])
        )
        ? "reused"
        : "unresolved",
      served,
      renditions,
    ));
  }
  // An upload in between has the same bytes, but nobody audited that image.
  const last = await readImage();
  return last?.assetId === image.assetId && last.version === image.version &&
      last.etag === image.etag
    ? results
    : results.map((result) => ({ ...result, outcome: "unresolved" }));
}

export function summarize(
  entries: AuditEntry[],
  expected: AuditEntry["status"] = "clean",
) {
  const byCategory: Record<string, number> = {};
  const byStatus: Record<string, number> = {};
  for (const entry of entries) {
    byStatus[entry.status] = (byStatus[entry.status] ?? 0) + 1;
    for (const category of entry.categories) {
      byCategory[category] = (byCategory[category] ?? 0) + 1;
    }
  }
  const inScope = entries.filter((entry) => entry.status !== "out_of_scope");
  return {
    // Every URL of the list is counted in one status.
    total: entries.length,
    in_scope: inScope.length,
    // Final verification needs every image in scope checked and none personal,
    // or, for retired URLs, every one unavailable. No image in scope proves
    // nothing: compare `total` with the source count.
    verified: inScope.length > 0 &&
      inScope.every((entry) => entry.status === expected),
    by_status: byStatus,
    by_category: byCategory,
  };
}

/**
 * One URL per line; blank lines, a `url` header and duplicates are ignored.
 * Any other line is kept, so an invalid URL is reported as an error.
 */
export function parseUrlList(text: string): string[] {
  const urls = text.split(/\r?\n/).map((line) =>
    line.trim().replace(/^"|"$/g, "")
  )
    .filter((line) => line !== "" && line !== "url");
  return [...new Set(urls)];
}

async function sha256Of(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return [...digest].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/**
 * Whether one reading, with the profile and every tag of these names in the
 * file, holds a verified profile and nothing else. A second profile adds its
 * own, in a group that is numbered or marked as a copy.
 */
export async function isVerifiedIccProfile(
  reading: ExifToolRecord,
): Promise<boolean> {
  const { SourceFile: _, "ICC_Profile:ICC_Profile": profile, ...texts } =
    reading;
  if (
    typeof profile !== "string" || !profile.startsWith("base64:") ||
    Object.keys(texts).sort().join() !== VERIFIED_ICC_TEXTS.join()
  ) return false;
  const bytes = Uint8Array.from(
    atob(profile.slice("base64:".length)),
    (character) => character.charCodeAt(0),
  );
  return VERIFIED_ICC_PROFILES.includes(await sha256Of(bytes));
}

/**
 * Whether the raw output of ExifTool for every XMP packet of a file, then every
 * source type and toolkit of any group, is the verified packet and its two
 * values. Another packet or tag of these names, wherever it is, adds bytes.
 */
export async function isVerifiedXmp(
  output: Uint8Array<ArrayBuffer>,
): Promise<boolean> {
  const { sha256, size, version, versionAt, source } = VERIFIED_XMP_PACKET;
  const text = (from: number, to?: number) =>
    new TextDecoder("utf-8", { ignoreBOM: true }).decode(
      output.subarray(from, to),
    );
  const written = text(versionAt, versionAt + version.length);
  if (
    !/^\d\d\.\d\d$/.test(written) ||
    text(size) !== `${source}Image::ExifTool ${written}`
  ) return false;
  const packet = output.slice(0, size);
  packet.set(new TextEncoder().encode(version), versionAt);
  return await sha256Of(packet) === sha256;
}

async function runExifTool(
  args: string[],
): Promise<Uint8Array<ArrayBuffer>> {
  const output = await new Deno.Command("exiftool", {
    args,
    stdout: "piped",
    stderr: "null",
  }).output();
  if (!output.success) throw new Error("exiftool failed");
  return output.stdout;
}

async function readTags(
  path: string,
  options: string[],
): Promise<ExifToolRecord> {
  const output = await runExifTool(["-j", "-a", "-n", ...options, path]);
  const parsed: unknown = JSON.parse(new TextDecoder().decode(output));
  if (!Array.isArray(parsed) || !parsed[0] || typeof parsed[0] !== "object") {
    throw new Error("exiftool returned an unexpected shape");
  }
  return parsed[0] as ExifToolRecord;
}

/** The tags of an image, without those of a verified ICC profile or XMP packet. */
export async function exifTool(bytes: Uint8Array): Promise<ExifToolRecord> {
  const path = await Deno.makeTempFile({ prefix: "moliseis-audit-" });
  try {
    await Deno.writeFile(path, bytes);
    const record = await readTags(path, ["-G1"]);
    if (VERIFIED_ICC_TEXTS.some((tag) => tag in record)) {
      // Group 4 marks the copies, which JSON would otherwise hide.
      const reading = await readTags(path, [
        "-b",
        "-G1:4",
        "-ICC_Profile",
        ...VERIFIED_ICC_TEXTS.map((tag) => `-${tag.split(":")[1]}`),
      ]);
      if (await isVerifiedIccProfile(reading)) {
        for (const tag of VERIFIED_ICC_TEXTS) {
          if (record[tag] === reading[tag]) delete record[tag];
        }
      }
    }
    if (VERIFIED_XMP_TAGS.every((tag) => tag in record)) {
      // Not as JSON, from which ExifTool removes the NUL bytes.
      const output = await runExifTool([
        "-b",
        "-a",
        "-n",
        "-XMP",
        ...VERIFIED_XMP_TAGS.map((tag) => `-${tag.split(":")[1]}`),
        path,
      ]);
      if (await isVerifiedXmp(output)) {
        for (const tag of VERIFIED_XMP_TAGS) delete record[tag];
      }
    }
    return record;
  } finally {
    await Deno.remove(path);
  }
}

if (import.meta.main) {
  const retired = Deno.args[0] === "--retired";
  const [input, output] = Deno.args.slice(retired ? 1 : 0);
  if (!input || !output) {
    throw new Error(
      "Usage: audit_image_metadata.ts [--retired] <urls.csv> <private-report.json>",
    );
  }
  const urls = parseUrlList(await Deno.readTextFile(input));
  const expected = retired ? "unavailable" : "clean";
  const entries = retired
    ? await checkRetiredUrls(urls)
    : await auditUrls(urls);
  await Deno.writeTextFile(
    output,
    JSON.stringify(
      entries.filter((entry) => entry.status !== expected),
      null,
      2,
    ),
  );
  console.log(JSON.stringify(summarize(entries, expected), null, 2));
}
