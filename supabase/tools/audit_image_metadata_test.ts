import { assert, assertEquals } from "jsr:@std/assert@1";

import {
  auditUrls,
  checkRetiredUrls,
  exifTool,
  isVerifiedIccProfile,
  isVerifiedXmp,
  originalUrl,
  parseUrlList,
  personalMetadataCategories,
  summarize,
} from "./audit_image_metadata.ts";
import {
  canvasWebp,
  chromiumProfile,
  compactProfile,
  digitalSource,
  exifChunk,
  shortenedCompactProfile,
  webpWith,
  withProfileText,
  xmpPacket,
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
/** Each profile that the audit knows, with its texts as ExifTool reads them. */
const verifiedProfiles = {
  chromium: {
    profile: chromiumProfile,
    sha256: "12afb4d9953adee0607d347daee5b78b18d6b3cab2d572b88970703f5edb37bc",
    texts: ["", "", "", "Google Inc. 2016", "sRGB"],
  },
  compact: {
    profile: compactProfile,
    sha256: "0a8a33aea66a6f154a5642ebe168ef287e73265d9f7b51c42a45e6eedbacda7a",
    texts: ["saws", "ctrl", "hand", "CC0", "uRGB"],
  },
  "compact, shortened": {
    profile: shortenedCompactProfile,
    sha256: "2e2c5534933e71678a324eeb44756735baa15ce9ba71a3fda618f9d64c1ba995",
    texts: ["saws", "ctrl", "hand", "CC0", "uRGB"],
  },
};
const profileTags = [
  "ICC-header:DeviceManufacturer",
  "ICC-header:DeviceModel",
  "ICC-header:ProfileCreator",
  "ICC_Profile:ProfileCopyright",
  "ICC_Profile:ProfileDescription",
];

Deno.test("the profiles of the fixtures are the ones that were verified", async () => {
  for (const [name, { profile, sha256 }] of Object.entries(verifiedProfiles)) {
    const digest = await crypto.subtle.digest(
      "SHA-256",
      profile as Uint8Array<ArrayBuffer>,
    );
    assertEquals(
      [...new Uint8Array(digest)]
        .map((byte) => byte.toString(16).padStart(2, "0")).join(""),
      sha256,
      name,
    );
  }
  // The shortened one differs only in the last byte of one size.
  assertEquals(
    [...compactProfile.keys()].filter((at) =>
      compactProfile[at] !== shortenedCompactProfile[at]
    ),
    [143],
  );
  assertEquals([compactProfile[143], shortenedCompactProfile[143]], [95, 28]);
});

Deno.test("only a whole verified profile, alone, is recognized", async () => {
  const base64 = (bytes: Uint8Array) =>
    `base64:${btoa(String.fromCharCode(...bytes))}`;
  for (const [name, { profile, texts }] of Object.entries(verifiedProfiles)) {
    const verified: Record<string, unknown> = {
      SourceFile: "x",
      "ICC_Profile:ICC_Profile": base64(profile),
      ...Object.fromEntries(profileTags.map((tag, at) => [tag, texts[at]])),
    };
    const withBytes = (bytes: Uint8Array) => ({
      ...verified,
      "ICC_Profile:ICC_Profile": base64(bytes),
    });
    assertEquals(await isVerifiedIccProfile(verified), true, name);

    // Colours, texts, sizes, offsets, reserved bytes: none can change.
    for (const at of profile.keys()) {
      assertEquals(
        await isVerifiedIccProfile(
          withBytes(profile.with(at, profile[at] ^ 1)),
        ),
        false,
        `${name}, byte ${at}`,
      );
    }

    const refused: Record<string, Record<string, unknown>> = {
      "truncated": withBytes(profile.slice(0, -1)),
      "longer": withBytes(new Uint8Array([...profile, 0])),
      "not extracted": { ...verified, "ICC_Profile:ICC_Profile": undefined },
      "a placeholder": {
        ...verified,
        "ICC_Profile:ICC_Profile": "(Binary data 456 bytes)",
      },
      "no tag": { SourceFile: "x" },
      "the profile twice": {
        ...verified,
        "ICC_Profile:Copy1:ICC_Profile": verified["ICC_Profile:ICC_Profile"],
      },
      "a second header without texts": {
        ...verified,
        "ICC-header2:DeviceModel": "",
      },
      "a hidden copy of a text": {
        ...verified,
        "ICC_Profile:Copy1:ProfileCopyright": "Mario Rossi",
      },
      "a tag of another group": { ...verified, "XMP-x:DeviceModel": "ctrl" },
    };
    for (const tag of profileTags) {
      const { [tag]: _, ...rest } = verified;
      refused[`without ${tag}`] = rest;
    }
    for (const [reason, reading] of Object.entries(refused)) {
      assertEquals(
        await isVerifiedIccProfile(reading),
        false,
        `${name}, ${reason}`,
      );
    }
  }
});

Deno.test("without a verified profile its texts are not trusted", () => {
  for (
    const key of [
      "ICC_Profile:ProfileDescription",
      "ICC_Profile:ProfileCopyright",
      "ICC_Profile2:ProfileDescription",
      "ICC-header:DeviceManufacturer",
      "ICC-header:DeviceModel",
      "ICC-header:ProfileCreator",
      "ICC_Profile:DeviceMfgDesc",
      "ICC_Profile:DeviceModelDesc",
      "ICC_Profile:ViewingCondDesc",
      "XMP-x:ProfileDescription",
      "XMP-x:DeviceModel",
      "IFD0:ProfileCopyright",
    ]
  ) {
    for (const value of ["sRGB", "Google Inc. 2016", "uRGB", "CC0", "saws"]) {
      assertEquals(
        personalMetadataCategories({ [key]: value }),
        ["unreviewed"],
        key,
      );
    }
  }
});

Deno.test(
  { name: "real ExifTool: only a verified profile is clean", ignore },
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
    // By-line, in the tag of EXIF for IPTC.
    const iptc = exifChunk(
      0x83bb,
      7,
      new Uint8Array([0x1c, 2, 80, 0, 8, ...encode("SENTINEL")]),
    );
    const cases: [string, Uint8Array, string, string[]][] = [
      ...[compactProfile, shortenedCompactProfile].flatMap((
        compact,
      ): [string, Uint8Array, string, string[]][] => [
        ["compact", webpWith([compact]), "clean", []],
        ["compact, EXIF", webpWith([compact], [artist]), "personal", [
          "author",
        ]],
        ["compact, IPTC", webpWith([compact], [iptc]), "personal", ["author"]],
        ["compact, XMP", webpWith([compact], [xmp]), "personal", [
          "location",
          "unreviewed",
        ]],
        ["compact twice", webpWith([compact, compact]), "personal", [
          "unreviewed",
        ]],
        // Each is verified, but which one an image uses is ambiguous.
        ["compact first", webpWith([compact, profile]), "personal", [
          "unreviewed",
        ]],
        ["compact second", webpWith([profile, compact]), "personal", [
          "unreviewed",
        ]],
        [
          "compact, other in EXIF",
          webpWith([compact], [profileInExif(other)]),
          "personal",
          ["unreviewed"],
        ],
      ]),
      [
        "both compact ones",
        webpWith([compactProfile, shortenedCompactProfile]),
        "personal",
        ["unreviewed"],
      ],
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

/** The compact profile with these bytes at these offsets. */
function changed(...changes: [at: number, bytes: number[]][]): Uint8Array {
  const profile = shortenedCompactProfile.slice();
  for (const [at, bytes] of changes) profile.set(bytes, at);
  return profile;
}

/** The compact profile with this description after its end, and its size. */
function described(description: Uint8Array): Uint8Array {
  const profile = new Uint8Array([...compactProfile, ...description]);
  const view = new DataView(profile.buffer);
  view.setUint32(0, profile.length);
  view.setUint32(136, compactProfile.length);
  view.setUint32(140, description.length);
  return profile;
}

Deno.test(
  { name: "real ExifTool: no other form of the description is clean", ignore },
  async () => {
    const mario = [...encode("Mario")];
    const name = [...encode("uRGB\0")];
    const start = [...encode("desc"), 0, 0, 0, 0, 0, 0, 0, 5];
    const cases: Record<string, Uint8Array> = {
      // The size of the description, where 28 and 95 are verified.
      ...Object.fromEntries(
        [0, 8, 12, 16, 17, 27, 29, 94, 96, 255].map((size) => [
          `size ${size}`,
          changed([143, [size]]),
        ]),
      ),
      "size beyond the end": changed([140, [0, 0, 2, 0]]),
      "largest size": changed([140, [255, 255, 255, 255]]),
      "offset beyond the end": changed([136, [0, 0, 16, 0]]),
      "offset on the copyright": changed([139, [12]]),
      "copyright on the description": changed([150, [0, 240]]),
      "text length too short": changed([251, [3]]),
      "text length too long": changed([251, [200]]),
      "no terminator": changed([256, [88]]),
      "copyright without terminator": changed([279, [88]]),
      "Unicode count": changed([264, [1]]),
      "ScriptCode count": changed([267, [5]]),
      "other description": changed([252, [...encode("Mari")]]),
      "other copyright": changed([276, [...encode("Ma\0")]]),
      "other manufacturer": changed([48, [...encode("Mari")]]),
      "other colour": changed([310, [1]]),
      "other curve": changed([400, [1]]),
      "text after the terminator": described(
        new Uint8Array([...start.with(11, 11), ...name, ...mario, 0]),
      ),
      "Unicode text": described(
        new Uint8Array([
          ...start,
          ...name,
          ...[0, 0, 0, 0, 0, 0, 0, 5],
          ...mario.flatMap((byte) => [0, byte]),
          ...new Uint8Array(70),
        ]),
      ),
      "ScriptCode text": described(
        new Uint8Array([
          ...start,
          ...name,
          ...new Uint8Array(10),
          5,
          ...mario,
          ...new Uint8Array(62),
        ]),
      ),
    };
    await Promise.all(
      Object.entries(cases).map(async ([name, profile]) => {
        const image = webpWith([profile]) as Uint8Array<ArrayBuffer>;
        const [{ status }] = await auditUrls(
          [`${cdn}/v1/a`],
          (() =>
            Promise.resolve(new Response(image))) as unknown as typeof fetch,
        );
        assert(["personal", "unverified"].includes(status), name);
      }),
    );
  },
);

// XMP packet with the IPTC code of a picture made with AI --------------------

const concat = (...parts: Uint8Array[]) =>
  new Uint8Array(parts.flatMap((part) => [...part]));
/** The packet with one text replaced by another. */
const packetWith = (from: string, to: string) => {
  const text = new TextDecoder("utf-8", { ignoreBOM: true })
    .decode(xmpPacket());
  assertEquals(text.split(from).length, 2, from);
  return encode(text.replace(from, () => to));
};

Deno.test("the packet of the fixture is the one that ExifTool 13.55 writes", async () => {
  const digest = async (bytes: Uint8Array<ArrayBuffer>) =>
    [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))]
      .map((byte) => byte.toString(16).padStart(2, "0")).join("");
  assertEquals(xmpPacket().length, 2924);
  assertEquals(
    await digest(xmpPacket()),
    "017405071491b034c431ed88ae60fa2740a9c35a87d7d3b0c101ee54c460879b",
  );
  // Of the other versions, only the version in the packet is different.
  assertEquals(
    await digest(xmpPacket("13.68")),
    "ad61235b0dd1cf19e0a08c1d826aca1b60546cd4d9e87ab69d3619d1c5de9236",
  );
});

Deno.test("only the four digits of the version of a verified packet can vary", async () => {
  const values = (version = "13.55") =>
    encode(`${digitalSource}Image::ExifTool ${version}`);
  const packet = xmpPacket();
  assertEquals(await isVerifiedXmp(concat(packet, values())), true);

  const at = new TextDecoder("latin1").decode(packet).indexOf("13.55");
  const digits = [..."0123456789"].map((digit) => digit.charCodeAt(0));
  for (const position of packet.keys()) {
    const inVersion = position >= at && position < at + 5;
    const accepted = [];
    // Every value in the version, and one other elsewhere: there the digest
    // decides, whatever the value.
    const bytes = inVersion
      ? [...new Uint8Array(256).keys()]
      : [packet[position] ^ 1];
    for (const byte of bytes) {
      const changed = packet.with(position, byte);
      const version = String.fromCharCode(...changed.slice(at, at + 5));
      if (await isVerifiedXmp(concat(changed, values(version)))) {
        accepted.push(byte);
      }
    }
    assertEquals(
      accepted,
      !inVersion ? [] : position === at + 2 ? [packet[position]] : digits,
      `byte ${position}`,
    );
  }

  const refused: Record<string, Uint8Array<ArrayBuffer>> = {
    "nothing": new Uint8Array(),
    "no values": packet,
    "values only": values(),
    "one value": concat(packet, encode(digitalSource)),
    "cut values": concat(packet, values().slice(0, -1)),
    "cut packet": concat(packet.slice(0, -1), values()),
    "longer packet": concat(packet, encode(" "), values()),
    "NUL in the packet": concat(
      packet.slice(0, 2000),
      new Uint8Array(1),
      packet.slice(2000),
      values(),
    ),
    "NUL after the packet": concat(packet, new Uint8Array(1), values()),
    "byte order mark": concat(packet, encode("\uFEFF"), values()),
    "two packets": concat(packet, packet, values()),
    "another toolkit first": concat(
      packet,
      encode(digitalSource + "Mario Rossi"),
      values().slice(digitalSource.length),
    ),
    "another toolkit last": concat(packet, values(), encode("Mario Rossi")),
    "another source": concat(packet, encode("Mario Rossi"), values()),
    "versions that differ": concat(packet, values("13.68")),
    "longer version": concat(xmpPacket("13.555"), values("13.555")),
    "suffix": concat(xmpPacket("13.55 Mario"), values("13.55 Mario")),
    "other digits": concat(xmpPacket("1\u0663.55"), values("1\u0663.55")),
  };
  for (const [name, output] of Object.entries(refused)) {
    assertEquals(await isVerifiedXmp(output), false, name);
  }
});

Deno.test("without a verified packet its tags are not trusted", () => {
  for (
    const key of [
      "XMP-iptcExt:DigitalSourceType",
      "XMP-x:XMPToolkit",
      "XMP-foo:DigitalSourceType",
      "IFD0:DigitalSourceType",
      "PNG:XMPToolkit",
    ]
  ) {
    for (const value of [digitalSource, "Image::ExifTool 13.55"]) {
      assertEquals(
        personalMetadataCategories({ [key]: value }),
        ["unreviewed"],
        key,
      );
    }
  }
});

Deno.test(
  { name: "real ExifTool: only a verified XMP packet is clean", ignore },
  async () => {
    const xmp = (data: Uint8Array): [string, Uint8Array] => ["XMP ", data];
    const image = (...packets: Uint8Array[]) => webpWith([], packets.map(xmp));
    const packet = xmpPacket();
    const only = (body: string) =>
      encode(
        `<x:xmpmeta xmlns:x="adobe:ns:meta/"${body}</x:xmpmeta>`,
      );
    const toolkit = only(` x:xmptk="Mario Rossi">`);
    const city = only(
      `><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" photoshop:City="SENTINEL"/></rdf:RDF>`,
    );
    const otherSource = packetWith(digitalSource, "Mario Rossi");
    const artist = exifChunk(0x013b, 2, encode("SENTINEL\0"));
    const iptc = exifChunk(
      0x83bb,
      7,
      new Uint8Array([0x1c, 2, 80, 0, 8, ...encode("SENTINEL")]),
    );
    const packetInExif = (data: Uint8Array) => exifChunk(0x02bc, 7, data);
    const inside = (text: string) => packetWith(" </rdf:Description>", text);
    const end = " </rdf:Description>";

    const clean: Record<string, Uint8Array> = {
      "verified": image(packet),
      "another version": image(xmpPacket("13.68")),
      "with a verified profile": webpWith([chromiumProfile], [xmp(packet)]),
      "with a compact profile": webpWith([shortenedCompactProfile], [
        xmp(packet),
      ]),
    };
    // The exact categories, where other data is in the image too.
    const personal: Record<string, [Uint8Array, string[]]> = {
      "EXIF": [webpWith([], [xmp(packet), artist]), ["author"]],
      "IPTC": [webpWith([], [xmp(packet), iptc]), ["author"]],
      "a city in a second packet": [image(packet, city), [
        "location",
        "unreviewed",
      ]],
      "a city in the packet": [
        image(inside(
          `  <photoshop:City xmlns:photoshop='http://ns.adobe.com/photoshop/1.0/'>SENTINEL</photoshop:City>\n${end}`,
        )),
        ["location", "unreviewed"],
      ],
      "an unknown profile": [
        webpWith([withProfileText("sRGB", "Mari")], [xmp(packet)]),
        ["unreviewed"],
      ],
      ...Object.fromEntries(
        Object.entries({
          "any toolkit": image(packetWith("Image::ExifTool 13.55", "Mario")),
          "a similar toolkit": image(xmpPacket("13.55 Mario")),
          "a version that is not one": image(xmpPacket("ab.cd")),
          "another source": image(otherSource),
          "another code of IPTC": image(
            packetWith("compositeWithTrained", "trained"),
          ),
          "a longer URI": image(
            packetWith(digitalSource, `${digitalSource}/M`),
          ),
          "a query": image(packetWith(digitalSource, `${digitalSource}?M=1`)),
          "a fragment": image(packetWith(digitalSource, `${digitalSource}#M`)),
          "HTTPS": image(
            packetWith(digitalSource, digitalSource.replace("http", "https")),
          ),
          "another namespace": image(
            packetWith("Iptc4xmpExt/2008-02-29/", "Iptc4xmpExt/Mario/"),
          ),
          "about": image(packetWith("rdf:about=''", "rdf:about='Mario'")),
          "a comment": image(inside(`<!-- Mario Rossi -->${end}`)),
          "CDATA": image(
            packetWith(digitalSource, `<![CDATA[${digitalSource}]]>`),
          ),
          "an instruction": image(inside(`<?note Mario Rossi?>${end}`)),
          "text in the padding": image(
            packetWith("     \n<?xpacket end", "Mario\n<?xpacket end"),
          ),
          "less padding": image(
            packetWith(" \n<?xpacket end", "\n<?xpacket end"),
          ),
          "text after the end": image(concat(packet, encode("Mario Rossi"))),
          "NUL bytes, which JSON hides": image(
            concat(
              packet.slice(0, 2000),
              new Uint8Array(4),
              packet.slice(2000),
            ),
          ),
          "NUL bytes at the end": image(concat(packet, new Uint8Array(4))),
          "twice": image(packet, packet),
          "two versions": image(packet, xmpPacket("13.68")),
          "another first": image(otherSource, packet),
          "another last": image(packet, otherSource),
          "a toolkit first": image(toolkit, packet),
          "a toolkit last": image(packet, toolkit),
          "another in EXIF": webpWith([], [
            xmp(packet),
            packetInExif(otherSource),
          ]),
          "the same in EXIF": webpWith([], [xmp(packet), packetInExif(packet)]),
        }).map(([name, bytes]) => [name, [bytes, ["unreviewed"]]] as const),
      ),
    };
    // ExifTool gives a warning, or reads less: never clean.
    const never: Record<string, Uint8Array> = {
      "a cut packet": image(packet.slice(0, 700)),
      "a cut image": image(packet).slice(0, -900),
      "a packet that is not one": image(packet, encode("Mario Rossi")),
    };

    const audit = async (bytes: Uint8Array) => {
      const [{ status, categories }] = await auditUrls(
        [`${cdn}/v1/a`],
        (() =>
          Promise.resolve(
            new Response(bytes as Uint8Array<ArrayBuffer>),
          )) as unknown as typeof fetch,
      );
      return { status, categories };
    };
    await Promise.all([
      ...Object.entries(clean).map(async ([name, bytes]) =>
        assertEquals(
          await audit(bytes),
          { status: "clean", categories: [] },
          name,
        )
      ),
      ...Object.entries(personal).map(async ([name, [bytes, categories]]) =>
        assertEquals(
          await audit(bytes),
          { status: "personal", categories } as unknown,
          name,
        )
      ),
      ...Object.entries(never).map(async ([name, bytes]) => {
        const { status } = await audit(bytes);
        assert(["personal", "unverified"].includes(status), name);
      }),
    ]);
  },
);
