// Read-only audit of personal metadata in referenced images. It downloads each
// URL from the public CDN and inspects it with ExifTool. It prints counts only;
// the per-URL list for manual work goes to a local file that must stay private.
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
// Human text inside ICC profiles can name a person; it is reviewed by hand.
const ICC_TEXT =
  /^(ProfileCopyright|ProfileDescription|ProfileCreator|DeviceManufacturer|DeviceModel|DeviceMfgDesc|DeviceModelDesc|ViewingCondDesc)$/;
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
function isThirdParty(url: string): boolean {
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

export async function exifTool(bytes: Uint8Array): Promise<ExifToolRecord> {
  const path = await Deno.makeTempFile({ prefix: "moliseis-audit-" });
  try {
    await Deno.writeFile(path, bytes);
    const output = await new Deno.Command("exiftool", {
      args: ["-j", "-a", "-G1", "-n", path],
      stdout: "piped",
      stderr: "null",
    }).output();
    if (!output.success) throw new Error("exiftool failed");
    const parsed: unknown = JSON.parse(new TextDecoder().decode(output.stdout));
    if (!Array.isArray(parsed) || !parsed[0] || typeof parsed[0] !== "object") {
      throw new Error("exiftool returned an unexpected shape");
    }
    return parsed[0] as ExifToolRecord;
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
