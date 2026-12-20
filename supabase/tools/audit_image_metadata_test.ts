import { assertEquals } from "jsr:@std/assert@1";

import {
  auditUrls,
  originalUrl,
  parseUrlList,
  personalMetadataCategories,
  summarize,
} from "./audit_image_metadata.ts";
import { exifTool } from "./verify_cloudinary_image_hygiene.ts";

// CI runs every tool test without ExifTool; this one runs only when granted.
const ignore = Deno.permissions.querySync({ name: "run", command: "exiftool" })
  .state !== "granted";
const fixtures = new URL("./fixtures/cloudinary_hygiene/", import.meta.url);

Deno.test("categories cover location, author, device and capture time", () => {
  assertEquals(
    personalMetadataCategories({
      "GPS:GPSLatitude": 41.5,
      "IFD0:Artist": "Someone",
      "IFD0:Model": "Phone",
      "ExifIFD:DateTimeOriginal": "2024:05:01 10:00:00",
      "File:FileName": "x.jpg",
      "IFD0:Software": "Editor",
    }),
    ["author", "capture_time", "device", "location"],
  );
  assertEquals(
    personalMetadataCategories({ "File:ImageWidth": 10, "IFD0:Artist": "" }),
    [],
  );
  // Personal data only in free text is still flagged.
  assertEquals(
    personalMetadataCategories({
      "IPTC:Caption-Abstract": "Mario, via Roma 1",
    }),
    ["description"],
  );
  assertEquals(
    personalMetadataCategories({ "File:Comment": "Mario", "File:FileSize": 1 }),
    ["description"],
  );
});

Deno.test("Cloudinary URLs are audited on the stored original", () => {
  assertEquals(
    originalUrl(
      "https://res.cloudinary.com/c/image/upload/w_400,c_limit/fl_x/v12/content_submissions/a.webp",
    ),
    "https://res.cloudinary.com/c/image/upload/v12/content_submissions/a.webp",
  );
  const plain = "https://res.cloudinary.com/c/image/upload/v12/a.jpg";
  assertEquals(originalUrl(plain), plain);
  const other = "https://example.org/upload/w_1/v1/a.jpg";
  assertEquals(originalUrl(other), other);
});

Deno.test("URL list ignores header, blanks and duplicates", () => {
  assertEquals(
    parseUrlList(
      'url\n"https://a/1.jpg"\n\nhttps://a/1.jpg\r\nhttps://a/2.jpg\nnot a url\n',
    ),
    ["https://a/1.jpg", "https://a/2.jpg", "not a url"],
  );
});

Deno.test("audit separates personal, clean, unavailable and failed URLs", async () => {
  const records: Record<string, Record<string, unknown>> = {
    "https://a/personal.jpg": { "GPS:GPSLatitude": 1 },
    "https://a/clean.jpg": {},
  };
  const fakeFetch =
    ((url: string) =>
      !url.startsWith("https://")
        ? Promise.reject(new TypeError("invalid URL"))
        : Promise.resolve(
          url.endsWith("missing.jpg")
            ? new Response(null, { status: 404 })
            : url.endsWith("broken.jpg")
            ? new Response(null, { status: 503 })
            : new Response(url),
        )) as unknown as typeof fetch;
  const entries = await auditUrls(
    [
      "https://a/personal.jpg",
      "https://a/clean.jpg",
      "https://a/missing.jpg",
      "https://a/broken.jpg",
      "not a url",
    ],
    fakeFetch,
    (bytes) => Promise.resolve(records[new TextDecoder().decode(bytes)]),
  );
  assertEquals(summarize(entries), {
    total: 5,
    verified: false,
    by_status: { personal: 1, clean: 1, unavailable: 1, error: 2 },
    by_category: { location: 1 },
  });
  // Unchecked URLs alone also block verification.
  assertEquals(summarize(entries.slice(1)).verified, false);
  assertEquals(summarize(entries.slice(1, 2)).verified, true);
});

Deno.test(
  { name: "real ExifTool output of the fixtures", ignore },
  async () => {
    const record = await exifTool(
      await Deno.readFile(new URL("jpeg_small.jpg", fixtures)),
    );
    assertEquals(personalMetadataCategories(record), [
      "author",
      "capture_time",
      "description",
      "device",
      "location",
    ]);
  },
);
