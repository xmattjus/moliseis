import { assertEquals } from "jsr:@std/assert@1";

import {
  auditUrls,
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
});

Deno.test("URL list ignores header, blanks and duplicates", () => {
  assertEquals(
    parseUrlList(
      'url\n"https://a/1.jpg"\n\nhttps://a/1.jpg\r\nhttps://a/2.jpg\n',
    ),
    ["https://a/1.jpg", "https://a/2.jpg"],
  );
});

Deno.test("audit separates personal, clean, unavailable and failed URLs", async () => {
  const records: Record<string, Record<string, unknown>> = {
    "https://a/personal.jpg": { "GPS:GPSLatitude": 1 },
    "https://a/clean.jpg": {},
  };
  const fakeFetch = ((url: string) =>
    Promise.resolve(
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
    ],
    fakeFetch,
    (bytes) => Promise.resolve(records[new TextDecoder().decode(bytes)]),
  );
  assertEquals(summarize(entries), {
    total: 4,
    by_status: { personal: 1, clean: 1, unavailable: 1, error: 1 },
    by_category: { location: 1 },
  });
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
      "device",
      "location",
    ]);
  },
);
