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
    | "unavailable"
    | "unverified"
    | "served"
    | "error";
  categories: Category[];
};

/**
 * The stored original of a Cloudinary delivery URL: transformations between
 * `/upload/` and the version are dropped, since a derived copy can be clean
 * while the original is not. Null when a transformation or a signature has no
 * version after it, so the original cannot be told apart. Other URLs are
 * returned unchanged.
 */
export function originalUrl(url: string): string | null {
  // Parsed, so a port or upper case cannot hide a transformation.
  const { hostname, origin, pathname, search } = new URL(url);
  const match = hostname === "res.cloudinary.com" &&
    pathname.match(/^(\/[^/]+\/image\/upload\/)(.+)$/);
  if (!match) return url;
  const [, delivery, rest] = match;
  const versioned = rest.match(/^(?:[^/]+\/)*?(v\d+\/.+)$/);
  if (!versioned && /^(?:[a-z]{1,3}_|s--|\$)/.test(rest)) return null;
  return `${origin}${delivery}${versioned?.[1] ?? rest}${search}`;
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
      const original = originalUrl(url);
      if (original === null) {
        entries.push({ url, status: "unverified", categories: [] });
        continue;
      }
      const response = await fetchImpl(original, { cache: "no-store" });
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
  return {
    total: entries.length,
    // Final verification needs every URL checked and none personal, or,
    // for retired URLs, every one unavailable.
    // An empty list proves nothing: compare `total` with the source count.
    verified: entries.length > 0 &&
      entries.every((entry) => entry.status === expected),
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
