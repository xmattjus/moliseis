import { assertEquals, assertRejects } from "jsr:@std/assert@1";

import {
  copyPassed,
  copySourceUrl,
  deliveryForms,
  destroyPassed,
  exifTool,
  listingOrder,
  listingResume,
  listingStart,
  orientationByPixels,
  personalMetadataTags,
  secondsUntilCdnStops,
  SIGNATURE_AGES_SECONDS,
  signatureValidityPassed,
  visualSize,
} from "./verify_cloudinary_image_hygiene.ts";

// CI runs every tool test without ExifTool; these run only when it is granted.
const ignore = Deno.permissions.querySync({ name: "run", command: "exiftool" })
  .state !== "granted";
const fixtures = new URL("./fixtures/cloudinary_hygiene/", import.meta.url);
const files = [
  "jpeg_small.jpg",
  "jpeg_large.jpg",
  "jpeg_orientation.jpg",
  "png_meta.png",
  "webp_meta.webp",
  "heic_meta.heic",
  "gif_meta.gif",
];

async function stripped(file: string): Promise<Uint8Array> {
  const path = await Deno.makeTempFile({
    suffix: file.slice(file.indexOf(".")),
  });
  try {
    await Deno.copyFile(new URL(file, fixtures), path);
    const result = await new Deno.Command("exiftool", {
      args: ["-q", "-overwrite_original", "-all=", path],
    }).output();
    if (!result.success) throw new Error("exiftool strip failed");
    return await Deno.readFile(path);
  } finally {
    await Deno.remove(path);
  }
}

Deno.test({
  name: "fixtures carry sentinel, capture time and GPS metadata",
  ignore,
}, async () => {
  for (const file of files) {
    const tags = personalMetadataTags(
      await exifTool(await Deno.readFile(new URL(file, fixtures))),
    );
    assertEquals(tags.some((tag) => tag.includes("GPS")), true, file);
    // GIF holds no EXIF, so its author is XMP Creator.
    assertEquals(
      tags.some((tag) => /:(Artist|Creator)$/.test(tag)),
      true,
      file,
    );
    assertEquals(
      tags.some((tag) => tag.endsWith(":DateTimeOriginal")),
      true,
      file,
    );
  }
});

Deno.test({ name: "a GIF comment counts as metadata", ignore }, async () => {
  const tags = personalMetadataTags(
    await exifTool(await Deno.readFile(new URL("gif_meta.gif", fixtures))),
  );
  assertEquals(tags.includes("File:Comment"), true);
});

Deno.test({
  name: "a fully stripped copy reports no personal metadata",
  ignore,
}, async () => {
  for (const file of files) {
    assertEquals(
      personalMetadataTags(await exifTool(await stripped(file))),
      [],
      file,
    );
  }
});

Deno.test(
  { name: "visual size applies a remaining EXIF orientation", ignore },
  async () => {
    const oriented = await exifTool(
      await Deno.readFile(new URL("jpeg_orientation.jpg", fixtures)),
    );
    assertEquals(visualSize(oriented), { width: 200, height: 300 });
    // Stripping the tag without rotating the pixels shows the wrong orientation.
    assertEquals(
      visualSize(await exifTool(await stripped("jpeg_orientation.jpg"))),
      { width: 300, height: 200 },
    );
  },
);

Deno.test(
  { name: "pixel check sees the intended orientation", ignore },
  async () => {
    const original = await Deno.readFile(
      new URL("jpeg_orientation.jpg", fixtures),
    );
    assertEquals(orientationByPixels(original, await exifTool(original)), true);
    // Dropping the tag without rotating the pixels breaks the orientation.
    const bare = await stripped("jpeg_orientation.jpg");
    assertEquals(orientationByPixels(bare, await exifTool(bare)), false);
  },
);

function fakeFetch(statuses: (number | "throw")[]): typeof fetch {
  let call = 0;
  return () => {
    const status = statuses[Math.min(call++, statuses.length - 1)];
    return status === "throw"
      ? Promise.reject(new TypeError("network"))
      : Promise.resolve(new Response(null, { status }));
  };
}

Deno.test("only a 404 proves the CDN stopped serving", async () => {
  const stopped = await secondsUntilCdnStops(
    "https://example.test/x",
    5,
    fakeFetch([200, 503, "throw", 404]),
    0,
  );
  assertEquals(typeof stopped.seconds, "number");
  assertEquals(stopped.transientErrors, 2);
  const served = await secondsUntilCdnStops(
    "https://example.test/x",
    0,
    fakeFetch([200, 500]),
    0,
  );
  assertEquals(served.seconds, null);
});

Deno.test("a 404 answered after the deadline does not count", async () => {
  const late =
    (() =>
      new Promise<Response>((resolve) =>
        setTimeout(() => resolve(new Response(null, { status: 404 })), 120)
      )) as unknown as typeof fetch;
  const result = await secondsUntilCdnStops(
    "https://example.test/x",
    0.05,
    late,
    0,
  );
  assertEquals(result.seconds, null);
});

Deno.test("destroy check fails when any task 1.2 property fails", () => {
  const byPublicId = {
    destroy_attempts: [
      { method: "upload_api_destroy_public_id", status: 200, result: "ok" },
    ],
    lookup_after_destroy: "absent",
    cdn: { seconds: 30, transientErrors: 0 },
    reupload_has_new_asset_id: true,
    new_object_downloadable: true,
  };
  assertEquals(destroyPassed(byPublicId), true);
  assertEquals(
    destroyPassed({
      ...byPublicId,
      cdn: { seconds: null, transientErrors: 0 },
    }),
    false,
  );
  assertEquals(
    destroyPassed({ ...byPublicId, new_object_downloadable: false }),
    false,
  );

  // By asset_id the stale retry must also leave the new object alone.
  const byAssetId = {
    ...byPublicId,
    destroy_attempts: [
      ...byPublicId.destroy_attempts.map((a) => ({ ...a, result: "error" })),
      { method: "upload_api_asset_id:destroy", status: 200, result: "ok" },
    ],
    stale_retry: {
      method: "upload_api_asset_id:destroy",
      status: 200,
      result: "not found",
    },
    new_object_survives_stale_retry: true,
  };
  assertEquals(destroyPassed(byAssetId), true);
  assertEquals(
    destroyPassed({
      ...byAssetId,
      stale_retry: { ...byAssetId.stale_retry, result: "ok" },
    }),
    false,
  );
  const { stale_retry: _, ...withoutRetry } = byAssetId;
  assertEquals(destroyPassed(withoutRetry), false);
});

Deno.test("signature validity passes only for a one-hour limit", () => {
  const results = (accepted: boolean[]) =>
    SIGNATURE_AGES_SECONDS.map((age_seconds, i) => ({
      age_seconds,
      accepted: accepted[i],
      ...(accepted[i] ? {} : { error: "upload failed (401 Stale request)" }),
    }));
  assertEquals(signatureValidityPassed(results([true, false, false])), true);
  assertEquals(signatureValidityPassed(results([true, true, false])), false);
  assertEquals(signatureValidityPassed(results([false, false, false])), false);
  assertEquals(
    signatureValidityPassed([
      { age_seconds: 3300, accepted: true },
      { age_seconds: 3900, accepted: false, error: "request_failed" },
      { age_seconds: 7200, accepted: false, error: "request_failed" },
    ]),
    false,
  );
});

Deno.test("the copy source is the versioned original without extension", () => {
  const url =
    "https://res.cloudinary.com/demo/image/upload/v1712345678/content_submissions/abc.webp";
  assertEquals(
    copySourceUrl("demo", url, "content_submissions/abc"),
    "https://res.cloudinary.com/demo/image/upload/v1712345678/content_submissions/abc",
  );
  let refused = false;
  try {
    copySourceUrl("demo", url.replace("/v1712345678", ""), "x");
  } catch {
    refused = true;
  }
  assertEquals(refused, true);
});

Deno.test("a copy passes only if its source carried metadata", () => {
  const clean = {
    sourceHasMetadata: true,
    format: "webp",
    personal: [],
    auditCategories: [],
    auditInspected: true,
    orientationOk: true,
  };
  assertEquals(copyPassed(clean), true);
  assertEquals(copyPassed({ ...clean, sourceHasMetadata: false }), false);
  assertEquals(copyPassed({ ...clean, format: "jpg" }), false);
  assertEquals(copyPassed({ ...clean, auditCategories: ["location"] }), false);
  assertEquals(copyPassed({ ...clean, auditInspected: false }), false);
});

Deno.test("delivery forms cover versioned, unversioned and transformed", () => {
  const forms = deliveryForms(
    "https://res.cloudinary.com/demo/image/upload/v17/submissions/id-1.webp",
  );
  assertEquals(forms, {
    versioned:
      "https://res.cloudinary.com/demo/image/upload/v17/submissions/id-1.webp",
    unversioned:
      "https://res.cloudinary.com/demo/image/upload/submissions/id-1.webp",
    unversioned_no_extension:
      "https://res.cloudinary.com/demo/image/upload/submissions/id-1",
    transformed:
      "https://res.cloudinary.com/demo/image/upload/w_400/v17/submissions/id-1.webp",
  });
});

Deno.test("listing order tells creation order from name order", () => {
  const created = ["p/d", "p/c", "p/b"];
  assertEquals(listingOrder(["p/d", "p/c"], created), "created_at_asc");
  assertEquals(listingOrder(["p/b", "p/c"], created), "public_id_asc");
  assertEquals(listingOrder(["p/c", "p/b"], created), "other");
});

/** A Cloudinary that sorts a prefix by name, as its documentation says. */
function fakeCloudinary(cursorStatus = 200, unlistedReads = 0) {
  const stored = new Set<string>();
  const fetchImpl = (input: unknown, init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname.endsWith("/image/upload") && init?.method === "POST") {
      const id = String((init.body as FormData).get("public_id"));
      stored.add(id);
      return Promise.resolve(Response.json({
        secure_url: `https://res.cloudinary.com/demo/image/upload/v1/${id}`,
        asset_id: id,
        width: 1,
        height: 1,
      }));
    }
    const cursor = url.searchParams.get("next_cursor");
    if (cursor && cursorStatus !== 200) {
      return Promise.resolve(
        Response.json({ error: { message: "x" } }, { status: cursorStatus }),
      );
    }
    const max = Number(url.searchParams.get("max_results"));
    // The newest object is listed late.
    const visible = [...stored].slice(0, unlistedReads-- > 0 ? -1 : undefined);
    const rest = visible.sort().filter((id) => !cursor || id > cursor);
    return Promise.resolve(Response.json({
      resources: rest.slice(0, max).map((public_id) => ({ public_id })),
      ...(rest.length > max ? { next_cursor: rest[max - 1] } : {}),
    }));
  };
  return Object.assign(fetchImpl as typeof fetch, { stored });
}

Deno.test("the listing gate saves its cursor whatever the order", {
  ignore,
}, async () => {
  const config = {
    cloudName: "demo",
    apiKey: "k",
    apiSecret: "s",
    uploadPreset: "p",
  };
  const realFetch = globalThis.fetch;
  const dir = await Deno.makeTempDir();
  const path = `${dir}/state.json`;
  const start = (created: Set<string>) =>
    listingStart(config, "run", "f_webp", path, created, 0);
  const resume = (created: Set<string>) =>
    listingResume(config, "f_webp", path, created, 0);
  try {
    // An object that is never listed: the reason is named, no file is left.
    globalThis.fetch = fakeCloudinary(200, Infinity);
    await assertRejects(() => start(new Set()), Error, "2 of the 3");
    await assertRejects(() => Deno.stat(path), Deno.errors.NotFound);

    globalThis.fetch = fakeCloudinary(200, 3);
    const created = new Set<string>();
    const started = await start(created);
    assertEquals([started.order, started.pass], ["public_id_asc", true]);
    assertEquals(created.size, 0); // kept until the resume
    const saved = JSON.parse(await Deno.readTextFile(path));

    // A second start must not overwrite the saved cursor.
    await assertRejects(() => start(created), Deno.errors.AlreadyExists);
    // Too early: nothing is scheduled for destruction.
    await assertRejects(() => resume(created), Error, "nothing was changed");
    assertEquals(created.size, 0);

    saved.saved_at = new Date(Date.now() - 24 * 3_600_000).toISOString();
    await Deno.writeTextFile(path, JSON.stringify(saved));
    const resumed = await resume(created);
    assertEquals([resumed.cursor_accepted, resumed.pass], [true, true]);
    assertEquals(created.size, 4);

    // A refused cursor is a verdict; a rate limit is not.
    const failing = (status: number) => {
      const fake = fakeCloudinary(status);
      saved.public_ids.forEach((id: string) => fake.stored.add(id));
      return fake;
    };
    globalThis.fetch = failing(400);
    assertEquals((await resume(new Set())).cursor_accepted, false);
    globalThis.fetch = failing(420);
    const kept = new Set<string>();
    await assertRejects(() => resume(kept), Error, "HTTP 420");
    assertEquals([...kept], [`${saved.prefix}e`]);
  } finally {
    globalThis.fetch = realFetch;
    await Deno.remove(dir, { recursive: true });
  }
});
