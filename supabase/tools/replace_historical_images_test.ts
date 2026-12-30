import { assert, assertEquals } from "jsr:@std/assert@1";

import { checkRetiredUrls, exifTool } from "./audit_image_metadata.ts";
import {
  canvasWebp,
  chromiumProfile,
} from "./audit_image_metadata_fixtures.ts";
import {
  belongsToProject,
  comparePictures,
  type Comparison,
  isNamedInText,
  judgeComparison,
  lookAt,
  main,
  type Manifest,
  provenance,
  safeCode,
} from "./replace_historical_images.ts";
import {
  delivery,
  encodeImage,
  type FakeImage,
  gps,
  type Request,
  withWorld,
  type World,
} from "./replace_historical_images_fixtures.ts";

const digest = (letter: string) => letter.repeat(64);
const upload = (letter: string) => `content_submissions/${digest(letter)}`;
const root = "SENTINELroot1";
const photo = (label: string, tags: FakeImage["tags"] = gps): FakeImage => ({
  label,
  tags,
});

/** One flagged root image in the catalogue and one upload of a submission. */
function smallWorld({ cloudinary, database }: World) {
  cloudinary.add(root, photo("root"));
  cloudinary.add(upload("a"), photo("upload"));
  const media = database.add(
    "media",
    "place:1",
    cloudinary.url(root, "jpg"),
  );
  const asset = database.add(
    "submissions_assets",
    database.submission(1, "rejected"),
    cloudinary.url(upload("a"), "jpg"),
  );
  return { media, asset };
}

const holders = (manifest: Manifest) =>
  manifest.originals.flatMap(({ public_id, holders }) =>
    holders.map(({ key, rows }) => ({
      name: public_id,
      key,
      rows: rows.map(({ id }) => id),
    }))
  );
/** Changes the manifest of both folders, as nothing in the tool does. */
async function editManifest(world: World, change: (body: Manifest) => void) {
  const body = await world.manifest();
  change(body);
  const hash = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(JSON.stringify(body)),
  );
  const sha256 = [...new Uint8Array(hash)].map((byte) =>
    byte.toString(16).padStart(2, "0")
  ).join("");
  for (const folder of world.folders) {
    await Deno.writeTextFile(
      `${folder}/manifest.json`,
      JSON.stringify({ version: 1, sha256, body }),
    );
  }
}
const exists = (path: string) => Deno.stat(path).then(() => true, () => false);
const changes = ({ cloudinary }: World) =>
  cloudinary.count("upload") + cloudinary.count("destroy");

// plan -----------------------------------------------------------------------

Deno.test("the plan holds every reference, whatever its status or visibility", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    cloudinary.pageSize = 2;
    cloudinary.add(upload("a"), photo("shared"));
    cloudinary.add(upload("b"), { label: "clean upload" });
    cloudinary.add(root, photo("root"));
    cloudinary.add("SENTINELclean", { label: "clean root" });
    cloudinary.add("SENTINELunused", photo("nobody uses it"));
    const copy = `submissions/${crypto.randomUUID()}`;
    cloudinary.add(copy, { label: "copy", mime: "image/webp" });

    // Two submissions share an original, and one of them was promoted.
    const promoted = database.submission(1, "accepted", "place:7");
    const pending = database.submission(2, "pending");
    const rejected = database.submission(3, "rejected");
    const add = database.add.bind(database);
    const first = add(
      "submissions_assets",
      promoted,
      cloudinary.url(upload("a"), "jpg"),
    );
    // The same image with another extension and with a transformation.
    const published = add(
      "media",
      "place:7",
      cloudinary.url(upload("a"), "webp"),
      { deleted: true },
    );
    const second = add(
      "submissions_assets",
      pending,
      cloudinary.url(upload("a"), "", "w_400"),
    );
    const refused = add(
      "submissions_assets",
      rejected,
      cloudinary.url(upload("b"), "jpg"),
    );
    const catalogue = [
      add("media", "event:9", cloudinary.url(root, "jpg")),
      add("media", "place:8", cloudinary.url(root, "jpg"), { deleted: true }),
    ];
    // The place of the submission also shows a root image that it never had.
    const other = add("media", "place:7", cloudinary.url(root, "jpg"));
    add("media", "place:8", cloudinary.url("SENTINELclean", "jpg"));
    add("media", "place:8", cloudinary.url(copy, "webp"));
    add("media", "place:8", "https://example.test/hotlink.jpg");

    const summary = await world.run("plan");
    assertEquals(
      {
        references: summary.references,
        distinct_urls: summary.distinct_urls,
        hotlinks: summary.hotlinks,
        in_scope: summary.in_scope,
        referenced_images: summary.referenced_images,
        stored_images: summary.stored_images,
        originals: summary.originals,
        uploads: summary.uploads,
        holders: summary.holders,
        rows: summary.rows,
        audited: summary.audited,
        blocked: summary.blocked,
      },
      {
        references: 10,
        distinct_urls: 8,
        hotlinks: 1,
        in_scope: 9,
        referenced_images: 5,
        stored_images: 6,
        originals: 3,
        uploads: 2,
        holders: 5,
        rows: { media: 4, submissions_assets: 3 },
        audited: { clean: 3, personal: 2 },
        blocked: {},
      },
    );
    const manifest = await world.manifest();
    assertEquals(holders(manifest), [
      { name: root, key: "catalogue", rows: catalogue.map(({ id }) => id) },
      { name: root, key: promoted, rows: [other.id] },
      { name: upload("a"), key: promoted, rows: [first.id, published.id] },
      { name: upload("a"), key: pending, rows: [second.id] },
      { name: upload("b"), key: rejected, rows: [refused.id] },
    ]);

    // Every form of the retired URLs, and the exact text of the stored ones.
    const { version } = cloudinary.images.get(upload("a"))!;
    const shared = manifest.originals[1];
    assertEquals(
      shared.urls.map(({ url, delivered }) => [
        url.replace(`${delivery}/`, "").replace(upload("a"), "name"),
        delivered,
      ]).sort(),
      [
        ["name", false],
        ["name.jpg", false],
        [`v${version}/name`, false],
        [`v${version}/name.jpg`, true],
        [`v${version}/name.webp`, true],
        [`w_400/v${version}/name`, true],
      ],
    );
    // Both folders hold the files, whose digests Cloudinary confirmed.
    for (const folder of world.folders) {
      assertEquals(
        await Deno.readFile(`${folder}/${shared.original.file}`),
        cloudinary.images.get(upload("a"))!.bytes,
      );
    }
    assertEquals(await world.manifest(1), manifest);
    assertEquals(changes(world), 0);
    assertEquals(world.database.replacements, []);
  });
});

Deno.test("the provenance has the rights and never the position or the device", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    cloudinary.add(root, {
      label: "root",
      tags: {
        ...gps,
        "IFD0:Artist": "SENTINEL author",
        "IFD0:Model": "SENTINEL camera",
        "ExifIFD:OwnerName": "SENTINEL owner of the camera",
        "ExifIFD:DateTimeOriginal": "SENTINEL time",
        "IPTC:SpecialInstructions": "FBMD0123",
        "XMP-xmpRights:UsageTerms": "SENTINEL terms",
        "ICC_Profile:ProfileCopyright": "SENTINEL profile",
      },
    }, { tags: ["a tag"], context: { caption: "a caption" } });
    const { id, url } = database.add(
      "media",
      "place:1",
      cloudinary.url(root, "jpg"),
    );
    await world.run("plan");
    const read = async () =>
      JSON.parse(
        await Deno.readTextFile(`${world.folders[1]}/provenance.json`),
      );
    const [extract] = (await read()).originals;
    assertEquals(extract.fields, {
      "IFD0:Artist": "SENTINEL author",
      "ExifIFD:OwnerName": "SENTINEL owner of the camera",
      "IPTC:SpecialInstructions": "FBMD0123",
      "XMP-xmpRights:UsageTerms": "SENTINEL terms",
    });
    assertEquals([extract.name, extract.fbmd, extract.tags, extract.context], [
      root,
      true,
      ["a tag"],
      { caption: "a caption" },
    ]);
    const row = extract.holders[0].rows[0];
    assertEquals([row.table, row.id, row.url, row.new_url], [
      "media",
      id,
      url,
      null,
    ]);
    await world.run("replace", "--execute");
    assertEquals(
      (await read()).originals[0].holders[0].rows[0].new_url,
      database.rows[0].url,
    );
  });
});

Deno.test("the plan stops as a whole, with no manifest", async () => {
  const cases: [string, (world: World) => void, string][] = [
    ["a failed page", ({ cloudinary }) => {
      cloudinary.pageSize = 1;
      let pages = 0;
      cloudinary.fault = ({ kind }) =>
        kind === "listing" && ++pages === 2
          ? new Response(null, { status: 500 })
          : undefined;
    }, "cloudinary_http_500"],
    ["a cursor that does not end", ({ cloudinary }) => {
      cloudinary.fault = ({ kind }) =>
        kind === "listing"
          ? Response.json({ resources: [], next_cursor: "same" }, {
            headers: {
              "x-featureratelimit-remaining": "400",
              "x-featureratelimit-reset": "Wed, 30 Dec 2026 15:00:00 GMT",
            },
          })
          : undefined;
    }, "cloudinary_cursor"],
    ["a row that is not counted", ({ database }) => {
      database.hiddenRows = 1;
    }, "counts_differ"],
    ["an image that is not stored", ({ cloudinary }) => {
      cloudinary.images.delete(root);
    }, "reference_not_stored"],
    ["another version", ({ database }) => {
      database.rows[0].url = `${delivery}/v12/${root}.jpg`;
    }, "version_differs"],
    ["no version", ({ database }) => {
      database.rows[0].url = `${delivery}/${root}.jpg`;
    }, "version_differs"],
    ["a form that is not resolved", ({ database }) => {
      database.rows[0].url =
        `https://res.cloudinary.com/test/image/fetch/v1/${root}`;
    }, "reference_ambiguous"],
    ["a URL that the database finds ambiguous", ({ database }) => {
      database.rows[0].ambiguous = true;
    }, "reference_ambiguous"],
    ["another account", ({ database }) => {
      database.rows[0].url = database.rows[0].url.replace("/test/", "/other/");
    }, "reference_to_another_account"],
    ["a copy of 2A that is not clean", ({ cloudinary, database }) => {
      const copy = `submissions/${crypto.randomUUID()}`;
      cloudinary.add(copy, photo("copy"));
      database.add("media", "place:3", cloudinary.url(copy, "webp"));
    }, "copy_not_clean"],
    ["an original that cannot be read", ({ cloudinary }) => {
      cloudinary.fault = ({ kind }) =>
        kind === "delivery" ? new Response(null, { status: 503 }) : undefined;
    }, "original_not_read"],
    ["an original without etag", ({ cloudinary }) => {
      const { fetch } = cloudinary;
      cloudinary.fetch = async (input, init) => {
        const response = await fetch(input, init);
        if (!String(input).includes("media_metadata")) return response;
        const { etag: _, ...body } = await response.json();
        return Response.json(body, { headers: response.headers });
      };
    }, "cloudinary_etag_missing"],
    ["an image replaced during the plan", ({ cloudinary }) => {
      cloudinary.before = ({ kind }) => {
        if (kind !== "details") return;
        const { bytes, version } = cloudinary.images.get(root)!;
        cloudinary.add(root, bytes, { version });
      };
    }, "identity_changed"],
  ];
  for (const [label, arrange, code] of cases) {
    await withWorld(async (world) => {
      smallWorld(world);
      arrange(world);
      assertEquals(await world.run("plan"), code, label);
      for (const folder of world.folders) {
        assertEquals(await exists(`${folder}/manifest.json`), false, label);
      }
      assertEquals(changes(world), 0);
    });
  }
  // The control: the same world without a defect.
  await withWorld(async (world) => {
    smallWorld(world);
    assertEquals((await world.run("plan")).originals, 2);
  });
});

Deno.test("an original outside the limits is blocked and never replaced", async () => {
  type Arrange = (world: World) => void;
  const image = (changes: Partial<FakeImage>): Arrange => ({ cloudinary }) => {
    cloudinary.images.get(root)!.bytes = encodeImage({
      ...photo("root"),
      ...changes,
    });
  };
  const cases: [string, Arrange][] = [
    ["format", ({ cloudinary, database }) => {
      image({ mime: "image/avif" })({ cloudinary, database } as World);
      database.rows[0].url = cloudinary.url(root, "avif");
    }],
    [
      "size_unknown",
      image({ tags: { ...gps, "Composite:ImageSize": "unknown" } }),
    ],
    ["limits", image({ label: "x".repeat(10 * 1024 * 1024) })],
    ["limits", image({ size: [5001, 5000] })],
    [
      "limits",
      image({
        mime: "image/gif",
        size: [5000, 4000],
        tags: { ...gps, "GIF:FrameCount": 3 },
      }),
    ],
    ["etag", ({ cloudinary }) => {
      // The CDN still has another file.
      for (const cache of Object.values(cloudinary.caches)) {
        cache.set(
          new URL(cloudinary.url(root)).pathname,
          encodeImage(photo("older file")),
        );
      }
    }],
    ["signed_url", ({ cloudinary, database }) => {
      database.rows[0].url = cloudinary.url(root, "jpg", "s--AbCd1234--");
    }],
    ["signed_url", ({ cloudinary }) => {
      cloudinary.images.get(root)!.derived.add(
        cloudinary.url(root, "jpg", "s--AbCd1234--/w_10"),
      );
    }],
    ["derived_url", ({ cloudinary }) => {
      cloudinary.images.get(root)!.derived.add(
        "https://res.cloudinary.com/test/image/upload/v1/another.jpg",
      );
    }],
    ["derived_url", ({ cloudinary }) => {
      cloudinary.images.get(root)!.derived.add(
        cloudinary.url(root, "jpg").replace("//res.", "//other."),
      );
    }],
    ["import", ({ database }) => {
      database.imports.push(root);
    }],
    ["text", ({ database }) => {
      database.texts.push(
        JSON.stringify({ description: `look: ${database.rows[0].url}` }),
      );
    }],
  ];
  for (const [reason, arrange] of cases) {
    await withWorld(async (world) => {
      const { media } = smallWorld(world);
      arrange(world);
      const { url } = media;
      assertEquals((await world.run("plan")).blocked, { [reason]: 1 }, reason);
      await world.run("replace", "--execute");
      assertEquals(media.url, url);
      // The other original is not held back.
      assertEquals(world.database.replacements.length, 1);
    });
  }

  // A name that no lookup finds, because of its plus sign.
  await withWorld(async (world) => {
    world.cloudinary.add("a+b", photo("plus"));
    world.database.add(
      "media",
      "place:1",
      `${delivery}/v${world.cloudinary.images.get("a+b")!.version}/a%2Bb.jpg`,
    );
    assertEquals((await world.run("plan")).blocked, { name: 1 });
  });

  // Text that goes away no longer blocks after a refresh.
  await withWorld(async (world) => {
    const { media } = smallWorld(world);
    const { url } = media;
    world.database.texts.push(url);
    await world.run("plan");
    world.database.texts = [];
    assertEquals((await world.run("plan")).blocked, {});
    await world.run("replace", "--execute");
    assert(media.url !== url);
  });
});

Deno.test("text names an image however its URL is escaped", () => {
  const url = "https://res.cloudinary.com/test/image/upload/v1/Name-1.jpg";
  for (
    const text of [
      url,
      url.toUpperCase(),
      url.replaceAll("/", "\\/"),
      url.replaceAll("/", "\\u002f"),
      encodeURIComponent(url),
      encodeURIComponent(encodeURIComponent(url)),
      JSON.stringify({ text: JSON.stringify({ insert: { image: url } }) }),
    ]
  ) assertEquals(isNamedInText(["other", text], "Name-1"), true, text);
  assertEquals(
    isNamedInText(["res.cloudinary.com/caff%C3%A8"], "caffe\u0300"),
    true,
  );
  assertEquals(
    isNamedInText(["Name-1 is a file name", "100%"], "Name-1"),
    false,
  );
  assertEquals(isNamedInText([url], "Name-2"), false);
});

Deno.test("a refresh adds what is new, drops nothing and keeps the plan ID", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { media, asset } = smallWorld(world);
    const first = await world.run("plan");
    const before = await world.manifest();

    // A new row, a new original, a promotion, a removed photo.
    const added = database.add("media", "event:5", media.url);
    cloudinary.add("SENTINELroot2", photo("second"));
    const other = database.add(
      "media",
      "place:2",
      cloudinary.url("SENTINELroot2", "jpg"),
    );
    // `media` moves to a place that a submission was promoted to.
    const key = database.submission(4, "accepted", "place:4");
    media.parent = "place:4";
    database.remove(asset);
    const second = await world.run("plan");
    assertEquals([second.plan_id, second.refreshed, first.refreshed], [
      first.plan_id,
      true,
      false,
    ]);
    const after = await world.manifest();
    assertEquals(holders(after), [
      { name: root, key: "catalogue", rows: [added.id] },
      { name: root, key, rows: [media.id] },
      { name: upload("a"), key: "submission:1", rows: [asset.id] },
      { name: "SENTINELroot2", key: "catalogue", rows: [other.id] },
    ]);
    assertEquals(
      after.originals[1].holders[0].rows[0].removed,
      true,
    );
    assertEquals(
      after.originals.slice(0, 2).map(({ asset_id, etag }) => [asset_id, etag]),
      before.originals.map(({ asset_id, etag }) => [asset_id, etag]),
    );
    // The entry numbers already used do not change.
    assertEquals(
      after.originals.flatMap(({ holders }) =>
        holders.map(({ entry }) => entry)
      ),
      [1, 3, 2, 4],
    );

    // The upload that nobody references is gone: it is not dropped either.
    cloudinary.destroy(upload("a"));
    assertEquals((await world.run("plan")).originals, 3);
  });
});

Deno.test("the two folders recover one write and one loss, and nothing else", async () => {
  await withWorld(async (world) => {
    smallWorld(world);
    const { folders } = world;
    const [a, b] = folders.map((folder) => `${folder}/manifest.json`);
    await world.run("plan");
    const versions = [await Deno.readTextFile(a)];
    for (let refresh = 0; refresh < 2; refresh++) {
      await world.run("plan");
      versions.push(await Deno.readTextFile(a));
    }
    const counters = async () => [
      (await world.manifest(0)).counter,
      (await world.manifest(1)).counter,
    ];
    assertEquals(await counters(), [3, 3]);

    // A crash between the two writes, whichever folder is older.
    for (const file of [a, b]) {
      await Deno.writeTextFile(file, versions[1]);
      assertEquals((await world.run("replace")).executed, false);
      assertEquals(await counters(), [3, 3]);
    }

    const refusedBy = async (code: string, ...commands: string[]) => {
      for (const command of commands) {
        assertEquals(
          await world.run(
            command,
            ...{
              replace: ["--execute"],
              retire: ["--execute"],
              check: ["--plan-id", "x"],
            }[command] ?? [],
          ),
          code,
          command,
        );
      }
    };
    // Two writes behind, which no crash explains.
    await Deno.writeTextFile(b, versions[0]);
    await refusedBy("folders_differ", "plan", "replace", "retire", "check");
    // The same number of writes, with another content.
    const edited = await world.manifest(0);
    edited.originals[0].gone_at = "2026-12-30T08:00:00Z";
    const body = JSON.stringify(edited);
    const hash = [
      ...new Uint8Array(
        await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body)),
      ),
    ].map((byte) => byte.toString(16).padStart(2, "0")).join("");
    await Deno.writeTextFile(
      b,
      JSON.stringify({ version: 1, sha256: hash, body: edited }),
    );
    await refusedBy("folders_differ", "plan", "replace", "retire", "check");
    // A damaged file can be the newer one.
    await Deno.writeTextFile(b, versions[2].slice(0, -20));
    await refusedBy("manifest_corrupt", "plan", "replace", "retire", "check");

    // A folder that was lost comes back from the other, files included.
    await Deno.remove(folders[1], { recursive: true });
    await refusedBy("workspace_missing", "plan", "replace", "retire", "check");
    await Deno.mkdir(folders[1], { mode: 0o700 });
    await refusedBy("folder_incomplete", "replace", "retire", "check");
    assertEquals((await world.run("plan")).refreshed, true);
    assertEquals(await counters(), [4, 4]);
    for (const { original } of (await world.manifest()).originals) {
      assertEquals(
        await Deno.readFile(`${folders[1]}/${original.file}`),
        await Deno.readFile(`${folders[0]}/${original.file}`),
      );
    }

    // Without both, only a new plan can start.
    for (const file of [a, b]) await Deno.remove(file);
    await refusedBy("manifest_missing", "replace", "retire", "check");

    // A folder that others can read, or the same one twice.
    await Deno.chmod(folders[1], 0o750);
    await refusedBy("workspace_not_private", "plan");
    await Deno.chmod(folders[1], 0o700);
    world.folders[1] = world.folders[0];
    await refusedBy("folders_not_separate", "plan");
    world.folders[1] = `${folders[0]}/inside`;
    await Deno.mkdir(world.folders[1], { mode: 0o700 });
    await refusedBy("folders_not_separate", "plan");
  });
});

// Comparison and accept ------------------------------------------------------

const same: Comparison = {
  frames: [1, 1],
  same_size: true,
  difference: 3.75,
  same_transparency: true,
};

Deno.test("a comparison decides only what it proves", () => {
  const judge = (changes: Partial<Comparison>, format = "jpg") =>
    judgeComparison({ ...same, ...changes }, format);
  const person = (...look_at: string[]) => ({ refused: null, look_at });
  assertEquals(judge({}), person());
  assertEquals(judge({ difference: 4 }), person());
  assertEquals(judge({ difference: 4.01 }), person("colour"));
  assertEquals(judge({ difference: NaN }), person("colour"));
  assertEquals(judge({ same_transparency: false }), person("transparency"));
  assertEquals(
    judge({ same_transparency: false, difference: 200 }),
    person("transparency", "colour"),
  );
  assertEquals(judge({ frames: [3, 2] }).refused, "frames_changed");
  assertEquals(judge({ same_size: false }).refused, "size_changed");
  // Programs can disagree on the rotation inside a HEIC container.
  assertEquals(judge({ same_size: false }, "heic"), person("not_compared"));
  assertEquals(judgeComparison(null, "jpg"), person("not_compared"));
});

Deno.test("a camera profile, a HEIC and an animation always wait for a person", () => {
  assertEquals(lookAt({ "File:MIMEType": "image/jpeg" }, "jpg"), []);
  assertEquals(lookAt({}, "heic"), ["heic"]);
  assertEquals(lookAt({ "GIF:FrameCount": 3 }, "gif"), ["animation"]);
  assertEquals(lookAt({ "RIFF:AnimationLoopCount": 0 }, "webp"), ["animation"]);
  assertEquals(lookAt({ "PNG:AnimationFrames": 2 }, "png"), ["animation"]);
  assertEquals(
    lookAt({ "ICC-header:DeviceManufacturer": "" }, "jpg"),
    ["profile"],
  );
});

const exiftoolIgnored =
  Deno.permissions.querySync({ name: "run", command: "exiftool" }).state !==
    "granted";
Deno.test({
  name: "real ExifTool: only a verified profile needs no person",
  ignore: exiftoolIgnored,
  fn: async () => {
    assertEquals(lookAt(await exifTool(canvasWebp), "webp"), []);
    // The same profile without its texts, which nobody verified.
    const at = canvasWebp.findIndex((_, index) =>
      chromiumProfile.subarray(0, 40).every((byte, offset) =>
        canvasWebp[index + offset] === byte
      )
    );
    const other = canvasWebp.slice();
    other.fill(0, at + 48, at + 56);
    other.fill(0, at + 80, at + 84);
    other[at + 200] ^= 1;
    assertEquals(lookAt(await exifTool(other), "webp"), ["profile"]);
  },
});

// CI has no ImageMagick, like ExifTool: the decision above is tested apart.
const ignore = Deno.permissions.querySync({ name: "run", command: "convert" })
  .state !== "granted";

/** Makes files with ImageMagick and compares two of them. */
async function withPictures(
  test: (
    make: (name: string, ...args: string[]) => Promise<void>,
    verdict: (original: string, copy: string) => Promise<string>,
    orient: (name: string) => Promise<void>,
  ) => Promise<void>,
): Promise<void> {
  const folder = await Deno.makeTempDir({ prefix: "pictures-" });
  try {
    const path = (name: string) => `${folder}/${name}`;
    await test(
      async (name, ...args) => {
        const { success, stderr } = await new Deno.Command("convert", {
          args: [
            ...args.map((arg) =>
              arg.startsWith("@") ? path(arg.slice(1)) : arg
            ),
            path(name),
          ],
        }).output();
        assert(success, new TextDecoder().decode(stderr));
      },
      async (original, copy) => {
        const format = original.split(".")[1];
        const { refused, look_at } = judgeComparison(
          await comparePictures(
            { path: path(original), format },
            { path: path(copy), format: "webp" },
          ).catch(() => null),
          format,
        );
        return refused ?? (look_at.join() || "same");
      },
      async (name) => {
        const { success } = await new Deno.Command("exiftool", {
          args: ["-n", "-Orientation=6", path(name)],
        }).output();
        assert(success);
      },
    );
  } finally {
    await Deno.remove(folder, { recursive: true });
  }
}
const lossy = ["-quality", "80"];

Deno.test({
  name: "ImageMagick: a normal conversion is the same picture, and no other is",
  ignore: ignore || exiftoolIgnored,
  fn: () =>
    withPictures(async (make, verdict, orient) => {
      // Not symmetric in any direction, with the colours of a landscape.
      await make(
        "photo.png",
        "-size",
        "200x120",
        "gradient:rgb(150,175,200)-rgb(95,110,70)",
        "-fill",
        "rgb(190,165,120)",
        "-draw",
        "rectangle 10,10 70,40",
        "-fill",
        "rgb(60,70,65)",
        "-draw",
        "circle 150,70 170,90",
      );
      await make("photo.webp", "@photo.png", ...lossy);
      assertEquals(await verdict("photo.png", "photo.webp"), "same");

      await make("mirror.webp", "@photo.png", "-flop", ...lossy);
      assertEquals(await verdict("photo.png", "mirror.webp"), "colour");
      await make("turned.webp", "@photo.png", "-rotate", "90", ...lossy);
      assertEquals(await verdict("photo.png", "turned.webp"), "size_changed");
      await make("upside.webp", "@photo.png", "-rotate", "180", ...lossy);
      assertEquals(await verdict("photo.png", "upside.webp"), "colour");

      // The orientation of a JPEG is applied to the pixels of its copy.
      await make(
        "turned.jpg",
        "@photo.png",
        "-rotate",
        "-90",
        "-quality",
        "95",
      );
      await orient("turned.jpg");
      assertEquals(await verdict("turned.jpg", "photo.webp"), "same");
      await make("ignored.webp", "@photo.png", "-rotate", "-90", ...lossy);
      assertEquals(await verdict("turned.jpg", "ignored.webp"), "size_changed");
      assertEquals(await verdict("turned.jpg", "upside.webp"), "colour");

      // A file that is not a picture, in the original or in the copy.
      assertEquals(await verdict("missing.png", "photo.webp"), "not_compared");
      assertEquals(await verdict("photo.png", "missing.webp"), "not_compared");
    }),
});

Deno.test({
  name: "ImageMagick: a small lost transparency is found, whatever its colour",
  ignore,
  fn: () =>
    withPictures(async (make, verdict) => {
      const corner =
        "-alpha set -channel A -region 20x20+0+0 -evaluate set 0 +region +channel"
          .split(" ");
      // One hundredth of the picture, with the colours of its surroundings.
      await make("photo.png", "-size", "200x200", "xc:white", "-alpha", "set");
      await make("corner.png", "@photo.png", ...corner);
      await make("kept.webp", "@corner.png", ...lossy);
      assertEquals(await verdict("corner.png", "kept.webp"), "same");
      await make("lost.webp", "@corner.png", "-alpha", "off", ...lossy);
      assertEquals(await verdict("corner.png", "lost.webp"), "transparency");
      // A comment of the file is no difference, and stops no comparison.
      const comment = ["-set", "comment", "A comment\nENDHDR"];
      await make("commented.png", "@corner.png", ...comment);
      assertEquals(await verdict("commented.png", "kept.webp"), "same");
      await make("frames.gif", "xc:red", "xc:blue", ...comment);
      await make("frames.webp", "@frames.gif", "-strip", ...lossy);
      assertEquals(await verdict("frames.gif", "frames.webp"), "same");
      await make("added.webp", "@corner.png", ...lossy);
      assertEquals(await verdict("photo.png", "added.webp"), "transparency");
    }),
});

Deno.test({
  name: "ImageMagick: a dropped or different frame is found",
  ignore,
  fn: () =>
    withPictures(async (make, verdict) => {
      const frame = (color: string) => [
        "(",
        "-size",
        "60x40",
        "xc:white",
        "-fill",
        color,
        "-draw",
        "rectangle 5,5 30,20",
        ")",
      ];
      const [red, green, blue] = ["red", "green", "blue"].map(frame);
      await make(
        "film.gif",
        "-delay",
        "10",
        ...red,
        ...green,
        ...blue,
        "-layers",
        "optimize",
      );
      await make("film.webp", "@film.gif", "-coalesce", "-quality", "100");
      assertEquals(await verdict("film.gif", "film.webp"), "same");
      await make("short.webp", ...red, ...green, "-quality", "100");
      assertEquals(await verdict("film.gif", "short.webp"), "frames_changed");
      await make("still.webp", ...red, "-quality", "100");
      assertEquals(await verdict("film.gif", "still.webp"), "frames_changed");
      await make("order.webp", ...red, ...blue, ...green, "-quality", "100");
      assertEquals(await verdict("film.gif", "order.webp"), "colour");
    }),
});

Deno.test("a person accepts the pairs of the list, and refuses the others", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database, folders } = world;
    const rows = ["1", "2", "3"].map((name) => {
      cloudinary.add(`SENTINEL${name}`, {
        ...photo(name),
        mime: "image/heic",
      });
      return database.add(
        "media",
        `place:${name}`,
        cloudinary.url(`SENTINEL${name}`, "heic"),
      );
    });
    const urls = rows.map(({ url }) => url);
    await world.run("plan");
    const made = await world.run("replace", "--execute");
    assertEquals([made.to_compare, made.outcomes], [3, {}]);
    assertEquals(rows.map(({ url }) => url), urls);

    const list = `${folders[0]}/compare.tsv`;
    const text = await Deno.readTextFile(list);
    const [header, ...pairs] = text.trim().split("\n");
    assertEquals(
      pairs.map((pair) => pair.split("\t")[3]),
      Array(3).fill("heic"),
    );
    const accept = (count: number, ...lines: string[]) =>
      Deno.writeTextFile(list, [...lines, ""].join("\n")).then(() =>
        world.run("accept", "--compared", list, "--count", count)
      );
    assertEquals(await accept(2, header, ...pairs), "count_mismatch");
    assertEquals(await accept(3, ...pairs), "list_not_recognized");
    assertEquals(
      await accept(2, header, pairs[0], pairs[0]),
      "list_not_recognized",
    );
    // The files of one pair with the entry of another.
    const mixed = pairs[0].replace(/^\d+/, pairs[1].split("\t")[0]);
    assertEquals(await accept(1, header, mixed), "pairs_mismatch");
    // The person looked at a file that is not the copy any more.
    const copy = `${folders[0]}/${pairs[0].split("\t")[5]}`;
    const bytes = await Deno.readFile(copy);
    await Deno.writeFile(copy, encodeImage({ label: "another" }));
    assertEquals(await accept(1, header, pairs[0]), "saved_file_damaged");
    await Deno.writeFile(copy, bytes);
    await world.run("replace");
    assertEquals(rows.map(({ url }) => url), urls);

    assertEquals(await accept(2, header, pairs[0], pairs[2]), {
      accepted: 2,
      refused: 1,
    });
    const done = await world.run("replace", "--execute");
    assertEquals([done.entries, done.problems], [
      { refused: 1, replaced: 2 },
      { refused_by_person: 1 },
    ]);
    assertEquals(rows.map(({ url }, index) => url === urls[index]), [
      false,
      true,
      false,
    ]);
    // Only a command for that entry tries again, with a new pair.
    const uploads = cloudinary.count("upload");
    await world.run("replace", "--execute");
    assertEquals(cloudinary.count("upload"), uploads);
    const entry = pairs[1].split("\t")[0];
    await world.run("replace", "--entry", entry, "--execute");
    assertEquals(cloudinary.count("upload"), uploads + 1);
    await world.acceptAll();
    await world.run("replace", "--execute");
    assert(rows[1].url !== urls[1]);
  });
});

// replace --------------------------------------------------------------------

Deno.test("without --execute nothing is requested or written", async () => {
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    const before = await Promise.all(
      world.folders.map((folder) =>
        Deno.readTextFile(`${folder}/manifest.json`)
      ),
    );
    const rows = structuredClone(world.database.rows);
    world.cloudinary.requests = [];
    assertEquals(await world.run("replace"), {
      executed: false,
      entries: { open: 2 },
      problems: {},
      to_compare: 0,
    });
    assertEquals((await world.run("replace", "--correct", 1)).executed, false);
    assertEquals((await world.run("retire")).outcomes, {
      holders_open: 2,
      referenced: 2,
    });
    assertEquals(world.cloudinary.requests, []);
    assertEquals(world.database.rows, rows);
    assertEquals(
      await Promise.all(
        world.folders.map((folder) =>
          Deno.readTextFile(`${folder}/manifest.json`)
        ),
      ),
      before,
    );
  });
});

Deno.test("each holder gets a copy of its own, one after the other", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    cloudinary.add(root, photo("shared"));
    const url = cloudinary.url(root, "jpg");
    const guests = [1, 2].map((id) =>
      database.add(
        "submissions_assets",
        database.submission(id, "accepted", `place:${id}`),
        url,
      )
    );
    const media = [1, 2, 3, 4].map((id) =>
      database.add("media", `place:${id}`, url)
    );
    await world.run("plan");
    // No copy is asked before the rows of the previous holder have theirs.
    cloudinary.before = ({ kind }) => {
      if (kind !== "upload") return;
      assertEquals(
        database.replacements.length,
        cloudinary.count("upload") - 1,
      );
    };
    assertEquals((await world.run("replace", "--execute")).entries, {
      replaced: 3,
    });
    assertEquals(cloudinary.count("upload"), 3);
    assertEquals(media[0].url, guests[0].url);
    assertEquals(media[1].url, guests[1].url);
    assertEquals(media[2].url, media[3].url);
    assertEquals(
      new Set([guests[0].url, guests[1].url, media[2].url]).size,
      3,
    );
    assertEquals(world.labels(), Array(6).fill("shared"));
    // Nothing to do again, and the original is still there.
    await world.run("replace", "--execute");
    assertEquals(cloudinary.count("upload"), 3);
    assert(cloudinary.images.has(root));
  });
});

Deno.test("a lost copy answer leads to a new name", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    const { media } = smallWorld(world);
    await world.run("plan");
    cloudinary.fault = ({ kind }) =>
      kind === "upload" ? "lost_answer" : undefined;
    assertEquals(
      await world.run("replace", "--execute"),
      "copy_network",
    );
    cloudinary.fault = () => undefined;
    await world.run("replace", "--execute");
    const names = cloudinary.requests.filter(({ kind }) => kind === "upload")
      .map(({ target }) => target);
    assertEquals([names.length, new Set(names).size], [3, 3]);
    assert(!media.url.includes(names[0]));
    assertEquals(world.labels(), ["root", "upload"]);
  });
});

Deno.test("a copy that fails a check is never referenced", async () => {
  const cases: [string, (world: World) => void, string][] = [
    ["not clean", ({ cloudinary }) => {
      cloudinary.before = ({ kind, target }) => {
        if (kind === "delivery" && target.includes("/submissions/")) {
          const [name, image] = [...cloudinary.images].at(-1)!;
          assert(name.startsWith("submissions/"));
          image.bytes = encodeImage({ ...photo("root"), mime: "image/webp" });
        }
      };
    }, "copy_not_clean"],
    ["another size", ({ cloudinary }) => {
      cloudinary.before = ({ kind, target }) => {
        if (kind === "delivery" && target.includes("/submissions/")) {
          [...cloudinary.images].at(-1)![1].bytes = encodeImage({
            label: "root",
            mime: "image/webp",
            size: [480, 640],
          });
        }
      };
    }, "size_changed"],
    ["fewer frames", (world) => {
      world.comparison = { ...same, frames: [4, 3] };
    }, "frames_changed"],
  ];
  for (const [label, arrange, problem] of cases) {
    await withWorld(async (world) => {
      const { media } = smallWorld(world);
      const { url } = media;
      await world.run("plan");
      arrange(world);
      const result = await world.run("replace", "--execute", "--entry", 1);
      assertEquals(result.outcomes, { [problem]: 1 }, label);
      assertEquals([media.url, world.database.replacements], [url, []], label);
    });
  }
  // The control, with the orientation of the original applied.
  await withWorld(async (world) => {
    world.cloudinary.add(root, {
      ...photo("root"),
      tags: { ...gps, "IFD0:Orientation": 6 },
    });
    const media = world.database.add(
      "media",
      "place:1",
      world.cloudinary.url(root, "jpg"),
    );
    await world.run("plan");
    await world.run("replace", "--execute");
    assertEquals([media.width, media.height], [480, 640]);
  });
  // A saved file that changed is not a source of copies.
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    const [{ original }] = (await world.manifest()).originals;
    await Deno.writeFile(
      `${world.folders[0]}/${original.file}`,
      encodeImage(photo("other")),
    );
    assertEquals(await world.run("replace", "--execute"), "saved_file_damaged");
    assertEquals(changes(world), 0);
  });
});

Deno.test("a copy past its window is never used, and an acceptance is of one copy", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { media } = smallWorld(world);
    const { url } = media;
    await world.run("plan");
    world.comparison = { ...same, same_transparency: false };
    // The automatic copy is left, and one for the person is made in its place.
    const first = await world.run("replace", "--execute", "--entry", 1);
    assertEquals([first.outcomes, first.to_compare], [{ needs_person: 1 }, 1]);
    assertEquals(cloudinary.count("upload"), 2);
    await world.acceptAll();
    world.time += 56 * 60_000;
    const late = await world.run("replace", "--execute", "--entry", 1);
    assertEquals([late.to_compare, media.url], [1, url]);
    assertEquals(cloudinary.count("upload"), 3);
    // Without another acceptance nothing happens to the rows.
    await world.run("replace", "--execute");
    assertEquals([media.url, database.replacements], [url, []]);
    await world.acceptAll();
    await world.run("replace", "--execute", "--entry", 1);
    const copies = (await world.manifest()).originals[0].holders[0].copies;
    assertEquals(copies.map(({ state, accepted }) => [state, accepted]), [
      ["abandoned", false],
      ["abandoned", true],
      ["checked", true],
    ]);
    assertEquals(media.url, copies[2].url);
  });

  // The clock of the database decides last, for example after a long lock.
  await withWorld(async (world) => {
    const { media } = smallWorld(world);
    const { url } = media;
    await world.run("plan");
    world.database.before = () => {
      world.time += 61 * 60_000;
    };
    assertEquals(
      (await world.run("replace", "--execute", "--entry", 1)).outcomes,
      { copy_too_old: 1 },
    );
    assertEquals(media.url, url);
    world.database.before = () => {};
    await world.run("replace", "--execute", "--entry", 1);
    assertEquals(world.cloudinary.count("upload"), 2);
    assert(media.url !== url);
  });
});

Deno.test("pairs for a person come last, and at most five at a time", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    for (let index = 0; index < 8; index++) {
      const name = `SENTINEL${index}`;
      const mime = index < 7 ? "image/heic" : "image/jpeg";
      cloudinary.add(name, { ...photo(name), mime });
      database.add(
        "media",
        `place:${index}`,
        cloudinary.url(name, mime === "image/heic" ? "heic" : "jpg"),
      );
    }
    await world.run("plan");
    const first = await world.run("replace", "--execute");
    assertEquals([first.outcomes, first.to_compare], [{ replaced: 1 }, 5]);
    // While they wait no other copy gets old.
    assertEquals((await world.run("replace", "--execute")).to_compare, 5);
    assertEquals(cloudinary.count("upload"), 6);
    await world.acceptAll();
    const second = await world.run("replace", "--execute");
    assertEquals([second.outcomes, second.to_compare], [{ replaced: 5 }, 2]);
    await world.acceptAll();
    assertEquals((await world.run("replace", "--execute")).entries, {
      replaced: 8,
    });
    assertEquals(cloudinary.count("upload"), 8);
  });
});

Deno.test("the rows decide after a lost answer or an interruption", async () => {
  const extract = async (world: World, folder: 0 | 1) =>
    JSON.parse(
      await Deno.readTextFile(`${world.folders[folder]}/provenance.json`),
    ).originals.flatMap((
      { holders }: { holders: { rows: { new_url: string | null }[] }[] },
    ) => holders.flatMap(({ rows }) => rows.map(({ new_url }) => new_url)));

  // Committed, but the answer is lost: nothing is repeated.
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    world.database.fault = () => "lost_answer";
    const result = await world.run("replace", "--execute");
    assertEquals(result.outcomes, { replaced: 2 });
    assertEquals(world.database.replacements.length, 2);
    assertEquals(world.cloudinary.count("upload"), 2);
    assertEquals(
      await extract(world, 1),
      world.database.rows.map(({ url }) => url),
    );
  });

  // Not committed: the same copy is tried once more.
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    let attempts = 0;
    world.database.fault = () => attempts++ === 0 ? "lost_request" : undefined;
    assertEquals((await world.run("replace", "--execute")).outcomes, {
      replaced: 2,
    });
    assertEquals([attempts, world.cloudinary.count("upload")], [3, 2]);
  });

  // The process ends between the commit and its record.
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    const { store } = world.dependencies;
    world.overrides = {
      store: {
        ...store,
        replace: async (request) => {
          await store.replace(request);
          world.database.snapshot = () => {
            throw new Error("interrupted SENTINEL");
          };
          throw new Error("interrupted SENTINEL");
        },
        snapshot: () => world.database.snapshot(),
      },
    };
    const { snapshot } = world.database;
    assertEquals(await world.run("replace", "--execute"), "unexpected Error");
    assertEquals(await extract(world, 0), [null, null]);
    world.database.snapshot = snapshot;
    world.overrides = {};
    const uploads = world.cloudinary.count("upload");
    await world.run("replace", "--execute");
    assertEquals(world.cloudinary.count("upload"), uploads + 1);
    for (const folder of [0, 1] as const) {
      assertEquals(
        await extract(world, folder),
        world.database.rows.map(({ url }) => url),
      );
    }
  });

  // A copy already checked is used again after a restart, and audited again.
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    smallWorld(world);
    await world.run("plan");
    world.database.fault = () => "lost_request";
    const stopped = await world.run("replace", "--execute", "--entry", 1);
    assertEquals(stopped.outcomes, { outcome_unknown: 1 });
    world.database.fault = () => undefined;
    cloudinary.requests = [];
    await world.run("replace", "--execute", "--entry", 1);
    assertEquals(cloudinary.count("upload"), 0);
    assert(cloudinary.count("delivery") > 0);
    assertEquals(database.replacements.length, 1);
  });
});

Deno.test("rows that changed after the plan are not replaced", async () => {
  type Change = (
    world: World,
    media: ReturnType<typeof smallWorld>["media"],
  ) => void;
  const cases: [string, Change, string][] = [
    ["a new row", ({ database }, media) => {
      database.add("media", "place:9", media.url);
    }, "replaced"],
    ["another parent", (_, media) => {
      media.parent = "place:9";
    }, "replaced"],
    ["a promotion that explains the row", ({ database }) => {
      database.submission(9, "accepted", "place:1");
    }, "replaced"],
    ["another URL of the same image", ({ cloudinary }, media) => {
      media.url = cloudinary.url(root, "png");
    }, "replaced"],
    ["text that names it", ({ database }, media) => {
      database.texts.push(media.url);
    }, "blocked"],
    ["an import that took its name", ({ database }) => {
      database.imports.push(root);
    }, "blocked"],
    ["the photo was removed", ({ database }, media) => {
      database.remove(media);
    }, "removed"],
  ];
  for (const when of ["before", "during"] as const) {
    for (const [label, change, after] of cases) {
      await withWorld(async (world) => {
        const { media } = smallWorld(world);
        await world.run("plan");
        if (when === "before") change(world, media);
        else {world.database.before = () => {
            world.database.before = () => {};
            change(world, media);
          };}
        const { outcomes, entries } = await world.run(
          "replace",
          "--execute",
          "--entry",
          1,
        );
        assertEquals(world.database.replacements, [], label);
        if (when === "during") {
          assertEquals(
            outcomes,
            { references_changed: 1 },
            label,
          );
        }
        assertEquals(entries.replaced, undefined, label);
        // Planned again, with the rows as they are now.
        await world.run("plan");
        const again = await world.run("replace", "--execute");
        assertEquals(again.entries[after] >= 1, true, `${when} ${label}`);
      });
    }
  }
});

Deno.test("only --correct replaces a copy, with a new pair for a person", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { asset } = smallWorld(world);
    await world.run("plan");
    const { originals } = await world.manifest();
    const { entry } = originals.find(({ public_id }) => public_id !== root)!
      .holders[0];
    assertEquals(
      await world.run("replace", "--correct", entry, "--execute"),
      "entry_not_replaced",
    );
    assertEquals(await world.run("replace", "--correct", 9), "entry_missing");
    await world.run("replace", "--execute");
    const wrong = asset.url;
    const wrongName = /submissions\/[0-9a-f-]+/.exec(wrong)![0];
    // A promotion publishes the copy, and an Admin page asks for a thumbnail.
    database.submissions[0].target = "place:5";
    const published = database.add("media", "place:5", wrong);
    await cloudinary.fetch(cloudinary.url(wrongName, "webp", "w_200"), {
      redirect: "manual",
    });

    const first = await world.run("replace", "--correct", entry, "--execute");
    assertEquals([first.outcomes, first.to_compare], [{ needs_person: 1 }, 1]);
    assertEquals([asset.url, published.url], [wrong, wrong]);
    await world.acceptAll();
    await world.run("replace", "--execute");
    assertEquals([asset.url, published.url], [wrong, wrong]);

    // The promotion is not in the plan yet.
    assertEquals(
      (await world.run("replace", "--correct", entry, "--execute")).outcomes,
      { references_changed: 1 },
    );
    await world.run("plan");
    const second = await world.run("replace", "--correct", entry, "--execute");
    assertEquals(second.outcomes, { replaced: 1 });
    assert(asset.url !== wrong);
    assertEquals(asset.url, published.url);

    // The wrong copy has an entry with every URL that was served.
    const superseded = (await world.manifest()).originals.filter((original) =>
      original.superseded !== null
    );
    assertEquals(superseded.map(({ public_id }) => public_id), [wrongName]);
    assertEquals(superseded[0].superseded, entry);
    assertEquals(
      superseded[0].urls.filter(({ delivered }) => delivered).map(({ url }) =>
        url
      ),
      [wrong, cloudinary.url(wrongName, "webp", "w_200")],
    );
    // A plain replacement has nothing left to do.
    const uploads = cloudinary.count("upload");
    await world.run("replace", "--execute");
    assertEquals(cloudinary.count("upload"), uploads);
  });

  // The entry of the wrong copy is durable before its rows change.
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    await world.run("replace", "--execute");
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();
    let planned: (number | null)[] = [];
    world.database.before = () => {
      const { body } = JSON.parse(
        Deno.readTextFileSync(`${world.folders[1]}/manifest.json`),
      ) as { body: Manifest };
      planned = body.originals.map(({ superseded }) => superseded);
    };
    await world.run("replace", "--correct", 1, "--execute");
    assertEquals(planned, [null, null, 1]);
  });
});

Deno.test("after a person refused a copy, only a person can accept another", async () => {
  await withWorld(async (world) => {
    smallWorld(world);
    await world.run("plan");
    world.comparison = new Error("could not run");
    await world.run("replace", "--execute", "--entry", 1);
    const list = `${world.folders[0]}/compare.tsv`;
    const [header] = (await Deno.readTextFile(list)).split("\n");
    await Deno.writeTextFile(list, `${header}\n`);
    await world.run("accept", "--compared", list, "--count", 0);
    // Now the comparison runs, and finds nothing.
    world.comparison = {
      frames: [1, 1],
      same_size: true,
      difference: 0,
      same_transparency: true,
    };
    for (let copies = 0; copies < 2; copies++) {
      const result = await world.run("replace", "--execute", "--entry", 1);
      assertEquals([result.outcomes, result.to_compare], [{}, 1]);
      // Also after that copy got too old.
      world.time += 56 * 60_000;
    }
    assertEquals(world.database.replacements, []);
    await world.run("replace", "--execute", "--entry", 1);
    await world.acceptAll();
    await world.run("replace", "--execute", "--entry", 1);
    assertEquals(world.database.replacements.length, 1);
  });
});

// retire ---------------------------------------------------------------------

/** Every holder replaced, and nothing destroyed. */
async function replaced(
  world: World,
  arrange: (world: World) => void = () => {},
) {
  const rows = smallWorld(world);
  arrange(world);
  await world.run("plan");
  await world.run("replace", "--execute");
  world.cloudinary.requests = [];
  return rows;
}
const destroyed = ({ cloudinary }: World) =>
  cloudinary.requests.filter(({ kind }) => kind === "destroy").map((
    { target },
  ) => target);
/** The entry of the root image or of the upload. */
const original = async (world: World, name: string) =>
  (await world.manifest()).originals.find(({ public_id }) =>
    public_id === name
  )!;

Deno.test("an original is destroyed and every URL is closed on every network", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world, ({ cloudinary }) => {
      cloudinary.images.get(root)!.derived.add(
        cloudinary.url(root, "jpg", "w_400"),
      );
    });
    const urls = (await original(world, root)).urls.map(({ url }) => url);
    const stored = cloudinary.url(root, "jpg");
    const result = await world.run("retire", "--execute");
    assertEquals(result, {
      executed: true,
      never_served: 0,
      pilot_closed: true,
      outcomes: { gone: 2 },
      originals: { retired: 2 },
      urls: { unavailable: 9 },
      unknown_networks: 0,
    });
    assertEquals(destroyed(world).sort(), [root, upload("a")].sort());
    assertEquals([cloudinary.images.has(root), world.labels()], [
      false,
      ["root", "upload"],
    ]);

    // Before the destroy only the URLs that somebody could have used.
    const sent = cloudinary.requests.findIndex(({ kind }) =>
      kind === "destroy"
    );
    const before = cloudinary.requests.slice(0, sent)
      .filter(({ kind, target }) =>
        kind === "delivery" && target.includes(root)
      )
      .map(({ target }) => target);
    assertEquals(before, [
      stored,
      urls.find((url) => url.includes("w_400"))!,
    ]);
    // Afterwards each one, at the four hosts.
    const after = new Set(
      cloudinary.requests.slice(sent).map(({ target }) => target),
    );
    for (const url of urls) {
      for (const host of ["res", "resa", "resc", "resf"]) {
        assert(after.has(url.replace("//res.", `//${host}.`)), url);
      }
    }
    const { gone_at, urls: closed } = await original(world, root);
    assert(gone_at);
    assert(closed.every((url) => url.closed!.at && url.closed!.as));
  });
});

Deno.test("each part of the gate refuses on its own", async () => {
  type Arrange = (world: World) => void | Promise<void>;
  const edit =
    (change: (root: Manifest["originals"][number]) => void): Arrange =>
    (world) =>
      editManifest(
        world,
        ({ originals }) =>
          change(originals.find(({ public_id }) => public_id === root)!),
      );
  const damaged = (folder: 0 | 1): Arrange => async (world) => {
    const { file } = (await original(world, root)).original;
    await Deno.writeFile(
      `${world.folders[folder]}/${file}`,
      encodeImage(photo("other")),
    );
  };
  const cases: [string, Arrange][] = [
    [
      "holders_open",
      edit(({ holders }) => {
        holders[0].copies[0].look_at = ["colour"];
      }),
    ],
    [
      "holders_open",
      edit(({ holders }) => {
        holders[0].copies[0].state = "refused";
      }),
    ],
    ["named_in_text", ({ database, cloudinary }) => {
      database.texts.push(cloudinary.url(root, "png"));
    }],
    ["saved_file", damaged(0)],
    ["saved_file", damaged(1)],
    [
      "saved_file",
      async (world) => {
        const { file } = (await original(world, root)).original;
        await Deno.remove(`${world.folders[1]}/${file}`);
      },
    ],
    [
      "urls_missing",
      edit((entry) => {
        entry.urls = entry.urls.filter(({ url }) => !url.endsWith(root));
      }),
    ],
    [
      "urls_missing",
      edit((entry) => {
        entry.urls = [];
      }),
    ],
    ["identity", ({ cloudinary }) => {
      cloudinary.images.get(root)!.version++;
    }],
    [
      "blocked",
      edit(({ blocked }) => {
        blocked.push("signed_url");
      }),
    ],
  ];
  for (const [reason, arrange] of cases) {
    await withWorld(async (world) => {
      await replaced(world);
      await arrange(world);
      const result = await world.run("retire", "--execute");
      assertEquals(result.outcomes[reason], 1, reason);
      assertEquals(
        Object.keys(result.outcomes).filter((code) =>
          !["gone", "pilot_open", reason].includes(code)
        ),
        [],
        reason,
      );
      assert(!destroyed(world).includes(root), reason);
      assert(world.cloudinary.images.has(root), reason);
    });
  }

  // A row still names it: here a new one, that the plan never saw.
  await withWorld(async (world) => {
    const { database, cloudinary } = world;
    await replaced(world);
    database.add("media", "place:77", cloudinary.url(root, "jpg"));
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes, { referenced: 1, pilot_open: 1 });
    assertEquals(destroyed(world), []);
  });

  // The rows are read again right before each destroy, not once for all.
  await withWorld(async (world) => {
    const { database, cloudinary } = world;
    await replaced(world);
    cloudinary.before = ({ kind }) => {
      if (kind !== "lookup") return;
      cloudinary.before = () => {};
      database.texts.push(cloudinary.url(root));
    };
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes.named_in_text, 1);
    assertEquals(destroyed(world), [upload("a")]);
  });

  // The window closes between two destroys.
  await withWorld(async (world) => {
    const { database, cloudinary } = world;
    await replaced(world);
    cloudinary.before = ({ kind }) => {
      if (kind !== "destroy") return;
      database.window = { ...database.window, open: false };
    };
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes.cleanup_window, 1);
    assertEquals(destroyed(world), [root]);
    database.window.reason = "next_start_close";
    assertEquals(
      await world.run("retire", "--execute"),
      "cleanup_window_next_start_close next_start=2026-12-31T03:20:00.000Z",
    );
    assertEquals(
      await world.run("replace", "--execute"),
      "cleanup_window_next_start_close next_start=2026-12-31T03:20:00.000Z",
    );
  });

  // Another image took a root name, which has no exception for its URLs.
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    cloudinary.add(root, { label: "another" });
    const result = await world.run("retire", "--execute");
    assertEquals(destroyed(world), [upload("a")]);
    assertEquals([result.pilot_closed, result.urls.open], [false, 4]);
    assert(cloudinary.images.has(root));
  });

  // An ambiguous URL anywhere stops every destroy.
  await withWorld(async (world) => {
    await replaced(world);
    world.database.rows[1].ambiguous = true;
    assertEquals(await world.run("retire", "--execute"), "reference_ambiguous");
    assertEquals(destroyed(world), []);
  });
});

Deno.test("an original shared with a holder that is not replaced stays", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { media } = smallWorld(world);
    const guest = database.add(
      "submissions_assets",
      database.submission(2),
      media.url,
    );
    cloudinary.add("SENTINELroot2", photo("second"));
    database.add("media", "place:3", cloudinary.url("SENTINELroot2", "jpg"));
    await world.run("plan");
    for (const entry of [1, 3, 4]) {
      await world.run("replace", "--execute", "--entry", entry);
    }
    assertEquals(world.labels(), ["root", "upload", "root", "second"]);
    await world.run("retire", "--execute");
    const result = await world.run("retire", "--execute");
    // It does not hold back the others, not even as the pilot.
    assertEquals(result.originals, { retired: 2, stored: 1 });
    assertEquals([result.outcomes.holders_open, result.outcomes.referenced], [
      1,
      1,
    ]);
    assertEquals(world.labels(), ["root", "upload", "root", "second"]);
    assertEquals(guest.url, cloudinary.url(root, "jpg"));
  });
});

Deno.test("the intention is on both disks before the destroy is sent", async () => {
  await withWorld(async (world) => {
    await replaced(world);
    const seen: unknown[] = [];
    world.cloudinary.before = ({ kind, target }) => {
      if (kind !== "destroy") return;
      for (const folder of world.folders) {
        const { body } = JSON.parse(
          Deno.readTextFileSync(`${folder}/manifest.json`),
        ) as { body: Manifest };
        const { destroys, urls } = body.originals.find(({ public_id }) =>
          public_id === target
        )!;
        seen.push([destroys, urls.length > 0]);
      }
    };
    await world.run("retire", "--execute");
    const at = new Date(world.time).toISOString();
    assertEquals(seen, Array(4).fill([[{ at, outcome: null }], true]));
  });
});

Deno.test("after a lost answer the lookup decides", async () => {
  const lost = (
    world: World,
    name: string,
    fault: "lost_request" | "lost_answer",
  ) => {
    let sent = 0;
    world.cloudinary.fault = ({ kind, target }) =>
      kind === "destroy" && target === name && ++sent === 1 ? fault : undefined;
  };

  // The image is gone: the answer does not matter, and nothing is repeated.
  await withWorld(async (world) => {
    await replaced(world);
    lost(world, root, "lost_answer");
    const result = await world.run("retire", "--execute");
    assertEquals(result.originals, { retired: 2 });
    assertEquals(destroyed(world).length, 2);
    assertEquals((await original(world, root)).destroys[0].outcome, "unknown");
  });

  // Still there: bounded lookups, the whole gate, then one new destroy.
  await withWorld(async (world) => {
    await replaced(world);
    lost(world, root, "lost_request");
    const result = await world.run("retire", "--execute");
    assertEquals(result.originals, { retired: 2 });
    assertEquals(destroyed(world).filter((name) => name === root).length, 2);
    assertEquals(world.sleeps, [30_000, 90_000, 180_000]);
  });
  // The same, but in the meantime the gate does not hold any more.
  await withWorld(async (world) => {
    await replaced(world);
    lost(world, root, "lost_request");
    let lookups = 0;
    world.cloudinary.before = ({ kind }) => {
      if (kind === "lookup" && ++lookups === 3) {
        world.database.texts.push(world.cloudinary.url(root));
      }
    };
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes.named_in_text, 1);
    assertEquals(destroyed(world).filter((name) => name === root).length, 1);
    assert(world.cloudinary.images.has(root));
  });
  // It never works: one repetition, and the original stays open.
  await withWorld(async (world) => {
    await replaced(world);
    world.cloudinary.fault = ({ kind, target }) =>
      kind === "destroy" && target === root ? "lost_request" : undefined;
    const result = await world.run("retire", "--execute");
    assertEquals([result.outcomes.still_stored, result.originals], [1, {
      destroy_sent: 1,
      retired: 1,
    }]);
    assertEquals(destroyed(world).filter((name) => name === root).length, 2);
  });

  // The upload name is used again before the lookup.
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    lost(world, upload("a"), "lost_answer");
    cloudinary.before = ({ kind }) => {
      if (kind === "lookup" && !cloudinary.images.has(upload("a"))) {
        cloudinary.add(upload("a"), { label: "upload again" });
      }
    };
    const result = await world.run("retire", "--execute");
    assertEquals(destroyed(world).filter((name) => name === upload("a")), [
      upload("a"),
    ]);
    assert(cloudinary.images.has(upload("a")));
    assertEquals(result.urls, { reused: 4, unavailable: 4 });
    assertEquals(result.originals, { retired: 2 });
  });
});

Deno.test("a definite answer proves nothing without the lookup", async () => {
  // `not found`, with the image still there.
  await withWorld(async (world) => {
    await replaced(world);
    let answers = 0;
    world.cloudinary.fault = ({ kind, target }) =>
      kind === "destroy" && target === root && ++answers === 1
        ? Response.json({ result: "not found" })
        : undefined;
    const result = await world.run("retire", "--execute");
    assertEquals(destroyed(world).filter((name) => name === root).length, 2);
    assertEquals(result.originals, { retired: 2 });
  });
  // `ok`, with the image still there for good.
  await withWorld(async (world) => {
    await replaced(world);
    world.cloudinary.fault = ({ kind }) =>
      kind === "destroy" ? Response.json({ result: "ok" }) : undefined;
    const result = await world.run("retire", "--execute");
    assertEquals(result.originals, { destroy_sent: 2 });
    assertEquals(result.pilot_closed, false);
  });
  // A definite refusal: no wait and no repetition until somebody looks.
  await withWorld(async (world) => {
    await replaced(world);
    world.cloudinary.fault = ({ kind }) =>
      kind === "destroy" ? new Response(null, { status: 401 }) : undefined;
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes, { destroy_refused: 2, pilot_open: 1 });
    assertEquals([destroyed(world).length, world.sleeps], [2, []]);
    world.cloudinary.fault = () => undefined;
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
  });
});

Deno.test("a restart looks the name up and never repeats a destroy blindly", async () => {
  const interrupted = async (world: World, reachesCloudinary: boolean) => {
    await replaced(world);
    // The process ends right after the request.
    const save = Deno.rename;
    world.cloudinary.fault = ({ kind }) => {
      if (kind !== "destroy") return;
      Deno.rename = () => Promise.reject(new Error("interrupted"));
      return reachesCloudinary ? "lost_answer" : "lost_request";
    };
    try {
      assertEquals(await world.run("retire", "--execute"), "unexpected Error");
    } finally {
      Deno.rename = save;
    }
    world.cloudinary.fault = () => undefined;
    assertEquals(
      (await original(world, root)).destroys.map(({ outcome }) => outcome),
      [null],
    );
    world.cloudinary.requests = [];
  };

  await withWorld(async (world) => {
    await interrupted(world, true);
    const result = await world.run("retire", "--execute");
    assertEquals(result.originals, { retired: 2 });
    assertEquals(destroyed(world), [upload("a")]);
  });
  // The earlier request can still arrive: it is waited for.
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await interrupted(world, false);
    let lookups = 0;
    cloudinary.before = ({ kind }) => {
      if (kind === "lookup" && ++lookups === 3) cloudinary.destroy(root);
    };
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
    assertEquals(destroyed(world), [upload("a")]);
  });
  // Long after, a lookup and the whole gate come before a new one.
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await interrupted(world, false);
    world.time += 20 * 60_000;
    cloudinary.requests = [];
    world.database.texts.push(cloudinary.url(root));
    const refused = await world.run("retire", "--execute");
    assertEquals(refused.outcomes.named_in_text, 1);
    assert(!destroyed(world).includes(root));
    world.database.texts = [];
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
    assertEquals(destroyed(world).filter((name) => name === root).length, 1);
  });
});

Deno.test("an upload that the cleanup destroyed goes on to its URLs", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    cloudinary.destroy(upload("a"));
    const result = await world.run("retire", "--execute");
    assertEquals(destroyed(world), [root]);
    assertEquals(result.originals, { retired: 2 });
  });
  // Then its name was used again: the exception needs the rest of the gate.
  for (const held of [true, false]) {
    await withWorld(async (world) => {
      const { cloudinary, database } = world;
      await replaced(world);
      cloudinary.destroy(upload("a"));
      cloudinary.add(upload("a"), { label: "upload again" });
      if (!held) database.texts.push(cloudinary.url(upload("a")));
      const result = await world.run("retire", "--execute");
      assertEquals(result.pilot_closed, held);
      assert(!destroyed(world).includes(upload("a")));
      assert(cloudinary.images.has(upload("a")));
    });
  }
});

Deno.test("a URL is closed only when all three networks have answered", async () => {
  const cases: [string, (world: World) => void, number][] = [
    ["the third still serves the image", ({ cloudinary }) => {
      cloudinary.stale.add("akamai");
    }, 0],
    ["the third does not answer", ({ cloudinary }) => {
      cloudinary.fault = ({ target }) =>
        target.includes("//resa.") ? "lost_request" : undefined;
    }, 0],
    ["the third is not named", ({ cloudinary }) => {
      cloudinary.fault = ({ target }) =>
        target.includes("//resa.")
          ? new Response(null, { status: 404 })
          : undefined;
    }, 0],
    ["an unknown network answers once", ({ cloudinary }) => {
      let once = true;
      cloudinary.fault = ({ kind }) => {
        if (kind !== "delivery" || cloudinary.count("destroy") === 0 || !once) {
          return;
        }
        once = false;
        return new Response(null, {
          status: 404,
          headers: { "server-timing": "cld-newcdn;dur=1" },
        });
      };
    }, 1],
  ];
  for (const [label, arrange, unknown] of cases) {
    await withWorld(async (world) => {
      await replaced(world);
      // The operator has seen every form through each network.
      for (const { urls } of (await world.manifest()).originals) {
        for (const { url } of urls) {
          for (const host of ["resa", "resc", "resf"]) {
            const answer = await world.cloudinary.fetch(
              url.replace("//res.", `//${host}.`),
              { redirect: "manual" },
            );
            await answer.body?.cancel();
          }
        }
      }
      world.cloudinary.requests = [];
      arrange(world);
      const result = await world.run("retire", "--execute");
      assertEquals(result.urls, { open: 8 }, label);
      assertEquals(result.pilot_closed, false, label);
      assertEquals(result.unknown_networks, unknown, label);
      assertEquals(world.sleeps, [15_000, 30_000, 60_000, 120_000, 300_000]);
      // Nothing is left to destroy, so no second destroy for a URL.
      world.cloudinary.fault = () => undefined;
      world.cloudinary.caches.akamai.clear();
      const again = await world.run("retire", "--execute");
      assertEquals(destroyed(world).length, 2, label);
      assertEquals(again.pilot_closed, unknown === 0, label);
    });
  }
});

Deno.test("no other destroy is sent before the pilot closes", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    await replaced(world, () => {
      for (const name of ["SENTINEL/folder", "SENTINELroot2", upload("b")]) {
        cloudinary.add(name, photo(name));
        database.add("media", "place:4", cloudinary.url(name, "jpg"));
      }
    });
    // One URL form of the root image is not invalidated.
    const url = cloudinary.url(root);
    let served = true;
    cloudinary.fault = ({ kind, target }) =>
      served && kind === "delivery" && target === url &&
        cloudinary.count("destroy") > 0
        ? new Response(encodeImage(photo("root")), {
          headers: { "server-timing": "cld-cloudflare" },
        })
        : undefined;
    const first = await world.run("retire", "--execute");
    assertEquals(first.outcomes.pilot_open, 1);
    // A name without a slash, because that is what nobody has measured.
    assertEquals(destroyed(world).sort(), [root, upload("a")].sort());
    await world.run("retire", "--execute");
    assertEquals(destroyed(world).length, 2);
    served = false;
    // Even then: the others need an authorization of their own.
    const pilot = await world.run("retire", "--execute");
    assertEquals([pilot.pilot_closed, pilot.originals], [true, {
      retired: 2,
      stored: 3,
    }]);
    assertEquals(destroyed(world).length, 2);
    const last = await world.run("retire", "--execute");
    assertEquals(last.originals, { retired: 5 });
    assertEquals(new Set(destroyed(world)).size, 5);
  });
  // Without an upload that is ready, the root image alone is not the pilot.
  await withWorld(async (world) => {
    await replaced(world);
    world.database.texts.push(world.cloudinary.url(upload("a")));
    const result = await world.run("retire", "--execute");
    assertEquals(result.outcomes, { named_in_text: 1, pilot_open: 1 });
    assertEquals(destroyed(world), []);
  });
});

Deno.test("a superseded copy is retired like an original, after its hour", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { media } = await replaced(world);
    const wrong = media.url;
    const name = /submissions\/[0-9a-f-]+/.exec(wrong)![0];
    // Also when the original is gone: the saved file is the source.
    await world.run("retire", "--execute");
    assert(!cloudinary.images.has(root));
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();
    await world.run("replace", "--correct", 1, "--execute");
    assertEquals(world.labels(), ["root", "upload"]);
    assert(media.url !== wrong);
    await cloudinary.fetch(wrong.replace("//res.", "//resf."), {
      redirect: "manual",
    });

    const early = await world.run("retire", "--execute");
    assertEquals(early.outcomes, { copy_too_recent: 1 });
    assert(cloudinary.images.has(name));
    world.time += 61 * 60_000;
    // Its URL is still served somewhere, also after a restart.
    cloudinary.stale.add("fastly");
    for (let run = 0; run < 2; run++) {
      const open = await world.run("retire", "--execute");
      assertEquals(open.originals, { retired: 2, gone_with_open_urls: 1 });
      const { exceptions, accepted } = await world.run(
        "check",
        "--plan-id",
        (await world.manifest()).plan_id,
      );
      assertEquals([accepted, exceptions], [false, { url_open: 1 }]);
    }
    cloudinary.caches.fastly.clear();
    await world.run("retire", "--execute");
    assertEquals(destroyed(world).filter((each) => each === name), [name]);
    assertEquals(
      (await world.run("check", "--plan-id", (await world.manifest()).plan_id))
        .accepted,
      true,
    );
    assertEquals(database.rows[0].url, media.url);
  });
});

// check and the pause rule ---------------------------------------------------

const planId = async (world: World) => (await world.manifest()).plan_id;

Deno.test("check fails for each criterion on its own", async () => {
  type Arrange = (world: World) => void | Promise<void>;
  const cases: [string, Arrange, Record<string, number>][] = [
    ["a row at its old URL", ({ cloudinary, database }) => {
      cloudinary.add("SENTINELnew", photo("new"));
      database.rows[0].url = cloudinary.url("SENTINELnew", "jpg");
    }, { audit_personal: 1, rows_not_replaced: 1 }],
    ["an original that came back", ({ cloudinary }) => {
      cloudinary.add(root, photo("root"), {
        assetId: retiredAsset,
      });
    }, { original_stored: 1, url_open: 4 }],
    ["a URL that one network serves", ({ cloudinary }) => {
      cloudinary.caches.fastly.set(
        `/test/image/upload/${root}`,
        encodeImage(photo("root")),
      );
    }, { url_open: 1 }],
    ["an unknown network", ({ cloudinary }) => {
      let once = true;
      cloudinary.fault = ({ target }) => {
        if (!target.includes("//resa.") || !once) return;
        once = false;
        return new Response(null, {
          status: 404,
          headers: { "server-timing": "cld-newcdn" },
        });
      };
    }, { network_unknown: 1, url_open: 1 }],
    ["a new reference to an upload", ({ cloudinary, database }) => {
      cloudinary.add(upload("c"), { label: "new" });
      database.add("media", "place:9", cloudinary.url(upload("c"), "jpg"));
    }, { upload_referenced: 1 }],
    ["an ambiguous URL", ({ database }) => {
      database.rows[0].ambiguous = true;
    }, { inventory_reference_ambiguous: 1 }],
    ["a count that differs", ({ database }) => {
      database.hiddenRows = 1;
    }, { inventory_counts_differ: 1 }],
    ["a reference to nothing", ({ cloudinary, database }) => {
      cloudinary.add("SENTINELnew", { label: "new" });
      database.add("media", "place:9", cloudinary.url("SENTINELnew", "jpg"));
      cloudinary.images.delete("SENTINELnew");
    }, { audit_unavailable: 1, reference_not_stored: 1 }],
    ["an image that the audit does not find clean", ({
      cloudinary,
      database,
    }) => {
      const name = /submissions\/[0-9a-f-]+/.exec(database.rows[0].url)![0];
      cloudinary.images.get(name)!.bytes = encodeImage(photo("root"));
      for (const cache of Object.values(cloudinary.caches)) cache.clear();
    }, { audit_personal: 1 }],
    ["an audit that fails", ({ cloudinary, database }) => {
      const url = cloudinary.url(
        /submissions\/[0-9a-f-]+/.exec(database.rows[0].url)![0],
      );
      cloudinary.fault = ({ target }) =>
        target === url ? new Response(null, { status: 503 }) : undefined;
    }, { audit_error: 1 }],
    ["a hotlink that nobody reviewed", ({ database }) => {
      database.add("media", "place:9", "https://example.test/new.jpg");
    }, { hotlink_not_reviewed: 1 }],
    ["text that names an original", ({ database }) => {
      database.texts.push(`${delivery}/v1/${root}.jpg`);
    }, { original_named_in_text: 1 }],
    ...([0, 1] as const).map((folder): (typeof cases)[number] => [
      "a saved original that is lost",
      async (world) => {
        const { file } = (await original(world, root)).original;
        await Deno.remove(`${world.folders[folder]}/${file}`);
      },
      { saved_file_missing: 1 },
    ]),
  ];
  let retiredAsset = "";
  for (const [label, arrange, expected] of cases) {
    await withWorld(async (world) => {
      await replaced(world);
      await world.run("retire", "--execute");
      retiredAsset = (await original(world, root)).asset_id;
      const id = await planId(world);
      // The control: only the change makes it fail.
      const control = await world.run("check", "--plan-id", id);
      assertEquals([control.accepted, control.exceptions], [true, {}], label);
      await arrange(world);
      const result = await world.run("check", "--plan-id", id);
      assertEquals(
        [result.accepted, result.exceptions],
        [false, expected],
        label,
      );
      const exceptions = JSON.parse(
        await Deno.readTextFile(`${world.folders[0]}/exceptions.json`),
      );
      assertEquals(
        exceptions.length,
        Object.values(expected).reduce((sum, each) => sum + each, 0),
      );
    });
  }

  await withWorld(async (world) => {
    await replaced(world);
    await world.run("retire", "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", crypto.randomUUID())).exceptions,
      { plan_id_differs: 1 },
    );
    // A copy that a person found wrong, with everything else closed.
    await world.run("replace", "--correct", 1, "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      {
        copy_refused: 1,
        original_referenced: 1,
        original_stored: 1,
        url_open: 4,
      },
    );
  });
  // A photo that an Admin removed is accounted for.
  await withWorld(async (world) => {
    const { media } = await replaced(world);
    await world.run("retire", "--execute");
    world.database.remove(media);
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).accepted,
      true,
    );
  });
  // Nothing was replaced: a blocked original and one that nobody handled.
  await withWorld(async (world) => {
    const { media } = smallWorld(world);
    world.database.texts.push(media.url);
    await world.run("plan");
    world.cloudinary.requests = [];
    const result = await world.run("check", "--plan-id", await planId(world));
    assertEquals(result.exceptions, {
      audit_personal: 2,
      blocked_text: 1,
      original_named_in_text: 1,
      original_referenced: 2,
      original_stored: 2,
      rows_not_replaced: 2,
      upload_referenced: 1,
      url_open: 8,
    });
    // A form that nobody used is not put into the CDN.
    assertEquals(
      world.cloudinary.requests.filter(({ target }) =>
        target === `${delivery}/${root}`
      ),
      [],
    );
  });
  // Nothing in scope proves nothing.
  await withWorld(async (world) => {
    world.cloudinary.add(root, photo("root"));
    world.database.add("media", "place:1", "https://example.test/a.jpg");
    await world.run("plan");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      { audit_total: 1 },
    );
  });
});

Deno.test("the strict check of 2A does not accept a reused name", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    cloudinary.destroy(upload("a"));
    cloudinary.add(upload("a"), { label: "upload again" });
    await world.run("retire", "--execute");
    const { accepted } = await world.run(
      "check",
      "--plan-id",
      await planId(world),
    );
    const { urls } = await original(world, upload("a"));
    const strict = await checkRetiredUrls(
      urls.map(({ url }) => url),
      cloudinary.fetch,
    );
    assertEquals([accepted, new Set(strict.map(({ status }) => status))], [
      true,
      new Set(["served"]),
    ]);
  });
});

Deno.test("a new plan cannot close what the lost folders knew", async () => {
  await withWorld(async (world) => {
    await replaced(world);
    const recorded = await planId(world);
    for (const folder of world.folders) {
      await Deno.remove(folder, { recursive: true });
      await Deno.mkdir(folder, { mode: 0o700 });
    }
    const again = await world.run("plan");
    // The rows look clean, while both originals are still public.
    assertEquals([again.originals, again.audited], [0, { clean: 2 }]);
    assert(world.cloudinary.images.has(root));
    const result = await world.run("check", "--plan-id", recorded);
    assertEquals([result.accepted, result.exceptions], [
      false,
      { plan_id_differs: 1 },
    ]);
    // And no destroy is possible for an original without its entry.
    await world.run("retire", "--execute");
    assertEquals(destroyed(world), []);
  });
});

Deno.test("a phase starts only with its calls and the reserve", async () => {
  const stopped = "allowance_low renews_at=2026-12-30T15:00:00.000Z";
  const used = "allowance_used renews_at=2026-12-30T15:00:00.000Z";
  await withWorld(async (world) => {
    const { cloudinary } = world;
    smallWorld(world);
    // The usage call leaves 201: the listing needs two and 200 for the others.
    cloudinary.remaining = 202;
    assertEquals(await world.run("plan"), stopped);
    assertEquals(cloudinary.count("listing"), 0);
    cloudinary.remaining = 203;
    // Now the details of two originals need more than what is left.
    assertEquals(await world.run("plan"), stopped);
    assertEquals([cloudinary.count("listing"), cloudinary.count("details")], [
      1,
      0,
    ]);
    cloudinary.remaining = 500;
    await world.run("plan");
    cloudinary.remaining = 200;
    assertEquals(await world.run("replace", "--execute"), stopped);
    assertEquals(cloudinary.count("upload"), 0);
    cloudinary.remaining = 500;
    await world.run("replace", "--execute");
    cloudinary.remaining = 205;
    assertEquals(await world.run("retire", "--execute"), stopped);
    assertEquals(changes(world), 2);
    cloudinary.remaining = 201;
    assertEquals(
      await world.run("check", "--plan-id", await planId(world)),
      stopped,
    );
  });
  // Somebody else used the calls in the meantime: a 420 at each kind of call.
  const refuse = (world: World, kind: Request["kind"], from = 1) => {
    let calls = 0;
    world.cloudinary.fault = (request) =>
      request.kind === kind && ++calls >= from
        ? Response.json({ error: {} }, {
          status: 420,
          headers: {
            "x-featureratelimit-remaining": "0",
            "x-featureratelimit-reset": "Wed, 30 Dec 2026 15:00:00 GMT",
          },
        })
        : undefined;
  };
  await withWorld(async (world) => {
    smallWorld(world);
    for (const kind of ["usage", "listing", "details"] as const) {
      refuse(world, kind);
      assertEquals(await world.run("plan"), used, kind);
    }
    world.cloudinary.fault = () => undefined;
    await world.run("plan");
    refuse(world, "upload", 2);
    assertEquals(await world.run("replace", "--execute"), used);
    world.cloudinary.fault = () => undefined;
    await world.run("replace", "--execute");
    // The checkpoint: the first holder was not replaced twice.
    assertEquals(world.database.replacements.length, 2);
    // After both destroys, before the lookup that proves them.
    refuse(world, "lookup", 2);
    assertEquals(await world.run("retire", "--execute"), used);
    assertEquals(destroyed(world).length, 2);
    world.cloudinary.fault = () => undefined;
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
    assertEquals(destroyed(world).length, 2);
  });
});

// Output and command line ----------------------------------------------------

Deno.test("no command prints a URL, a name, a row or a credential, also on errors", async () => {
  // `withWorld` checks every output; here each service fails with private text.
  const secret = `SENTINEL ${delivery}/v1/${upload("a")}.jpg secret`;
  const commands = async (world: World) => {
    const id = await planId(world).catch(() => "none");
    const list = `${world.folders[0]}/compare.tsv`;
    return [
      ["plan"],
      ["replace"],
      ["replace", "--execute"],
      ["replace", "--execute", "--correct", 1],
      ["accept", "--compared", list, "--count", 1],
      ["accept", "--compared", `/tmp/SENTINEL`, "--count", 1],
      ["retire"],
      ["retire", "--execute"],
      ["check", "--plan-id", id],
      ["check", "--plan-id", "SENTINEL"],
    ] as [string, ...(string | number)[]][];
  };
  const faults: ((world: World) => void)[] = [
    () => {},
    (world) => {
      world.cloudinary.fault = () => {
        throw new Error(secret);
      };
    },
    (world) => {
      world.cloudinary.fault = ({ kind }) =>
        kind === "delivery"
          ? new Response(secret)
          : Response.json({ error: { message: secret } }, { status: 400 });
    },
    (world) => {
      world.database.snapshot = () =>
        Promise.reject(Object.assign(new Error(secret), { code: secret }));
    },
    (world) => {
      world.database.fault = () => "lost_request";
    },
    (world) => {
      world.overrides = { inspect: () => Promise.reject(new Error(secret)) };
    },
    (world) => {
      world.comparison = new Error(secret);
    },
    (world) => {
      world.database.rows[0].url = `${secret} not a URL`;
    },
    (world) => {
      world.folders[1] = "/tmp/SENTINEL-missing";
    },
  ];
  const seen = new Set<string>();
  for (const fault of faults) {
    for (const stage of [[], ["plan"], ["plan", "replace"]]) {
      await withWorld(async (world) => {
        smallWorld(world);
        for (const command of stage) {
          await world.run(
            command,
            ...(command === "plan" ? [] : ["--execute"]),
          );
        }
        const list = await commands(world);
        fault(world);
        for (const [command, ...options] of list) {
          await world.run(command, ...options);
        }
        world.outputs.forEach((output) => seen.add(output));
      });
    }
  }
  // The faults did reach the outputs, as codes.
  for (
    const code of [
      "unexpected Error",
      "cloudinary_http_400",
      "reference_ambiguous",
      "workspace_missing",
      "list_missing",
    ]
  ) assert(seen.has(code), code);

  assertEquals(
    safeCode(Object.assign(new Error(secret), { code: "57014" })),
    "unexpected Error 57014",
  );
  assertEquals(safeCode(secret), "unexpected error");
});

Deno.test("a mistyped command never runs as another", async () => {
  await withWorld(async (world) => {
    smallWorld(world);
    const { dependencies, folders } = world;
    const target = [...folders, "--project", "abcdefghijklmnopqrst"];
    for (
      const args of [
        [],
        ["plan"],
        ["toString", ...target],
        ["plan", ...folders],
        ["plan", folders[0], "--project", "abcdefghijklmnopqrst"],
        ["plan", "relative", ...target.slice(1)],
        ["plan", ...target, "--execute"],
        ["replace", ...target, "--exceute"],
        ["replace", ...target, "execute"],
        ["replace", ...target, "--entry"],
        ["replace", ...target, "--entry", "--execute"],
        ["replace", ...target, "--entry", "1x"],
        ["replace", ...target, "--entry", "1", "--correct", "1"],
        ["replace", ...target, "--entry", "1", "--entry", "2"],
        ["accept", ...target, "--count", "1"],
        ["accept", ...target, "--compared", "list"],
        ["check", ...target],
      ]
    ) {
      let code = "ran";
      try {
        await main(args, dependencies);
      } catch (error) {
        code = safeCode(error);
      }
      assertEquals(
        code,
        "usage",
        args.slice(0, 1).concat(args.slice(5)).join(),
      );
    }
    // The manifest belongs to one project.
    await world.run("plan");
    let code = "";
    try {
      await main(
        ["replace", ...folders, "--project", "b".repeat(20)],
        dependencies,
      );
    } catch (error) {
      code = safeCode(error);
    }
    assertEquals(code, "wrong_target");
  });
});

Deno.test("the connection must belong to the named project", () => {
  const project = "abcdefghijklmnopqrst";
  const other = "b".repeat(20);
  for (
    const connection of [
      `postgresql://postgres:x@db.${project}.supabase.co:5432/postgres`,
      `postgresql://postgres.${project}:x@aws-0-eu.pooler.supabase.com:5432/postgres`,
    ]
  ) {
    assertEquals(belongsToProject(connection, project), true);
    assertEquals(belongsToProject(connection, other), false);
  }
  for (
    const connection of [
      "",
      "postgresql://postgres:postgres@127.0.0.1:54322/postgres",
      `postgresql://postgres.${project}:x@example.test/postgres`,
      `postgresql://postgres:x@db.${project}.supabase.co.example.test/postgres`,
    ]
  ) assertEquals(belongsToProject(connection, project), false);
});

// Found by the independent review --------------------------------------------

/** Makes and accepts another copy of one entry. */
async function corrected(world: World, entry: number) {
  await world.run("replace", "--correct", entry, "--execute");
  await world.acceptAll();
  return await world.run("replace", "--correct", entry, "--execute");
}
/** `smallWorld` with a pending submission, whose copy is published later. */
function pendingWorld(world: World) {
  const rows = smallWorld(world);
  world.database.submissions[0].status = "pending";
  return {
    ...rows,
    publish: () => {
      world.database.submissions[0].target = "place:5";
      return world.database.add("media", "place:5", rows.asset.url);
    },
  };
}
const uploadEntry = async (world: World) =>
  (await original(world, upload("a"))).holders[0].entry;

Deno.test("review: a correction after a promotion does not hold the original back", async () => {
  await withWorld(async (world) => {
    const { publish } = pendingWorld(world);
    await world.run("plan");
    await world.run("replace", "--execute");
    publish();
    await world.run("plan");
    const { outcomes } = await corrected(world, await uploadEntry(world));
    assertEquals(outcomes, { replaced: 1 });
    world.time += 61 * 60_000;
    assertEquals((await world.run("retire")).outcomes, { ready: 3 });
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      {},
    );
  });
});

Deno.test("review: a new plan never writes over the files of another", async () => {
  // After the disposal only the extract is left; after a loss, any of them.
  for (const left of [["provenance.json"], ["originals"]]) {
    await withWorld(async (world) => {
      const { folders } = world;
      await replaced(world);
      await world.run("retire", "--execute");
      const contents = () =>
        Promise.all(
          folders.flatMap((folder) =>
            left.map((name) =>
              name === "originals"
                ? Deno.readTextFile(`${folder}/originals/1.jpg`)
                : Deno.readTextFile(`${folder}/${name}`)
            )
          ),
        );
      const before = await contents();
      for (const folder of folders) {
        for (
          const name of [
            "manifest.json",
            "provenance.json",
            "originals",
            "copies",
          ]
        ) {
          if (!left.includes(name)) {
            await Deno.remove(`${folder}/${name}`, { recursive: true });
          }
        }
      }
      // The root of a volume has files of its own.
      for (const folder of folders) await Deno.mkdir(`${folder}/lost+found`);
      world.cloudinary.add("SENTINELnew", photo("new"));
      world.database.add(
        "media",
        "place:9",
        world.cloudinary.url("SENTINELnew", "jpg"),
      );
      assertEquals(await world.run("plan"), "folders_not_empty");
      assertEquals(await contents(), before);
      for (const folder of folders) {
        await Deno.remove(`${folder}/${left[0]}`, { recursive: true });
      }
      assertEquals((await world.run("plan")).refreshed, false);
    });
  }
});

Deno.test("review: a copy found wrong stays open, also when its photo is removed", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { asset } = await replaced(world);
    await world.run("retire", "--execute");
    const name = /submissions\/[0-9a-f-]+/.exec(asset.url)![0];
    await world.run(
      "replace",
      "--correct",
      await uploadEntry(world),
      "--execute",
    );
    database.remove(asset);
    const id = await planId(world);
    assertEquals((await world.run("check", "--plan-id", id)).exceptions, {
      original_stored: 1,
      url_open: 4,
    });
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    assert(!cloudinary.images.has(name));
    assertEquals((await world.run("check", "--plan-id", id)).accepted, true);
  });
});

Deno.test("review: a rendition delivered after the plan is retired too", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    const late = cloudinary.url(root, "jpg", "w_300");
    await cloudinary.fetch(late.replace("//res.", "//resf."), {
      redirect: "manual",
    });
    cloudinary.stale.add("fastly");
    for (const path of cloudinary.caches.fastly.keys()) {
      if (!path.includes("w_300")) cloudinary.caches.fastly.delete(path);
    }
    assertEquals((await world.run("retire", "--execute")).urls.open, 1);
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      { url_open: 1 },
    );
  });
  // One that nobody can prove removed keeps its original.
  await withWorld(async (world) => {
    await replaced(world);
    world.cloudinary.images.get(root)!.derived.add(
      `${delivery}/s--abcdefgh--/w_300/v1/${root}.jpg`,
    );
    const { outcomes } = await world.run("retire", "--execute");
    assertEquals(outcomes.blocked, 1);
    assert(world.cloudinary.images.has(root));
  });
});

Deno.test("review: after an interrupted correction only the accepted pair is used", async () => {
  await withWorld(async (world) => {
    const { asset, publish } = pendingWorld(world);
    await world.run("plan");
    await world.run("replace", "--execute");
    const entry = await uploadEntry(world);
    await world.run("replace", "--correct", entry, "--execute");
    await world.acceptAll();
    const wrong = asset.url;
    const accepted = (await original(world, upload("a"))).holders[0].copies
      .find(({ accepted }) => accepted)!.url;
    const media = publish();
    assertEquals(
      (await world.run("replace", "--correct", entry, "--execute")).outcomes,
      { references_changed: 1 },
    );
    await world.run("plan");
    await world.run("replace", "--execute");
    assertEquals([asset.url, media.url], [wrong, wrong]);
    await world.run("replace", "--correct", entry, "--execute");
    assertEquals([asset.url, media.url], [accepted, accepted]);
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      {},
    );
  });
});

Deno.test("review: a correction reaches media that moved to another parent", async () => {
  await withWorld(async (world) => {
    const { media } = await replaced(world);
    const wrong = media.url;
    media.parent = "place:2";
    await world.run("plan");
    assertEquals((await corrected(world, 1)).outcomes, { replaced: 1 });
    assert(media.url !== wrong);
  });
  // A published photo that went to a place that no submission explains.
  await withWorld(async (world) => {
    const { asset, publish } = pendingWorld(world);
    await world.run("plan");
    await world.run("replace", "--execute");
    const media = publish();
    await world.run("plan");
    media.parent = "place:8";
    await world.run("plan");
    const wrong = asset.url;
    const entry = await uploadEntry(world);
    assertEquals((await corrected(world, entry)).outcomes, { replaced: 1 });
    assertEquals([media.url === wrong, media.url], [false, asset.url]);
  });
});

Deno.test("review: a repeated correction does not refuse the copy that it committed", async () => {
  await withWorld(async (world) => {
    const { database } = world;
    const { media } = await replaced(world);
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();
    let down = false;
    world.overrides = {
      store: {
        cleanupWindow: database.cleanupWindow,
        snapshot: () =>
          down ? Promise.reject(new Error("down")) : database.snapshot(),
        replace: async (request) => {
          await database.replace(request);
          down = true;
          throw new Error("lost");
        },
      },
    };
    assertEquals(
      await world.run("replace", "--correct", 1, "--execute"),
      "unexpected Error",
    );
    world.overrides = {};
    const good = media.url;
    const again = await world.run("replace", "--correct", 1, "--execute");
    assertEquals([again.outcomes, again.to_compare, media.url], [
      { replaced: 1 },
      0,
      good,
    ]);
  });
});

Deno.test("review: a network that only check saw stays unknown", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    await world.run("retire", "--execute");
    const id = await planId(world);
    let once = true;
    cloudinary.fault = ({ target }) => {
      if (!target.includes("//resa.") || !once) return;
      once = false;
      return new Response(null, {
        status: 404,
        headers: { "server-timing": "cld-newcdn" },
      });
    };
    await world.run("check", "--plan-id", id);
    assertEquals((await world.run("check", "--plan-id", id)).exceptions, {
      network_unknown: 1,
    });
  });
});

Deno.test("review: the last pass and each batch leave the reserve", async () => {
  const low = "allowance_low renews_at=2026-12-30T15:00:00.000Z";
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    await replaced(world, () => {
      cloudinary.add(upload("b"), photo("b"));
      database.add("media", "place:4", cloudinary.url(upload("b"), "jpg"));
    });
    await world.run("retire", "--execute");
    // The cleanup destroyed it, and its name has another photo that is not clean.
    const [name] = [upload("a"), upload("b")].filter((each) =>
      cloudinary.images.has(each)
    );
    cloudinary.destroy(name);
    cloudinary.add(name, photo("again"));
    assertEquals((await world.run("retire", "--execute")).urls.open, 4);
    // After the usage and the first lookup, one call less than it needs.
    cloudinary.remaining = 203;
    const details = cloudinary.count("details");
    assertEquals(await world.run("retire", "--execute"), low);
    assertEquals(cloudinary.count("details"), details);
  });
  // The app used the calls while a batch waited for its URLs.
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    await replaced(world, () => {
      for (let index = 0; index < 21; index++) {
        cloudinary.add(`SENTINELmore${index}`, photo(`more ${index}`));
        database.add(
          "media",
          "place:4",
          cloudinary.url(`SENTINELmore${index}`, "jpg"),
        );
      }
    });
    await world.run("retire", "--execute");
    cloudinary.before = ({ kind }) => {
      if (kind !== "destroy" || cloudinary.count("destroy") < 22) return;
      cloudinary.stale.add("fastly");
      cloudinary.before = ({ kind }) => {
        if (kind === "delivery") cloudinary.remaining = 150;
      };
    };
    for (const name of cloudinary.images.keys()) {
      if (name.startsWith("SENTINELmore")) {
        await cloudinary.fetch(
          cloudinary.url(name).replace("//res.", "//resf."),
          { redirect: "manual" },
        );
      }
    }
    assertEquals(await world.run("retire", "--execute"), low);
    assertEquals(destroyed(world).length, 22);
  });
});

Deno.test("review: a lookup that was wrong once does not end the retirement", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    let lookups = 0;
    cloudinary.fault = ({ kind }) =>
      kind === "lookup" && ++lookups === 1
        ? Response.json({ resources: [] }, {
          headers: {
            "x-featureratelimit-remaining": "400",
            "x-featureratelimit-reset": "Wed, 30 Dec 2026 15:00:00 GMT",
          },
        })
        : undefined;
    await world.run("retire", "--execute");
    assertEquals(destroyed(world), []);
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
    assertEquals(destroyed(world).length, 2);
  });
});

Deno.test("review: a saved file lost in both folders holds back only its original", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database, folders } = world;
    smallWorld(world);
    await world.run("plan");
    const { file } = (await original(world, root)).original;
    const saved = await Deno.readFile(`${folders[0]}/${file}`);
    for (const folder of folders) await Deno.remove(`${folder}/${file}`);
    cloudinary.add("SENTINELnew", photo("new"));
    database.add("media", "place:9", cloudinary.url("SENTINELnew", "jpg"));
    const again = await world.run("plan");
    assertEquals([again.originals, again.blocked], [3, { saved_file: 1 }]);
    await world.run("replace", "--execute");
    assertEquals(database.replacements.length, 2);
    await world.run("retire", "--execute");
    assert(cloudinary.images.has(root));
    assertEquals(cloudinary.count("destroy"), 2);
    // It comes back from a copy of the disk.
    await Deno.writeFile(`${folders[0]}/${file}`, saved);
    assertEquals((await world.run("plan")).blocked, {});
  });
});

Deno.test("review: a definite error of the database stops with its code", async () => {
  await withWorld(async (world) => {
    const { database, cloudinary } = world;
    smallWorld(world);
    await world.run("plan");
    world.overrides = {
      store: {
        cleanupWindow: database.cleanupWindow,
        snapshot: database.snapshot,
        replace: () =>
          Promise.reject(
            Object.assign(new Error("SENTINEL"), {
              name: "PostgresError",
              code: "42501",
            }),
          ),
      },
    };
    assertEquals(
      await world.run("replace", "--execute"),
      "unexpected PostgresError 42501",
    );
    // Not one copy for each holder.
    assertEquals(cloudinary.count("upload"), 1);
  });
});

Deno.test("review: the outputs say what proves less, and what nobody reviewed", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    const { media } = smallWorld(world);
    media.url = media.url.replace(".jpg", ".png");
    database.add("media", "place:1", "https://example.test/a.jpg");
    assertEquals((await world.run("plan")).new_hotlinks, 1);
    database.add("media", "place:1", "https://example.test/b.jpg");
    assertEquals((await world.run("plan")).new_hotlinks, 1);
    assertEquals((await world.run("plan")).new_hotlinks, 0);
    await world.run("replace", "--execute");
    cloudinary.fault = ({ target }) =>
      target.endsWith(".png") && cloudinary.count("destroy") === 0
        ? new Response(null, { status: 404 })
        : undefined;
    assertEquals((await world.run("retire", "--execute")).never_served, 1);
  });
});

Deno.test("review: the extract keeps every field about an author", async () => {
  const author = {
    "ExifIFD:OwnerName": "a",
    "ExifIFD:CameraOwnerName": "b",
    "IFD0:XPAuthor": "c",
    "XMP-dc:Contributor": "d",
    "XMP-iptcCore:CreatorWorkTelephone": "e",
    "IPTC:Contact": "f",
  };
  // Neither a program nor an address of the author is evidence of a right.
  const others = {
    "XMP-xmp:CreatorTool": "g",
    "XMP-iptcCore:CreatorCity": "h",
  };
  await withWorld(async (world) => {
    world.cloudinary.add(
      root,
      photo("root", { ...gps, ...author, ...others }),
    );
    world.database.add("media", "place:1", world.cloudinary.url(root, "jpg"));
    await world.run("plan");
    assertEquals((await original(world, root)).evidence!.fields, author);
  });
});

Deno.test("review: a photo deleted right after its replacement keeps its new URL", async () => {
  for (const others of [0, 1]) {
    await withWorld(async (world) => {
      const { database, folders } = world;
      const { media } = smallWorld(world);
      if (others > 0) database.add("media", "place:1", media.url);
      await world.run("plan");
      world.overrides = {
        store: {
          cleanupWindow: database.cleanupWindow,
          snapshot: database.snapshot,
          replace: async (request) => {
            const outcome = await database.replace(request);
            database.remove(media);
            return outcome;
          },
        },
      };
      const { outcomes } = await world.run(
        "replace",
        "--execute",
        "--entry",
        1,
      );
      assertEquals(outcomes, { replaced: 1 });
      for (const folder of folders) {
        const { originals } = JSON.parse(
          await Deno.readTextFile(`${folder}/provenance.json`),
        );
        const { rows } = originals[0].holders[0];
        assertEquals(
          rows.map(({ new_url }: { new_url: string }) => new_url),
          Array(1 + others).fill(media.url),
        );
      }
    });
  }
});

Deno.test("review: an acceptance withdrawn from other bytes stays withdrawn", async () => {
  for (const command of [["--entry", 1], ["--correct", 1]]) {
    await withWorld(async (world) => {
      const { cloudinary } = world;
      const { media } = smallWorld(world);
      await world.run("plan");
      if (command[0] === "--entry") {
        world.comparison = { ...same, same_transparency: false };
      } else await world.run("replace", "--execute");
      const { url } = media;
      await world.run("replace", "--execute", ...command);
      await world.acceptAll();
      // Clean and of the same size, but not what the person saw.
      const { copies } = (await original(world, root)).holders[0];
      const name = /submissions\/[0-9a-f-]+/.exec(copies.at(-1)!.url)![0];
      cloudinary.images.get(name)!.bytes = encodeImage({
        label: "other",
        mime: "image/webp",
      });
      for (const cache of Object.values(cloudinary.caches)) cache.clear();
      for (let run = 0; run < 2; run++) {
        const waits = await world.run("replace", "--execute", ...command);
        assertEquals([waits.to_compare, media.url], [1, url]);
      }
      await world.acceptAll();
      await world.run("replace", "--execute", ...command);
      assert(media.url !== url);
    });
  }
});

Deno.test("review: a first replacement whose answer was lost is no correction", async () => {
  await withWorld(async (world) => {
    const { database } = world;
    const { media } = smallWorld(world);
    await world.run("plan");
    let down = false;
    world.overrides = {
      store: {
        cleanupWindow: database.cleanupWindow,
        snapshot: () =>
          down ? Promise.reject(new Error("down")) : database.snapshot(),
        replace: async (request) => {
          await database.replace(request);
          down = true;
          throw new Error("lost");
        },
      },
    };
    await world.run("replace", "--execute", "--entry", 1);
    world.overrides = {};
    const wrong = media.url;
    const first = await world.run("replace", "--correct", 1, "--execute");
    assertEquals([first.outcomes, first.to_compare], [{ needs_person: 1 }, 1]);
    await world.acceptAll();
    await world.run("replace", "--correct", 1, "--execute");
    assert(media.url !== wrong);
  });
});

Deno.test("review: more than a hundred images can be retired", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database } = world;
    for (let index = 0; index < 102; index++) {
      const name = `SENTINEL${index}`;
      cloudinary.add(name, photo(name));
      database.add("media", "place:1", cloudinary.url(name, "jpg"));
    }
    cloudinary.remaining = 2000;
    await world.run("plan");
    for (let run = 0; run < 3; run++) await world.run("replace", "--execute");
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 102,
    });
  });
});

Deno.test("review: a run that stops leaves the list of the pairs that wait", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database, folders } = world;
    for (const name of ["SENTINELone", "SENTINELtwo"]) {
      cloudinary.add(name, { ...photo(name), mime: "image/heic" });
      database.add("media", "place:1", cloudinary.url(name, "heic"));
    }
    await world.run("plan");
    // The first pair waits, and the second copy is never made.
    cloudinary.fault = ({ kind }) =>
      kind === "upload" && cloudinary.count("upload") > 1
        ? "lost_request"
        : undefined;
    assert(String(await world.run("replace", "--execute")).startsWith("copy_"));
    const list = await Deno.readTextFile(`${folders[0]}/compare.tsv`);
    assertEquals(list.trimEnd().split("\n").length, 2);
  });
});

Deno.test("review: a window that closes during a run stops the next step", async () => {
  // Before the next copy, and before a copy that was just made is used.
  for (
    const [when, uploads, written] of [["replace", 1, 1], ["upload", 1, 0]]
  ) {
    await withWorld(async (world) => {
      const { cloudinary, database } = world;
      smallWorld(world);
      await world.run("plan");
      const close = () => {
        database.window = {
          open: false,
          reason: "next_start_close",
          next_start: "2026-12-31T03:20:00.000Z",
        };
      };
      if (when === "replace") database.before = close;
      else {
        cloudinary.before = ({ kind }) => {
          if (kind === "upload") close();
        };
      }
      const stopped = await world.run("replace", "--execute");
      assert(String(stopped).startsWith("cleanup_window_next_start_close"));
      assertEquals(
        [cloudinary.count("upload"), database.replacements.length],
        [uploads, written],
      );
    });
  }
});

Deno.test("review: the saved files are written before the manifest that names them", async () => {
  await withWorld(async (world) => {
    const { cloudinary, database, folders } = world;
    smallWorld(world);
    await world.run("plan");
    const before = await world.manifest();
    cloudinary.add("SENTINELnew", photo("new"));
    database.add("media", "place:9", cloudinary.url("SENTINELnew", "jpg"));
    // The second folder cannot take the file.
    await Deno.mkdir(`${folders[1]}/originals/3.jpg`);
    assert(String(await world.run("plan")).startsWith("unexpected"));
    assertEquals(await world.manifest(), before);
  });
});

Deno.test("review: a reused name is not accepted before the gate held", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    // The cleanup destroyed the upload, and another photo has its name.
    cloudinary.destroy(upload("a"));
    cloudinary.add(upload("a"), { label: "again" });
    const id = await planId(world);
    const open = async () =>
      (await world.run("check", "--plan-id", id)).exceptions.url_open;
    assertEquals(await open(), 8);
    await world.run("retire", "--execute");
    assertEquals(await open(), undefined);
  });
});

Deno.test("review: check names a copy or an extract that is not the accepted one", async () => {
  type Edit = (manifest: Manifest) => void;
  const cases: [Edit | null, Record<string, number>][] = [
    [(manifest) => {
      manifest.originals[0].holders[0].rows[0].new_url = null;
    }, { extract_url_missing: 1 }],
    [(manifest) => {
      manifest.originals[0].evidence = null;
    }, { extract_missing: 1 }],
    [(manifest) => {
      manifest.originals[0].holders[0].copies[0].look_at = ["profile"];
    }, { copy_not_accepted: 1 }],
    [null, { extract_missing: 1 }],
  ];
  for (const [edit, expected] of cases) {
    await withWorld(async (world) => {
      const { folders } = world;
      await replaced(world);
      await world.run("retire", "--execute");
      if (edit) {
        await editManifest(world, edit);
        const extract = JSON.stringify(
          provenance(await world.manifest()),
          null,
          2,
        );
        for (const folder of folders) {
          await Deno.writeTextFile(`${folder}/provenance.json`, extract);
        }
      } else {
        // Only while it runs: at its start a command writes a missing one again.
        world.cloudinary.before = () => {
          world.cloudinary.before = () => {};
          return Deno.remove(`${folders[1]}/provenance.json`);
        };
      }
      assertEquals(
        (await world.run("check", "--plan-id", await planId(world)))
          .exceptions,
        expected,
      );
    });
  }
});

Deno.test("review: each phase counts all of its calls", async () => {
  const stopped = "allowance_low renews_at=2026-12-30T15:00:00.000Z";
  const least = async (
    prepare: (world: World) => Promise<unknown>,
    ...command: (string | number)[]
  ) => {
    for (let calls = 0;; calls++) {
      let result: unknown;
      await withWorld(async (world) => {
        await prepare(world);
        world.cloudinary.remaining = 200 + calls;
        result = await world.run(
          command[0] as string,
          ...command.slice(1),
          ...(command[0] === "check"
            ? ["--plan-id", await planId(world)]
            : ["--execute"]),
        );
      });
      if (result !== stopped) return calls;
    }
  };
  // The usage, and then: the lookups of one batch with its repeats, two details
  // for each original and two more for the upload; the listing and one upload;
  // the details of the wrong copy with one repeat.
  assertEquals(await least(replaced, "retire"), 16);
  assertEquals(await least(replaced, "check"), 5);
  assertEquals(await least(replaced, "replace", "--correct", 1), 4);
});

Deno.test("review: nobody can hold an original back with an unusual request", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    const odd = `${cloudinary.url(root)}.jxl`;
    cloudinary.images.get(root)!.derived.add(odd);
    assertEquals((await world.run("retire", "--execute")).originals, {
      retired: 2,
    });
    const { urls } = await original(world, root);
    assertEquals(
      urls.find(({ url }) => url === odd)?.closed?.as,
      "unavailable",
    );
  });
});

Deno.test("review: only an error of the statement decides about its holder", async () => {
  const cases: [string, unknown, Record<string, number>][] = [
    // The row itself: the others go on, and a plain run does not try it again.
    ["23514", { database_23514: 1, replaced: 1 }, {}],
    // Somebody has a lock: it is tried again.
    ["55P03", { outcome_unknown: 1, replaced: 1 }, { replaced: 1 }],
  ];
  for (const [code, expected, later] of cases) {
    await withWorld(async (world) => {
      const { database } = world;
      smallWorld(world);
      await world.run("plan");
      world.overrides = {
        store: {
          cleanupWindow: database.cleanupWindow,
          snapshot: database.snapshot,
          replace: (request) =>
            request.expected === root
              ? Promise.reject(
                Object.assign(new Error("SENTINEL"), {
                  name: "PostgresError",
                  code,
                }),
              )
              : database.replace(request),
        },
      };
      assertEquals(
        (await world.run("replace", "--execute")).outcomes,
        expected,
      );
      world.overrides = {};
      assertEquals((await world.run("replace", "--execute")).outcomes, later);
      const again = await world.run("replace", "--execute", "--entry", 1);
      assertEquals([again.entries, again.problems], [{ replaced: 2 }, {}]);
    });
  }
});

Deno.test("review: a folder of another plan is not written over", async () => {
  await withWorld(async (world) => {
    const { folders } = world;
    smallWorld(world);
    await world.run("plan");
    const path = `${folders[1]}/provenance.json`;
    const other = JSON.stringify({ plan_id: "another", originals: [] });
    await Deno.writeTextFile(path, other);
    await Deno.remove(`${folders[1]}/manifest.json`);
    assertEquals(await world.run("plan"), "folders_differ");
    assertEquals(await Deno.readTextFile(path), other);
    // Also when only its photos are left.
    await Deno.remove(path);
    const file = `${folders[1]}/originals/1.jpg`;
    const right = await Deno.readTextFile(file);
    await Deno.writeTextFile(file, other);
    assertEquals(await world.run("plan"), "folders_differ");
    assertEquals(await Deno.readTextFile(file), other);
    // The right photos without a manifest are a first plan that was interrupted.
    await Deno.writeTextFile(file, right);
    assertEquals((await world.run("plan")).refreshed, true);
  });
});

Deno.test("review: a URL that nobody could ask before the destroy is not counted", async () => {
  await withWorld(async (world) => {
    await replaced(world);
    world.cloudinary.destroy(upload("a"));
    assertEquals((await world.run("retire", "--execute")).never_served, 0);
  });
});

Deno.test("review: the gate needs the exact URL of every row", async () => {
  await withWorld(async (world) => {
    await replaced(world);
    await editManifest(world, ({ originals }) => {
      const { holders, urls } = originals.find(({ public_id }) =>
        public_id === root
      )!;
      // A text that is none of the four forms, as an escaped letter.
      const { url } = holders[0].rows[0];
      holders[0].rows[0].url = url.replace("root1", "roo%741");
      assert(!urls.some(({ url }) => url === holders[0].rows[0].url));
    });
    assertEquals((await world.run("retire")).outcomes, {
      ready: 1,
      urls_missing: 1,
    });
  });
});

Deno.test("review: the URLs of a reused name are not retired", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    cloudinary.destroy(upload("a"));
    cloudinary.add(upload("a"), { label: "again" });
    const url = cloudinary.url(upload("a"), "jpg", "w_300");
    cloudinary.images.get(upload("a"))!.derived.add(url);
    await world.run("retire", "--execute");
    const { urls } = await original(world, upload("a"));
    assert(!urls.some((known) => known.url === url));
  });
});

Deno.test("review: an original that is found again loses its old proofs", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    await world.run("retire", "--execute");
    cloudinary.add(root, photo("root"), {
      assetId: (await original(world, root)).asset_id,
    });
    cloudinary.fault = ({ kind }) =>
      kind === "destroy"
        ? Response.json({ error: {} }, { status: 500 })
        : undefined;
    await world.run("retire", "--execute");
    const { gone_at, urls } = await original(world, root);
    assertEquals([gone_at, urls.every(({ closed }) => closed === null)], [
      null,
      true,
    ]);
  });
});

Deno.test("review: an unusual URL of a reused name waits alone", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    await replaced(world);
    const odd = `${cloudinary.url(upload("a"))}.jxl`;
    cloudinary.images.get(upload("a"))!.derived.add(odd);
    await world.run("retire", "--execute");
    cloudinary.add(upload("a"), { label: "again" });
    const { urls } = await original(world, upload("a"));
    assert(urls.some(({ url }) => url === odd));
    // Every form of the new image is served, the unusual one too.
    cloudinary.fault = ({ target }) => {
      const network = /res([acf]?)\./.exec(target)?.[1] ?? "";
      return target.endsWith(".jxl")
        ? new Response("jxl", {
          headers: {
            "server-timing": `cld-${
              { a: "akam", c: "cloudflare" }[network] ?? "fastly"
            }`,
          },
        })
        : undefined;
    };
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      { url_open: 1 },
    );
  });
});

Deno.test("review: a network that any answer names stays known", async () => {
  const named = (body: BodyInit | null, status: number) =>
    new Response(body, { status, headers: { "server-timing": "cld-newcdn" } });
  type Answer = (world: World, target: string) => Response | undefined;
  const cases: [string, "retire" | "check", Answer][] = [
    // Served, so the proof of a reuse decides, and it never sees the name.
    [
      "the first request of a reused URL",
      "retire",
      ({ cloudinary }, target) =>
        target.includes(upload("a")) && cloudinary.count("destroy") > 1
          ? named("old", 200)
          : undefined,
    ],
    [
      "the same, right before a stop: reused",
      "retire",
      ({ cloudinary }, target) => {
        if (!target.includes(upload("a")) || cloudinary.count("destroy") < 2) {
          return;
        }
        cloudinary.remaining = 201;
        return named("old", 200);
      },
    ],
    [
      "an answer that breaks off",
      "retire",
      ({ cloudinary }, target) =>
        target.includes("//resa.") && cloudinary.count("destroy") > 0
          ? named(
            new ReadableStream({
              pull: (controller) => controller.error(new Error("cut")),
            }),
            404,
          )
          : undefined,
    ],
    [
      "a request before the destroy",
      "retire",
      ({ cloudinary }, target) =>
        target.includes(root) && cloudinary.count("destroy") === 0
          ? named(null, 200)
          : undefined,
    ],
    ["the audit of a copy", "check", ({ cloudinary }, target) => {
      const name = /submissions\/[0-9a-f-]{36}/.exec(target)?.[0];
      return name
        ? named(cloudinary.images.get(name)!.bytes as BodyInit, 200)
        : undefined;
    }],
  ];
  for (const [label, command, answer] of cases) {
    await withWorld(async (world) => {
      const { cloudinary } = world;
      await replaced(world);
      if (command === "check") await world.run("retire", "--execute");
      const id = await planId(world);
      const args = command === "check" ? ["--plan-id", id] : ["--execute"];
      let once = true;
      cloudinary.fault = ({ kind, target }) => {
        const response = once && kind === "delivery"
          ? answer(world, target)
          : undefined;
        if (response) once = false;
        return response;
      };
      if (label.includes("reused")) {
        cloudinary.before = ({ kind }) => {
          if (kind === "lookup" && cloudinary.count("destroy") === 2) {
            cloudinary.before = () => {};
            cloudinary.destroy(upload("a"));
            cloudinary.add(upload("a"), { label: "again" });
          }
        };
      }
      await world.run(command, ...args);
      assert(!once, label);
      cloudinary.fault = () => undefined;
      cloudinary.remaining = 500;
      assertEquals(
        (await world.manifest()).unknown_networks,
        ["newcdn"],
        label,
      );
      const { exceptions } = await world.run("check", "--plan-id", id);
      assertEquals(exceptions.network_unknown, 1, label);
    });
  }
});

Deno.test("review: every request of the details leaves the reserve", async () => {
  await withWorld(async (world) => {
    const { cloudinary } = world;
    smallWorld(world);
    // The app uses the others in the meantime.
    cloudinary.before = ({ kind }) => {
      if (kind === "details") cloudinary.remaining = 201;
    };
    assertEquals(
      await world.run("plan"),
      "allowance_low renews_at=2026-12-30T15:00:00.000Z",
    );
    assertEquals([cloudinary.count("details"), cloudinary.remaining], [1, 200]);
  });
});

Deno.test("review: a recovery that stops can be repeated", async () => {
  await withWorld(async (world) => {
    const { cloudinary, folders } = world;
    smallWorld(world);
    await world.run("plan");
    const { file } = (await original(world, root)).original;
    for (const folder of folders) await Deno.remove(`${folder}/${file}`);
    await Deno.remove(`${folders[1]}/manifest.json`);
    cloudinary.fault = ({ kind }) =>
      kind === "usage" ? "lost_request" : undefined;
    assert(typeof await world.run("plan") === "string");
    cloudinary.fault = () => undefined;
    const again = await world.run("plan");
    assertEquals([again.refreshed, again.blocked], [true, { saved_file: 1 }]);
  });
});

Deno.test("review: a network named inside the proof of a reuse outlives a stop", async () => {
  for (const command of ["check", "retire"]) {
    for (const folderLost of [false, true]) {
      const label = `${command}, folder lost: ${folderLost}`;
      await withWorld(async (world) => {
        const { cloudinary, folders } = world;
        await replaced(world);
        const reuse = () => {
          cloudinary.destroy(upload("a"));
          cloudinary.add(upload("a"), { label: "again" });
        };
        if (command === "check") {
          await world.run("retire", "--execute");
          reuse();
        } else {
          cloudinary.before = ({ kind }) => {
            if (kind !== "lookup" || cloudinary.count("destroy") < 2) return;
            cloudinary.before = () => {};
            reuse();
          };
        }
        const id = await planId(world);
        // Only the audit of the new image names it, then the last lookup fails.
        let named = false;
        const manifest = `${folders[1]}/manifest.json`;
        cloudinary.fault = ({ kind }) => {
          const { bytes } = cloudinary.images.get(upload("a")) ?? {};
          const proof = cloudinary.count("destroy") > 1 &&
            cloudinary.requests.at(-2)?.kind === "details";
          if (kind === "delivery" && proof && !named && bytes) {
            named = true;
            return new Response(bytes as BodyInit, {
              headers: { "server-timing": "cld-newcdn" },
            });
          }
          if (kind !== "details" || !named) return;
          if (folderLost) {
            Deno.renameSync(manifest, `${manifest}.kept`);
            Deno.mkdirSync(manifest);
          }
          return "lost_request";
        };
        const args = command === "check" ? ["--plan-id", id] : ["--execute"];
        assertEquals(
          await world.run(command, ...args),
          `cloudinary_no_usable_answer${
            folderLost ? " network_not_saved" : ""
          }`,
          label,
        );
        if (folderLost) return;
        for (const folder of [0, 1] as const) {
          assertEquals(
            (await world.manifest(folder)).unknown_networks,
            ["newcdn"],
            label,
          );
        }
        cloudinary.fault = () => undefined;
        const { accepted, exceptions } = await world.run(
          "check",
          "--plan-id",
          id,
        );
        assertEquals([accepted, exceptions.network_unknown], [false, 1], label);
      });
    }
  }
});

Deno.test("review: a network that a stopped plan saw stays known", async () => {
  const cases = [
    ["original_not_read", "the answer that stops it"],
    ["original_not_read", "an answer that comes after the stop"],
    ["identity_changed", "an answer before a later stop"],
  ];
  for (const first of [true, false]) {
    for (const [reason, label] of cases) {
      await withWorld(async (world) => {
        const { cloudinary, database, folders } = world;
        if (first) smallWorld(world);
        else await replaced(world);
        for (const name of ["SENTINELnew", "SENTINELslow"]) {
          cloudinary.add(name, photo(name));
          database.add("media", "place:9", cloudinary.url(name, "jpg"));
        }
        const named = (body: BodyInit | null, status: number) =>
          new Response(body, {
            status,
            headers: { "server-timing": "cld-newcdn" },
          });
        const late = label.includes("after the stop");
        cloudinary.fault = ({ kind, target }) => {
          if (reason === "identity_changed") {
            if (kind === "details") cloudinary.images.delete(target);
            return target.includes("SENTINELnew") && kind === "delivery"
              ? named(
                cloudinary.images.get("SENTINELnew")!.bytes as BodyInit,
                200,
              )
              : undefined;
          }
          if (target.includes("SENTINELnew")) {
            return late ? "lost_request" : named(null, 500);
          }
        };
        if (late) {
          const { fetch } = cloudinary;
          world.overrides = {
            fetch: async (input, init) => {
              if (!String(input).includes("SENTINELslow")) {
                return await fetch(input, init);
              }
              await new Promise((resolve) => setTimeout(resolve, 50));
              return named(null, 500);
            },
          };
        }
        const result = await world.run("plan");
        if (first) {
          // Nothing is planned yet, so no manifest can keep it.
          assertEquals(result, `${reason} network_not_saved`, label);
          const names = [...Deno.readDirSync(folders[0])].map(({ name }) =>
            name
          );
          assertEquals(names.includes("manifest.json"), false, label);
        } else {
          assertEquals(result, reason, label);
          assertEquals(
            (await world.manifest()).unknown_networks,
            ["newcdn"],
            label,
          );
        }
      });
    }
  }
});

Deno.test("review: a first plan that stops without a new network says only why", async () => {
  await withWorld(async (world) => {
    smallWorld(world);
    world.cloudinary.fault = ({ kind }) =>
      kind === "delivery" ? "lost_request" : undefined;
    assertEquals(await world.run("plan"), "original_not_read");
  });
});
