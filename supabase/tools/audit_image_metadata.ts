// Read-only audit of personal metadata in referenced images. It downloads each
// URL from the public CDN and inspects it with ExifTool. It prints counts only;
// the per-URL list for manual work goes to a local file that must stay private.
import { exifTool } from "./verify_cloudinary_image_hygiene.ts";

type Category =
  | "location"
  | "author"
  | "device"
  | "capture_time"
  | "description";

// Tag names (after the ExifTool group) that reveal each category.
const TAGS: Record<Category, RegExp> = {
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

/** Categories of personal metadata present in an ExifTool record. */
export function personalMetadataCategories(
  record: Record<string, unknown>,
): Category[] {
  const found = new Set<Category>();
  for (const [key, value] of Object.entries(record)) {
    const [group, name] = key.includes(":") ? key.split(":", 2) : ["", key];
    // A GIF or JPEG comment is reported under File; the rest of File is not metadata.
    if (
      group === "System" || group === "ExifTool" ||
      (group === "File" && name !== "Comment")
    ) {
      continue;
    }
    if (value === "" || value === null) continue;
    for (const category of Object.keys(TAGS) as Category[]) {
      if (TAGS[category].test(name)) found.add(category);
    }
  }
  return [...found].sort();
}

export type AuditEntry = {
  url: string;
  status: "clean" | "personal" | "unavailable" | "error";
  categories: Category[];
};

/**
 * The stored original of a Cloudinary delivery URL: transformations between
 * `/upload/` and the version are dropped, since a derived copy can be clean
 * while the original is not. Other URLs are returned unchanged.
 */
export function originalUrl(url: string): string {
  return url.replace(
    /^(https:\/\/res\.cloudinary\.com\/[^/]+\/image\/upload\/)(?:[^/]+\/)+?(v\d+\/)/,
    "$1$2",
  );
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
      const response = await fetchImpl(originalUrl(url), { cache: "no-store" });
      if (!response.ok) {
        await response.body?.cancel();
        entries.push({
          url,
          status: response.status === 404 ? "unavailable" : "error",
          categories: [],
        });
        continue;
      }
      const categories = personalMetadataCategories(
        await inspect(new Uint8Array(await response.arrayBuffer())),
      );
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

export function summarize(entries: AuditEntry[]) {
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
    // Final verification needs every URL checked and none personal.
    verified: entries.every((entry) => entry.status === "clean"),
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

if (import.meta.main) {
  const [input, output] = Deno.args;
  if (!input || !output) {
    throw new Error(
      "Usage: audit_image_metadata.ts <urls.csv> <private-report.json>",
    );
  }
  const urls = parseUrlList(await Deno.readTextFile(input));
  const entries = await auditUrls(urls);
  await Deno.writeTextFile(
    output,
    JSON.stringify(
      entries.filter((entry) => entry.status !== "clean"),
      null,
      2,
    ),
  );
  console.log(JSON.stringify(summarize(entries), null, 2));
}
