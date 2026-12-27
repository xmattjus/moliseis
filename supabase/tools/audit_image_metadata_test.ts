import { assertEquals } from "jsr:@std/assert@1";

import {
  auditUrls,
  checkRetiredUrls,
  exifTool,
  originalUrl,
  parseUrlList,
  personalMetadataCategories,
  summarize,
} from "./audit_image_metadata.ts";

// CI runs every tool test without ExifTool; this one runs only when granted.
const ignore = Deno.permissions.querySync({ name: "run", command: "exiftool" })
  .state !== "granted";
const fixtures = new URL("./fixtures/image_metadata/", import.meta.url);

Deno.test("categories cover location, author, device and capture time", () => {
  assertEquals(
    personalMetadataCategories({
      "GPS:GPSLatitude": 41.5,
      "IFD0:Artist": "Someone",
      "IFD0:Model": "Phone",
      "ExifIFD:DateTimeOriginal": "2024:05:01 10:00:00",
      "File:FileName": "x.jpg",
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
  // A tag nobody classified is never clean.
  assertEquals(
    personalMetadataCategories({
      "XMP-iptcCore:CreatorWorkEmail": "mario@example.org",
    }),
    ["unreviewed"],
  );
  assertEquals(personalMetadataCategories({ "IFD0:Software": "Editor" }), [
    "unreviewed",
  ]);
  // What a stripped WebP, PNG, JPEG or GIF keeps is technical.
  assertEquals(
    personalMetadataCategories({
      "File:ImageWidth": 10,
      "Composite:ImageSize": "10 10",
      "RIFF:VP8Version": 0,
      "PNG:ColorType": 2,
      "JFIF:XResolution": 72,
      "GIF:GIFVersion": "89a",
      "ICC_Profile:ColorSpaceData": "RGB",
      "ICC-header:ProfileVersion": "2.1.0",
    }),
    [],
  );
  // Human text in an ICC profile is reviewed, not trusted.
  for (
    const key of [
      "ICC_Profile:ProfileCopyright",
      "ICC_Profile:ProfileDescription",
    ]
  ) {
    assertEquals(personalMetadataCategories({ [key]: "Mario Rossi" }), [
      "unreviewed",
    ], key);
  }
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
  // Without a version the original cannot be told apart.
  assertEquals(
    originalUrl("https://res.cloudinary.com/c/image/upload/w_400/a.jpg"),
    null,
  );
});

Deno.test("URL forms that the database accepts are audited on the same original", () => {
  const original =
    "https://res.cloudinary.com/c/image/upload/v12/content_submissions/a.webp";
  for (
    const url of [
      "https://res.cloudinary.com:443/c/image/upload/w_400/v12/content_submissions/a.webp",
      "https://res.cloudinary.com:/c/image/upload/v12/content_submissions/a.webp",
      "HTTPS://RES.CLOUDINARY.COM/c/image/upload/w_400/v12/content_submissions/a.webp",
      "https://res.cloudinary.com/c/image/upload/s--AbC-_12--/w_400/v12/content_submissions/a.webp",
    ]
  ) assertEquals(originalUrl(url), original, url);
  for (
    const url of [
      "https://res.cloudinary.com:443/c/image/upload/w_400/content_submissions/a.webp",
      "https://res.cloudinary.com/c/image/upload/s--AbC-_12--/w_400/content_submissions/a.webp",
      "https://res.cloudinary.com/c/image/upload/$w_400/content_submissions/a.webp",
    ]
  ) assertEquals(originalUrl(url), null, url);
});

Deno.test("retired URLs are requested exactly as stored", async () => {
  const requested: string[] = [];
  const transformed =
    "https://res.cloudinary.com/demo/image/upload/c_fill,w_200/v1/content_submissions/a.jpg";
  const fake = ((url: string, init?: RequestInit) => {
    assertEquals(init?.redirect, "manual");
    requested.push(url);
    if (url.includes("moved")) {
      return Promise.resolve(
        new Response(null, { status: 302, headers: { location: "/gone" } }),
      );
    }
    const status = url.includes("served")
      ? 200
      : url.includes("down")
      ? 503
      : 404;
    return Promise.resolve(new Response(null, { status }));
  }) as unknown as typeof fetch;
  const entries = await checkRetiredUrls(
    [
      transformed,
      "https://example.test/served.jpg",
      "https://example.test/down.jpg",
      "https://example.test/moved.jpg",
    ],
    fake,
  );
  assertEquals(requested[0], transformed);
  assertEquals(entries.map((entry) => entry.status), [
    "unavailable",
    "served",
    "error",
    "error",
  ]);
  assertEquals(summarize(entries, "unavailable").verified, false);
  assertEquals(summarize(entries.slice(0, 1), "unavailable").verified, true);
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
    "https://a/personal.jpg": {
      "File:MIMEType": "image/jpeg",
      "GPS:GPSLatitude": 1,
    },
    "https://a/clean.jpg": { "File:MIMEType": "image/webp" },
    "https://a/page.html": { "File:MIMEType": "text/html" },
    "https://a/warned.jpg": {
      "File:MIMEType": "image/jpeg",
      "ExifTool:Warning": "Truncated",
    },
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
      "https://res.cloudinary.com/c/image/upload/w_400/a.jpg",
      "https://a/page.html",
      "https://a/warned.jpg",
    ],
    fakeFetch,
    (bytes) => Promise.resolve(records[new TextDecoder().decode(bytes)]),
  );
  assertEquals(summarize(entries), {
    total: 8,
    verified: false,
    by_status: {
      personal: 1,
      clean: 1,
      unavailable: 1,
      error: 2,
      unverified: 3,
    },
    by_category: { location: 1 },
  });
  // Unchecked URLs alone also block verification.
  assertEquals(summarize(entries.slice(1)).verified, false);
  assertEquals(summarize(entries.slice(1, 2)).verified, true);
  assertEquals(summarize([]).verified, false);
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
      "unreviewed",
    ]);
  },
);

Deno.test(
  { name: "fixtures stripped by ExifTool are clean", ignore },
  async () => {
    // HEIC keeps container tags, but stored images are WebP.
    for (
      const file of [
        "jpeg_small.jpg",
        "png_meta.png",
        "webp_meta.webp",
        "gif_meta.gif",
      ]
    ) {
      const path = await Deno.makeTempFile({
        suffix: file.slice(file.indexOf(".")),
      });
      try {
        await Deno.copyFile(new URL(file, fixtures), path);
        const result = await new Deno.Command("exiftool", {
          args: ["-q", "-overwrite_original", "-all=", path],
        }).output();
        assertEquals(result.success, true, file);
        assertEquals(
          personalMetadataCategories(await exifTool(await Deno.readFile(path))),
          [],
          file,
        );
      } finally {
        await Deno.remove(path);
      }
    }
  },
);
