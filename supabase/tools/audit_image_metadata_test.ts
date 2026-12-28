import { assertEquals } from "jsr:@std/assert@1";

import {
  auditUrls,
  checkRetiredUrls,
  exifTool,
  isVerifiedIccProfile,
  originalUrl,
  parseUrlList,
  personalMetadataCategories,
  summarize,
} from "./audit_image_metadata.ts";
import {
  canvasWebp,
  chromiumProfile,
  exifChunk,
  webpWith,
  withProfileText,
} from "./audit_image_metadata_fixtures.ts";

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

const cdn = "https://res.cloudinary.com/c/image/upload";

Deno.test("Cloudinary URLs are audited on the stored original", () => {
  const upload = `content_submissions/${"a".repeat(64)}`;
  const copy = "submissions/0f8fad5b-d9cb-469f-a165-70867728950e";
  for (
    const [url, original] of [
      // An extension is a conversion, so it is dropped like a transformation.
      [`${cdn}/v12/random.jpg`, `${cdn}/v12/random`],
      [`${cdn}/v12/random`, `${cdn}/v12/random`],
      [`${cdn}/fl_force_strip/v12/random.webp`, `${cdn}/v12/random`],
      [`${cdn}/random.JPG`, `${cdn}/random`],
      [`${cdn}/v12/img_0001.jpg`, `${cdn}/v12/img_0001`],
      [`${cdn}/v12/${upload}.jpg`, `${cdn}/v12/${upload}`],
      [`${cdn}/${upload}.jpg`, `${cdn}/${upload}`],
      [`${cdn}/v12/${copy}.webp`, `${cdn}/v12/${copy}`],
      [`${cdn}/w_400,c_limit/f_auto/v12/${copy}.webp`, `${cdn}/v12/${copy}`],
      [`${cdn}/s--AbC-_12--/$w_4/w_$w/v12/${copy}.webp`, `${cdn}/v12/${copy}`],
      [`${cdn}/w%5F400/v12/random.jpg`, `${cdn}/v12/random`],
      [`${cdn}/v12/random.jpg?_a=x#f`, `${cdn}/v12/random`],
      [
        `${cdn}/v12/Castello%20di%20Citt%C3%A0/a.b/uno.jpg`,
        `${cdn}/v12/Castello%20di%20Citt%C3%A0/a.b/uno`,
      ],
      // Forms that the database accepts.
      [
        `https://res.cloudinary.com:443/c/image/upload/w_400/v12/${upload}.webp`,
        `${cdn}/v12/${upload}`,
      ],
      [
        `HTTPS://RES.CLOUDINARY.COM:/c/image/upload/v12/${upload}.webp`,
        `${cdn}/v12/${upload}`,
      ],
    ]
  ) assertEquals(originalUrl(url), original, url);
});

/** Cloudinary URLs whose stored original cannot be told for certain. */
const unresolved = [
  // Root path and SEO URLs, other types and other delivery hosts.
  "https://res.cloudinary.com/c/random.webp",
  "https://res.cloudinary.com/c/w_400/v12/random.jpg",
  "https://res.cloudinary.com/c/images/w_400/random/title.jpg",
  "https://res.cloudinary.com/c/iu/v12/random.jpg",
  "https://res.cloudinary.com/c/image/private/v12/random.jpg",
  "https://res.cloudinary.com/c/image/fetch/https://example.test/a.jpg",
  "https://res.cloudinary.com/c/video/upload/v12/random.jpg",
  "https://c-res.cloudinary.com/image/upload/v12/random.jpg",
  "https://res.cloudinary.com./c/image/upload/v12/random.jpg",
  "https://cloudinary.example.test/c/image/upload/v12/random.jpg",
  // A transformation without a version, or after it: Cloudinary applies both.
  `${cdn}/w_400/random.jpg`,
  `${cdn}/w%5F400/random`,
  `${cdn}/s--AbC-_12--/w_400/random.jpg`,
  `${cdn}/s--AbC-_12--/random.jpg`,
  `${cdn}/$w_400/random.jpg`,
  `${cdn}/v12/w_400/random.jpg`,
  `${cdn}/v12/w%5F400/random`,
  `${cdn}//w_400/random.jpg`,
  `${cdn}/w%255F400/v12/random.jpg`,
  // A folder is not a transformation, so the version is not where it seems.
  `${cdn}/my_folder/v12/random.jpg`,
  `${cdn}/folder/v12/random.jpg`,
  // A dot can belong to the public ID.
  `${cdn}/v12/random.jpg.webp`,
  `${cdn}/v12/random.v2`,
  `${cdn}/v12/`,
  // Another site that shows a Cloudinary image.
  `https://example.test/?u=${cdn}/v12/random.jpg`,
  `https://example.test/?u=${encodeURIComponent(`${cdn}/v12/random.jpg`)}`,
  `https://example.test/?u=${
    encodeURIComponent(encodeURIComponent(`${cdn}/v12/random.jpg`))
  }`,
];

Deno.test("a clean derived image never verifies its original", async () => {
  // Like Cloudinary: only a bare URL returns the stored bytes, a JPEG here.
  const requested: string[] = [];
  const cloudinary = ((url: string, init?: RequestInit) => {
    requested.push(url);
    assertEquals(init?.redirect, "manual");
    return Promise.resolve(
      new Response(url === `${cdn}/v12/random` ? "original" : "derived"),
    );
  }) as unknown as typeof fetch;
  const inspect = (bytes: Uint8Array) =>
    Promise.resolve<Record<string, unknown>>(
      new TextDecoder().decode(bytes) === "original"
        ? { "File:MIMEType": "image/jpeg", "GPS:GPSLatitude": 41.5 }
        : { "File:MIMEType": "image/webp" },
    );
  const derived = [
    `${cdn}/v12/random.webp`,
    `${cdn}/fl_force_strip/v12/random.webp`,
    `${cdn}/f_webp,w_400/v12/random`,
  ];
  const entries = await auditUrls(derived, cloudinary, inspect);
  assertEquals(entries.map((entry) => entry.status), [
    "personal",
    "personal",
    "personal",
  ]);
  assertEquals([...new Set(requested)], [`${cdn}/v12/random`]);
  assertEquals(summarize(entries).verified, false);

  requested.length = 0;
  for (const url of unresolved) {
    const result = await auditUrls([url], cloudinary, inspect);
    assertEquals(result[0].status, "unverified", url);
    assertEquals(summarize(result).verified, false, url);
  }
  assertEquals(requested, []);
});

Deno.test("only images certainly outside Cloudinary are out of scope", async () => {
  const never = (() => {
    throw new Error("an image out of scope was requested");
  }) as unknown as typeof fetch;
  const thirdParty = [
    "https://example.test/not-cloudinary.jpg",
    "http://example.test/a.jpg",
    "https://www.citt\u00e0.example.test/foto.jpg",
    "https://example.test/cloudinary-backup/submissions/a.jpg",
  ];
  const entries = await auditUrls(thirdParty, never);
  // Counted, told apart from clean, and never enough to verify on their own.
  assertEquals(summarize(entries), {
    total: 4,
    in_scope: 0,
    verified: false,
    by_status: { out_of_scope: 4 },
    by_category: {},
  });

  const mixed = await auditUrls(
    [...thirdParty, `${cdn}/v12/random.jpg`],
    (() => Promise.resolve(new Response("x"))) as unknown as typeof fetch,
    () => Promise.resolve({ "File:MIMEType": "image/webp" }),
  );
  assertEquals(summarize(mixed), {
    total: 5,
    in_scope: 1,
    verified: true,
    by_status: { out_of_scope: 4, clean: 1 },
    by_category: {},
  });

  for (const url of ["not a url", "https://", "data:image/png;base64,AA=="]) {
    const invalid = await auditUrls([url], never);
    assertEquals(invalid[0].status === "out_of_scope", false, url);
    assertEquals(summarize([...mixed, ...invalid]).verified, false, url);
  }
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
  // One URL alone verifies: the runbook also requires all three forms.
  const gone = summarize(entries.slice(0, 1), "unavailable");
  assertEquals([gone.total, gone.verified], [1, true]);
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
    [`${cdn}/v1/personal`]: {
      "File:MIMEType": "image/jpeg",
      "GPS:GPSLatitude": 1,
    },
    [`${cdn}/v1/clean`]: { "File:MIMEType": "image/webp" },
    [`${cdn}/v1/page`]: { "File:MIMEType": "text/html" },
    [`${cdn}/v1/warned`]: {
      "File:MIMEType": "image/jpeg",
      "ExifTool:Warning": "Truncated",
    },
  };
  const fakeFetch =
    ((url: string) =>
      url.endsWith("offline")
        ? Promise.reject(new TypeError("network error"))
        : Promise.resolve(
          url.endsWith("missing")
            ? new Response(null, { status: 404 })
            : url.endsWith("broken")
            ? new Response(null, { status: 503 })
            : url.endsWith("moved")
            ? new Response(null, { status: 302, headers: { location: "/x" } })
            : new Response(url),
        )) as unknown as typeof fetch;
  const entries = await auditUrls(
    [
      `${cdn}/v1/personal.jpg`,
      `${cdn}/v1/clean.jpg`,
      `${cdn}/v1/missing.jpg`,
      `${cdn}/v1/broken.jpg`,
      "not a url",
      `${cdn}/v1/offline.jpg`,
      `${cdn}/v1/moved.jpg`,
      "https://res.cloudinary.com/c/image/upload/w_400/a.jpg",
      `${cdn}/v1/page.jpg`,
      `${cdn}/v1/warned.jpg`,
    ],
    fakeFetch,
    (bytes) => Promise.resolve(records[new TextDecoder().decode(bytes)]),
  );
  assertEquals(summarize(entries), {
    total: 10,
    in_scope: 10,
    verified: false,
    by_status: {
      personal: 1,
      clean: 1,
      unavailable: 1,
      error: 4,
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
        "gif_animated.gif",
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

// Text of ICC profiles --------------------------------------------------------

const encode = (text: string) => new TextEncoder().encode(text);

Deno.test("the profile of the fixture is the one that was observed", async () => {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    chromiumProfile as Uint8Array<ArrayBuffer>,
  );
  assertEquals(
    [...new Uint8Array(digest)].map((byte) =>
      byte.toString(16).padStart(2, "0")
    )
      .join(""),
    "12afb4d9953adee0607d347daee5b78b18d6b3cab2d572b88970703f5edb37bc",
  );
});

Deno.test("only the whole verified profile, alone, is recognized", async () => {
  const base64 = (bytes: Uint8Array) =>
    `base64:${btoa(String.fromCharCode(...bytes))}`;
  const verified = {
    SourceFile: "x",
    "ICC_Profile:ICC_Profile": base64(chromiumProfile),
    "ICC_Profile:ProfileCopyright": "Google Inc. 2016",
    "ICC_Profile:ProfileDescription": "sRGB",
  };
  assertEquals(await isVerifiedIccProfile(verified), true);

  const refused: Record<string, Record<string, unknown>> = {
    "the same texts, one other byte": {
      ...verified,
      "ICC_Profile:ICC_Profile": base64(
        chromiumProfile.with(67, chromiumProfile[67] ^ 1),
      ),
    },
    "truncated": {
      ...verified,
      "ICC_Profile:ICC_Profile": base64(chromiumProfile.slice(0, -1)),
    },
    "not extracted": { ...verified, "ICC_Profile:ICC_Profile": undefined },
    "a placeholder": {
      ...verified,
      "ICC_Profile:ICC_Profile": "(Binary data 456 bytes)",
    },
    "no tag": { SourceFile: "x" },
    "one text only": {
      "ICC_Profile:ICC_Profile": verified["ICC_Profile:ICC_Profile"],
      "ICC_Profile:ProfileCopyright": "Google Inc. 2016",
    },
    "the profile twice": {
      ...verified,
      "ICC_Profile:Copy1:ICC_Profile": verified["ICC_Profile:ICC_Profile"],
    },
    "the texts of a second profile": {
      ...verified,
      "ICC_Profile2:ProfileDescription": "sRGB",
    },
    "a hidden copy of a text": {
      ...verified,
      "ICC_Profile:Copy1:ProfileCopyright": "Mario Rossi",
    },
    "a text of another group": {
      ...verified,
      "XMP-x:ProfileDescription": "sRGB",
    },
  };
  for (const [name, reading] of Object.entries(refused)) {
    assertEquals(await isVerifiedIccProfile(reading), false, name);
  }
});

Deno.test("without a verified profile its texts are not trusted", () => {
  for (
    const key of [
      "ICC_Profile:ProfileDescription",
      "ICC_Profile:ProfileCopyright",
      "ICC_Profile2:ProfileDescription",
      "XMP-x:ProfileDescription",
      "IFD0:ProfileCopyright",
    ]
  ) {
    for (const value of ["sRGB", "Google Inc. 2016"]) {
      assertEquals(
        personalMetadataCategories({ [key]: value }),
        ["unreviewed"],
        key,
      );
    }
  }
});

Deno.test(
  { name: "real ExifTool: only the verified profile is clean", ignore },
  async () => {
    const profile = chromiumProfile;
    const other = withProfileText("sRGB", "Mari");
    const sameTexts = profile.with(67, profile[67] ^ 1); // rendering intent
    const artist = exifChunk(0x013b, 2, encode("SENTINEL\0"));
    const profileInExif = (data: Uint8Array) => exifChunk(0x8773, 7, data);
    const xmp: [string, Uint8Array] = [
      "XMP ",
      encode(
        `<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" photoshop:City="SENTINEL" photoshop:Instructions="SENTINEL"/></rdf:RDF></x:xmpmeta>`,
      ),
    ];
    const cases: [string, Uint8Array, string, string[]][] = [
      ["verified", canvasWebp, "clean", []],
      ["rebuilt", webpWith([profile]), "clean", []],
      ["no profile", webpWith([]), "clean", []],
      ["same texts", webpWith([sameTexts]), "personal", ["unreviewed"]],
      ["other text", webpWith([other]), "personal", ["unreviewed"]],
      ["with EXIF", webpWith([profile], [artist]), "personal", ["author"]],
      ["with XMP", webpWith([profile], [xmp]), "personal", [
        "location",
        "unreviewed",
      ]],
      ["twice", webpWith([profile, profile]), "personal", ["unreviewed"]],
      ["other second", webpWith([profile, other]), "personal", ["unreviewed"]],
      ["other first", webpWith([other, profile]), "personal", ["unreviewed"]],
      [
        "other in EXIF",
        webpWith([profile], [profileInExif(other)]),
        "personal",
        ["unreviewed"],
      ],
      // A warning is never clean, whatever the profile.
      ["short profile", webpWith([profile.slice(0, 300)]), "unverified", []],
      [
        "longer profile",
        webpWith([new Uint8Array([...profile, ...encode("SENTINEL")])]),
        "unverified",
        [],
      ],
      [
        "broken second",
        webpWith([profile, encode("SENTINEL")]),
        "unverified",
        [],
      ],
      ["cut image", canvasWebp.slice(0, -20), "unverified", []],
    ];
    for (const [name, bytes, status, categories] of cases) {
      const url = `${cdn}/v1/a`;
      assertEquals(
        await auditUrls(
          [url],
          (() =>
            Promise.resolve(
              new Response(bytes as Uint8Array<ArrayBuffer>),
            )) as unknown as typeof fetch,
        ),
        [{ url, status, categories }],
        name,
      );
    }
    // Nothing else is taken out of the record.
    const record = await exifTool(canvasWebp);
    assertEquals(record["ICC-header:ProfileVersion"], 1072);
    assertEquals("ICC_Profile:MediaWhitePoint" in record, true);
    assertEquals("ICC_Profile:ProfileCopyright" in record, false);
    assertEquals("ICC_Profile:ProfileDescription" in record, false);
  },
);
