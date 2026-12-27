import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { createClient } from "npm:@supabase/supabase-js@2.112.3";
import type { Sql } from "npm:postgres@3.4.5";

import type { Database } from "../functions/_shared/database.types.ts";
import { createAdminSubmissionStore } from "../functions/admin-content-submissions/admin_submission_store.ts";
import {
  createCleanupStore,
  createHandler,
} from "../functions/cleanup-submission-images/index.ts";
import {
  auditUrls,
  parseUrlList,
  summarize,
} from "../tools/audit_image_metadata.ts";
import {
  accept,
  check,
  dryRun,
  execute,
  loadManifest,
  parseExport,
  plan,
} from "../tools/repair_submission_images.ts";
import {
  cloud,
  type FakeImage,
  lateText,
  project,
  Services,
} from "../tools/repair_submission_images_fixtures.ts";
import {
  addAssets,
  assetCount,
  type AssetOutcome,
  associate,
  copy,
  databaseClient,
  type DbBigint,
  insertAsset,
  minutesFromNow,
  newUploadId,
  promote,
  receipt,
  submit,
  withSubmission,
} from "./submission_image_fixtures.ts";

const hash = "a".repeat(64);
const uuid = "0f8fad5b-d9cb-469f-a165-70867728950e";

async function identity(sql: Sql, url: string): Promise<string | null> {
  const [row] = await sql<{ id: string | null }[]>`
    select public.managed_image_public_id(${url}) as id
  `;
  return row.id;
}

async function ambiguous(sql: Sql, url: string): Promise<boolean> {
  const [row] = await sql<{ value: boolean }[]>`
    select public.is_ambiguous_managed_image_url(${url}) as value
  `;
  return row.value;
}

/** What the Admin validator accepted before copies, storing the raw string. */
function acceptedBeforeCopies(url: string): boolean {
  const parsed = new URL(url);
  return parsed.protocol === "https:" &&
    parsed.hostname === "res.cloudinary.com";
}

async function unreferenced(
  sql: Sql,
  images: { public_id: string; created_at: string | null }[],
): Promise<string[]> {
  const rows = await sql<{ public_id: string }[]>`
    select public_id from public.unreferenced_submission_images(${
    sql.json(images)
  })
  `;
  return rows.map((row) => row.public_id).sort(); // The contract is a set.
}

async function lookup(sql: Sql, userId: string, key: string) {
  return [
    ...await sql<{ outcome: string; submission_id: DbBigint | null }[]>`
    select * from public.find_content_submission_replay(${userId}::uuid, ${key}::uuid)
  `,
  ];
}

async function waitForLock(sql: Sql, name: string): Promise<void> {
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    const [row] = await sql<{ wait_event_type: string | null }[]>`
      select wait_event_type from pg_stat_activity where application_name = ${name}
    `;
    if (row?.wait_event_type === "Lock") return;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  throw new Error(`Session ${name} did not wait on its lock`);
}

const publicIdOf = (url: string) =>
  url.replace(/^.*\/(submissions\/[^.]+)\..*$/, "$1");

Deno.test("canonical identity ignores cloud, version, extension, transformations and query", async () => {
  const sql = databaseClient();
  try {
    for (
      const publicId of [`content_submissions/${hash}`, `submissions/${uuid}`]
    ) {
      for (
        const path of [
          `demo/image/upload/v1/${publicId}.jpg`,
          `other/image/upload/v1766000000/${publicId}.webp`,
          `demo/image/upload/${publicId}`,
          `demo/image/upload/w_400/${publicId}`,
          `demo/image/upload/c_fill,w_400,h_300/f_auto/q_auto/v12/${publicId}.png`,
          `demo/image/upload/s--AbC-_12--/t_media_lib_thumb/v1/${publicId}`,
          `demo/image/upload/v1/${publicId}.jpg?_a=x`,
          `demo/image/upload/v1/${publicId}#fragment`,
        ]
      ) {
        for (
          const host of [
            "https://res.cloudinary.com",
            "https://res.cloudinary.com:443",
            "https://res.cloudinary.com:",
            "https://res.cloudinary.com:0443",
            "HTTPS://RES.CLOUDINARY.COM:443",
          ]
        ) {
          const url = `${host}/${path}`;
          assert(acceptedBeforeCopies(url), url);
          assertEquals(await identity(sql, url), publicId, url);
          assertEquals(await ambiguous(sql, url), false, url);
        }
      }
      for (
        const url of [
          `https://example.test/demo/image/upload/v1/${publicId}.jpg`,
          `https://res.cloudinary.com.example.test/demo/image/upload/v1/${publicId}.jpg`,
          `https://res.cloudinary.com:443.example.test/demo/image/upload/v1/${publicId}.jpg`,
          `https://res.cloudinary.com:443@example.test/demo/image/upload/v1/${publicId}.jpg`,
          `https://example.test/?u=https://res.cloudinary.com/demo/image/upload/v1/${publicId}.jpg`,
          `https://res.cloudinary.com/demo/image/upload/v1/folder/${publicId}.jpg`,
          `https://res.cloudinary.com/demo/image/upload/folder/${publicId}.jpg`,
          `https://res.cloudinary.com/demo/image/upload/v1/${publicId}0.jpg`,
          `https://res.cloudinary.com/demo/image/upload/v1/${publicId}/other.jpg`,
          "https://res.cloudinary.com/demo/image/upload/v1/random.jpg",
        ]
      ) assertEquals(await identity(sql, url), null, url);
    }
    // The two namespaces share a suffix and must never be confused.
    assertEquals(
      await identity(
        sql,
        `https://res.cloudinary.com/demo/image/upload/v1/submissions/${hash}.jpg`,
      ),
      null,
    );
  } finally {
    await sql.end();
  }
});

/** Forms accepted before copies that name an upload without an identity. */
const ambiguousForms = (upload: string) => {
  const [folder, name] = upload.split("/");
  const at = "https://res.cloudinary.com/demo/image/upload/v1";
  return [
    `https://user:secret@res.cloudinary.com/demo/image/upload/v1/${upload}.jpg`,
    `https://res%2Ecloudinary.com/demo/image/upload/v1/${upload}.jpg`,
    `https://res.\uff43loudinary.com/demo/image/upload/v1/${upload}.jpg`,
    `https:///res.cloudinary.com/demo/image/upload/v1/${upload}.jpg`,
    `https://res.cloudinary.com/demo//image/upload/v1/${upload}.jpg`,
    `https://res.cloudinary.com/demo\\image/upload/v1/${folder}\\${name}.jpg`,
    `https://res.cloudinary.com/demo/image/private/v1/${upload}.jpg`,
    `https://res.cloudinary.com/demo/iu/v1/${upload}.jpg`,
    `${at}/./${upload}.jpg`,
    `${at}/x/../${upload}.jpg`,
    `${at}/${folder}/x/%2e%2e/${name}.jpg`,
    `${at}/${folder.replace("s", "%73")}/${name}.jpg`,
    `${at}/${folder}%2F${name}.jpg`,
    `${at}/${folder}/%${name.charCodeAt(0).toString(16)}${name.slice(1)}.jpg`,
    `${at}/${folder}/${name.slice(0, 9)}\n${name.slice(9)}.jpg`,
    `${at}/${upload}.jpg `,
  ];
};

Deno.test("a managed image named in an unrecognized form is ambiguous, and nothing else is", async () => {
  const sql = databaseClient();
  try {
    for (
      const publicId of [`content_submissions/${hash}`, `submissions/${uuid}`]
    ) {
      for (const url of ambiguousForms(publicId)) {
        assert(acceptedBeforeCopies(url), url);
        assertEquals(await identity(sql, url), null, url);
        assertEquals(await ambiguous(sql, url), true, url);
      }
      // Another site can show one of our images, and a host that mentions
      // Cloudinary can be a delivery host.
      const delivery =
        `https://res.cloudinary.com/demo/image/upload/v1/${publicId}.jpg`;
      const encoded = encodeURIComponent(delivery);
      for (
        const url of [
          `https://example.test/?u=${delivery}`,
          `https://example.test/?u=${encoded}`,
          `https://example.test/?u=${encodeURIComponent(encoded)}`,
          `https://example.test/?u=${encoded.replaceAll(".", "%252E")}`,
          `https://example.test/res.cloudinary.com/demo/${publicId}.jpg`,
          `https://demo-res.cloudinary.com/image/upload/v1/${publicId}.jpg`,
          `https://res.cloudinary.com./demo/image/upload/v1/${publicId}.jpg`,
          `https://cloudinary.example.test/image/upload/v1/${publicId}.jpg`,
        ]
      ) assertEquals(await ambiguous(sql, url), true, url);
      // The word alone, away from the host, names no Cloudinary image.
      for (
        const url of [
          `https://example.test/demo/image/upload/v1/${publicId}.jpg`,
          `https://example.test/cloudinary-backup/${publicId}.jpg`,
          `https://example.test/${publicId}.jpg?from=cloudinary`,
          `https://example.test/cloudinary%2F${encodeURIComponent(publicId)}`,
        ]
      ) assertEquals(await ambiguous(sql, url), false, url);
    }
    for (
      const url of [
        "https://res.cloudinary.com/demo/image/upload/v1/random.webp",
        "https://res.cloudinary.com/demo/image/upload/v1/Castello%20di%20Citt%C3%A0%2Funo.jpg",
        `https://res.cloudinary.com/demo/image/upload/v1/${uuid}.jpg`,
        "https://res.cloudinary.com/other/image/fetch/https%3A%2F%2Fexample.test%2Fa.jpg",
        "https://www.citt\u00e0.example.test/foto%2Fa.jpg",
        "https://example.test/100%.jpg",
        "https://example.test/%00%ff.jpg",
      ]
    ) assertEquals(await ambiguous(sql, url), false, url);
  } finally {
    await sql.end();
  }
});

Deno.test("an explicit HTTPS port cannot hide an image from the cleanup or from promotion", async () => {
  await withSubmission(async (sql, { id, city }) => {
    const upload = newUploadId();
    const legacy = receipt(upload);
    legacy.url = legacy.url.replace(".com/", ".com:443/");
    const listed = [
      { public_id: upload, created_at: minutesFromNow(-72 * 60) },
    ];
    assertEquals(await unreferenced(sql, listed), [upload]);
    const assetId = await insertAsset(sql, id, legacy);
    assertEquals(await unreferenced(sql, listed), []);
    assertEquals(
      (await promote(sql, id)).outcome,
      "asset_not_sanitized",
    );
    // The same upload under its usual URL replays the historical row.
    assertEquals(
      await associate(sql, id, copy({ sourceReceipt: receipt(upload, 2) })),
      {
        outcome: "replayed",
        id: assetId,
        url: legacy.url,
        width: legacy.width,
        height: legacy.height,
      },
    );

    await sql`
      with place as (
        insert into public.places (name, latitude, longitude, city_id)
        select 'Image hygiene', 41, 14, id from public.cities where name = ${city}
        returning id
      )
      insert into public.media (url, width, height, place_id)
      select ${legacy.url}, 1, 1, id from place
    `;
    await sql`delete from public.submissions_assets where id = ${assetId}`;
    assertEquals(await unreferenced(sql, listed), []);
    await sql`delete from public.media where url = ${legacy.url}`;
    assertEquals(await unreferenced(sql, listed), [upload]);
  });
});

Deno.test("an ambiguous reference stops every destruction, and its promotion", async () => {
  await withSubmission(async (sql, { id, city }) => {
    const orphan = newUploadId();
    const listed = [
      { public_id: orphan, created_at: minutesFromNow(-72 * 60) },
    ];
    for (const url of ambiguousForms(newUploadId())) {
      const assetId = await insertAsset(sql, id, { ...receipt(), url });
      await assertRejects(
        () => unreferenced(sql, listed),
        Error,
        "ambiguous_image_reference",
      );
      assertEquals(
        (await promote(sql, id)).outcome,
        "asset_not_sanitized",
        url,
      );
      await sql`delete from public.submissions_assets where id = ${assetId}`;
      assertEquals(await unreferenced(sql, listed), [orphan]);
    }
    // An unrelated image that only mentions the word stops nothing.
    const unrelated = await insertAsset(sql, id, {
      ...receipt(),
      url: `https://example.test/cloudinary-backup/${newUploadId()}.jpg`,
    });
    assertEquals(await unreferenced(sql, listed), [orphan]);
    await sql`delete from public.submissions_assets where id = ${unrelated}`;
    // Soft-deleted media count too.
    const [url] = ambiguousForms(newUploadId());
    await sql`
      with place as (
        insert into public.places (name, latitude, longitude, city_id)
        select 'Image hygiene', 41, 14, id from public.cities where name = ${city}
        returning id
      )
      insert into public.media (url, width, height, place_id, deleted_at)
      select ${url}, 1, 1, id, now() from place
    `;
    await assertRejects(
      () => unreferenced(sql, listed),
      Error,
      "ambiguous_image_reference",
    );
    await sql`delete from public.media where url = ${url}`;
    assertEquals(await unreferenced(sql, listed), [orphan]);
  });
});

Deno.test("a copy is accepted only within its one-hour window", async () => {
  await withSubmission(async (sql, { id, userId }) => {
    for (
      const createdAt of [
        null,
        minutesFromNow(-61),
        minutesFromNow(-24 * 60),
        minutesFromNow(6),
        "infinity",
        "-infinity",
      ]
    ) {
      await assertRejects(
        () => addAssets(sql, id, [copy(), copy({ createdAt })]),
        Error,
        "asset_copy_outside_window",
      );
      await assertRejects(
        () => associate(sql, id, copy({ createdAt, sourceReceipt: receipt() })),
        Error,
        "asset_copy_outside_window",
      );
      const key = crypto.randomUUID();
      await assertRejects(
        () => submit(sql, userId, key, [copy({ createdAt })]),
        Error,
        "asset_copy_outside_window",
      );
      assertEquals(await lookup(sql, userId, key), []);
    }
    assertEquals(await assetCount(sql, id), 0);
    assertEquals(
      (await sql`select 1 from public.submission_rate_limits where user_id = ${userId}`)
        .length,
      0,
    );

    for (const minutes of [-59, 0, 4]) {
      const [row] = await addAssets(sql, id, [
        copy({ createdAt: minutesFromNow(minutes) }),
      ]);
      assertEquals(row.outcome, "created");
    }
    assertEquals(await assetCount(sql, id), 3);
  });
});

Deno.test("a new row never references an upload, whatever its URL form", async () => {
  await withSubmission(async (sql, { id, userId }) => {
    const upload = receipt();
    const imported = {
      ...receipt(),
      url: "https://res.cloudinary.com/test/image/upload/v1/random.webp",
    };
    for (
      const url of [
        upload.url,
        upload.url.replace("/test/", "/other/"),
        upload.url.replace("/v1/", "/w_400/"),
        upload.url.replace(".com/", ".com:443/"),
        ...ambiguousForms(newUploadId()),
      ]
    ) {
      const asset = { ...copy(), url };
      const key = crypto.randomUUID();
      for (
        const write of [
          () => addAssets(sql, id, [copy(), asset]),
          () => associate(sql, id, { ...asset, source_receipt: upload }),
          () => associate(sql, id, asset),
          () => submit(sql, userId, key, [asset]),
        ]
      ) await assertRejects(write, Error, "asset_upload_not_copied");
      assertEquals(await lookup(sql, userId, key), []);
    }
    assertEquals(await assetCount(sql, id), 0);
    const [row] = await addAssets(sql, id, [imported]);
    assertEquals([row.outcome, row.url], ["created", imported.url]);
  });
});

Deno.test("the window is checked after waiting for the parent lock", async () => {
  await withSubmission(async (sql, { id }) => {
    const holder = databaseClient();
    const waiter = databaseClient();
    let pending: Promise<unknown> | undefined;
    try {
      await waiter`select set_config('application_name', ${`image-window-${id}`}, false)`;
      await holder.begin(async (tx) => {
        await tx`select id from public.content_submissions where id = ${id} for update`;
        // Valid when the request starts, expired when it gets the lock.
        pending = addAssets(waiter, id, [
          copy({
            createdAt: new Date(Date.now() - 3_600_000 + 1_500).toISOString(),
          }),
        ]).then(() => "inserted", (error) => error.message);
        await waitForLock(sql, `image-window-${id}`);
        await new Promise((resolve) => setTimeout(resolve, 1_800));
      });
      assertEquals(await pending, "asset_copy_outside_window");
      assertEquals(await assetCount(sql, id), 0);
    } finally {
      await pending;
      await Promise.all([holder.end(), waiter.end()]);
    }
  });
});

Deno.test("Admin replay is keyed by the upload and returns its copy", async () => {
  await withSubmission(async (sql, { id }) => {
    const uploadId = newUploadId();
    const first = await associate(
      sql,
      id,
      copy({ sourceReceipt: receipt(uploadId, 1) }),
    );
    assertEquals(first.outcome, "created");
    const [stored] = await sql`
      select source_receipt, width, mime_type from public.submissions_assets
      where id = ${first.id}
    `;
    assertEquals(stored.source_receipt, receipt(uploadId, 1));
    assertEquals([stored.width, stored.mime_type], [90, "image/webp"]);

    // Same upload, sent again after a re-upload: another version, another copy.
    const again = { ...receipt(uploadId, 2) };
    again.url = again.url.replace(".jpg", ".webp");
    assertEquals(await associate(sql, id, copy({ sourceReceipt: again })), {
      ...first,
      outcome: "replayed",
    });
    // The replay is resolved before the window, the pending check and capacity.
    await sql`update public.content_submissions set status = 'rejected' where id = ${id}`;
    assertEquals(
      await associate(
        sql,
        id,
        copy({ createdAt: minutesFromNow(-120), sourceReceipt: again }),
      ),
      { ...first, outcome: "replayed" },
    );
    const find = async (value: unknown) => [
      ...await sql<AssetOutcome[]>`
      select * from public.find_admin_submission_asset(${id}, ${
        sql.json(value as never)
      })
    `,
    ];
    assertEquals(await find(again), [{ ...first, outcome: "replayed" }]);
    const conflict = {
      outcome: "metadata_conflict",
      id: null,
      url: null,
      width: null,
      height: null,
    };
    for (
      const other of [
        { width: 101 },
        { height: 81 },
        { mime_type: "image/webp" },
        { mime_type: null },
        { duration_seconds: 1 },
      ]
    ) {
      assertEquals(await find({ ...again, ...other }), [conflict]);
      assertEquals(
        await associate(
          sql,
          id,
          copy({ sourceReceipt: { ...again, ...other } }),
        ),
        conflict,
      );
    }
    assertEquals(await find(receipt()), []);
    assertEquals(await assetCount(sql, id), 1);
  });
});

Deno.test("Admin replay matches a row from before copies by its URL, lowest ID first", async () => {
  await withSubmission(async (sql, { id }) => {
    const uploadId = newUploadId();
    const legacy = await insertAsset(sql, id, receipt(uploadId, 3));
    await insertAsset(sql, id, receipt(uploadId, 3));
    for (const version of [3, 4]) {
      const row = await associate(
        sql,
        id,
        copy({ sourceReceipt: receipt(uploadId, version) }),
      );
      assertEquals([row.outcome, row.id], ["replayed", legacy]);
      assertEquals(row.url, receipt(uploadId, 3).url);
    }
    assertEquals(await assetCount(sql, id), 2);
  });
});

Deno.test("an association names an upload as its receipt", async () => {
  await withSubmission(async (sql, { id }) => {
    for (
      const url of [
        copy().url,
        "https://res.cloudinary.com/test/image/upload/v1/random.jpg",
      ]
    ) {
      await assertRejects(
        () =>
          associate(sql, id, copy({ sourceReceipt: { ...receipt(), url } })),
        Error,
        "Invalid Admin asset receipt",
      );
    }
    assertEquals(await assetCount(sql, id), 0);
  });
});

Deno.test("concurrent requests for the same upload at capacity create one row", async () => {
  await withSubmission(async (sql, { id }) => {
    const first = databaseClient();
    const second = databaseClient();
    let pending: Promise<AssetOutcome> | undefined;
    try {
      await addAssets(sql, id, [copy(), copy(), copy(), copy()]);
      const source = receipt();
      await second`select set_config('application_name', ${`image-capacity-${id}`}, false)`;
      const winner = await first.begin(async (tx) => {
        const row = await associate(tx, id, copy({ sourceReceipt: source }));
        pending = associate(second, id, copy({ sourceReceipt: source }));
        await waitForLock(sql, `image-capacity-${id}`);
        return row;
      });
      assertEquals(winner.outcome, "created");
      assertEquals(await pending, { ...winner, outcome: "replayed" });
      assertEquals(await assetCount(sql, id), 5);
      assertEquals(
        (await associate(sql, id, copy({ sourceReceipt: receipt() }))).outcome,
        "limit_reached",
      );
    } finally {
      await pending?.catch(() => {});
      await Promise.all([first.end(), second.end()]);
    }
  });
});

Deno.test("the Public lookup reports replay first, then an exhausted quota, and writes nothing", async () => {
  await withSubmission(async (sql, { userId }) => {
    const key = crypto.randomUUID();
    const other = crypto.randomUUID();
    assertEquals(await lookup(sql, userId, key), []);
    const committed = await submit(sql, userId, key, [copy()]);
    assertEquals(committed.outcome, "created");
    assertEquals(await lookup(sql, userId, key), [
      { outcome: "replayed", submission_id: committed.submission_id },
    ]);
    assertEquals(await lookup(sql, crypto.randomUUID(), key), []);
    assertEquals(await lookup(sql, userId, other), []);

    await sql`update public.submission_rate_limits set submission_count = 5 where user_id = ${userId}`;
    const state = () =>
      sql`select submission_count, window_started_at::text from public.submission_rate_limits where user_id = ${userId}`;
    const [before] = await state();
    assertEquals(await lookup(sql, userId, other), [
      { outcome: "rate_limited", submission_id: null },
    ]);
    assertEquals(await lookup(sql, userId, key), [
      { outcome: "replayed", submission_id: committed.submission_id },
    ]);
    assertEquals((await state())[0], before);

    // Same rule as submit_content: an expired window no longer limits.
    await sql`update public.submission_rate_limits set window_started_at = now() - interval '24 hours' where user_id = ${userId}`;
    assertEquals(await lookup(sql, userId, other), []);
    assertEquals(
      (await submit(sql, userId, other, [copy()])).outcome,
      "created",
    );
  });
});

Deno.test("cleanup candidates are past their grace period and referenced by no row", async () => {
  await withSubmission(async (sql, { id }) => {
    const old = minutesFromNow(-72 * 60);
    const orphanUpload = newUploadId();
    const orphanCopy = `submissions/${crypto.randomUUID()}`;
    const images = (createdAt: string | null, ...ids: string[]) =>
      ids.map((public_id) => ({ public_id, created_at: createdAt }));

    assertEquals(
      await unreferenced(sql, images(old, orphanUpload, orphanCopy)),
      [orphanUpload, orphanCopy],
    );
    // 48 hours for uploads, 24 for copies.
    assertEquals(
      await unreferenced(
        sql,
        images(minutesFromNow(-25 * 60), orphanUpload, orphanCopy),
      ),
      [orphanCopy],
    );
    assertEquals(
      await unreferenced(
        sql,
        images(minutesFromNow(-47 * 60), orphanUpload),
      ),
      [],
    );
    assertEquals(
      await unreferenced(sql, images(minutesFromNow(-23 * 60), orphanCopy)),
      [],
    );
    // Unknown age or a name outside the two namespaces is never a candidate.
    assertEquals(
      await unreferenced(sql, images(null, orphanUpload, orphanCopy)),
      [],
    );
    assertEquals(
      await unreferenced(
        sql,
        images(old, "random", "submissions/x", `folder/${orphanUpload}`),
      ),
      [],
    );
    assertEquals(await unreferenced(sql, []), []);

    // A rejected submission keeps its images, historical uploads included.
    const upload = newUploadId();
    const legacy = receipt(upload);
    legacy.url =
      `https://res.cloudinary.com/other/image/upload/w_400/${upload}`;
    await insertAsset(sql, id, legacy);
    const [copied] = await addAssets(sql, id, [copy()]);
    await sql`update public.content_submissions set status = 'rejected' where id = ${id}`;
    const copyId = publicIdOf(copied.url!);
    assertEquals(await unreferenced(sql, images(old, upload, copyId)), []);

    // So does a soft-deleted media row on its own.
    const [{ id: placeId }] = await sql`
      insert into public.places (name, latitude, longitude, city_id)
      select 'Image hygiene', 41, 14, id from public.cities
      where name = (select city from public.content_submissions where id = ${id})
      returning id
    `;
    await sql`
      insert into public.media (url, width, height, place_id, deleted_at)
      select url, width, height, ${placeId}, now() from public.submissions_assets
      where content_submission_id = ${id}
    `;
    await sql`delete from public.submissions_assets where content_submission_id = ${id}`;
    assertEquals(await unreferenced(sql, images(old, upload, copyId)), []);
    await sql`delete from public.media where place_id = ${placeId}`;
    assertEquals(
      await unreferenced(sql, images(old, upload, copyId)),
      [upload, copyId],
    );
  });
});

Deno.test("a cleanup run through PostgREST keeps every referenced image and records its counts", async () => {
  await withSubmission(async (sql, { id }) => {
    const upload = newUploadId();
    const legacy = newUploadId();
    await insertAsset(sql, id, receipt(legacy));
    const stored = await associate(
      sql,
      id,
      copy({ sourceReceipt: receipt(upload) }),
    );
    const orphan = `submissions/${crypto.randomUUID()}`;
    const createdAt = minutesFromNow(-72 * 60);
    const listed = [
      [upload, legacy],
      [publicIdOf(stored.url!), orphan],
    ].map((ids) => ids.map((publicId) => ({ publicId, createdAt })));
    const destroyed: string[] = [];
    const handler = createHandler({
      secret: "secret",
      createStore: () =>
        createCleanupStore(createClient<Database>(
          Deno.env.get("API_URL")!,
          Deno.env.get("SERVICE_ROLE_KEY")!,
          { auth: { persistSession: false, autoRefreshToken: false } },
        )),
      listImages: ({ prefix }) =>
        Promise.resolve({
          images: listed[prefix === "submissions/" ? 1 : 0],
          pages: 1,
          complete: true,
        }),
      destroyImage: (publicId) => {
        destroyed.push(publicId);
        return Promise.resolve("ok");
      },
      now: () => performance.now(),
      random: Math.random,
      logSummary: () => {},
      logFailure: () => {},
    });
    const response = await handler(
      new Request("https://example.test/", {
        method: "POST",
        headers: { "x-cleanup-secret": "secret" },
        body: JSON.stringify({ dry_run: false }),
      }),
    );
    const body = await response.json();
    assertEquals(response.status, 200);
    try {
      assertEquals(destroyed.sort(), [orphan, upload].sort());
      const [run] = await sql`
        select complete, dry_run, ended_at >= started_at as ended,
          array[uploads_listed, uploads_kept, uploads_destroyed, uploads_undestroyed,
            copies_listed, copies_kept, copies_destroyed, copies_undestroyed] as counts
        from public.submission_image_cleanup_runs where id = ${body.run_id}
      `;
      assertEquals({ ...run }, {
        complete: true,
        dry_run: false,
        ended: true,
        counts: [2, 1, 1, 0, 2, 1, 1, 0],
      });
    } finally {
      await sql`delete from public.submission_image_cleanup_runs where id = ${body.run_id}`;
    }
  });
});

Deno.test("a receipt alone does not protect an upload", async () => {
  await withSubmission(async (sql, { id }) => {
    const upload = newUploadId();
    await associate(sql, id, copy({ sourceReceipt: receipt(upload) }));
    assertEquals(
      await unreferenced(sql, [
        { public_id: upload, created_at: minutesFromNow(-49 * 60) },
      ]),
      [upload],
    );
  });
});

Deno.test("promotion refuses upload names and publishes copies and imports", async () => {
  await withSubmission(async (sql, { id, city }) => {
    const imported = {
      ...receipt(),
      url: "https://res.cloudinary.com/test/image/upload/v1/random.webp",
    };
    await addAssets(sql, id, [copy(), imported]);
    const legacy = await insertAsset(sql, id, receipt());
    const snapshot = () =>
      sql`select status::text, handled_by, modified_at::text from public.content_submissions where id = ${id}`;
    const [before] = await snapshot();
    assertEquals(await promote(sql, id), {
      outcome: "asset_not_sanitized",
      entity_id: null,
    });
    assertEquals((await snapshot())[0], before);
    assertEquals(
      (await sql`select 1 from public.places p join public.cities c on c.id = p.city_id where c.name = ${city}`)
        .length,
      0,
    );

    await sql`select public.delete_submission_asset(${id}, ${legacy})`;
    const promoted = await promote(sql, id);
    assertEquals(promoted.outcome, "created");
    assertEquals(
      (await sql`select url from public.media where place_id = ${promoted.entity_id}`)
        .length,
      2,
    );
    assertEquals(
      (await promote(sql, id)).outcome,
      "already_promoted",
    );
  });
});

/** The statement of the operator runbook that holds this text. */
async function runbookSql(text: string): Promise<string> {
  const runbook = await Deno.readTextFile(
    new URL("../tools/submission_image_hygiene_runbook.md", import.meta.url),
  );
  const found = [...runbook.matchAll(/```sql\n([\s\S]*?)```/g)]
    .map((match) => match[1]).filter((sql) => sql.includes(text));
  assertEquals(found.length, 1, text);
  return found[0];
}

Deno.test("the runbook exports and counts every pending image, whatever its URL form", async () => {
  await withSubmission(async (sql, { id, userId }) => {
    const count = await runbookSql("-- audit population");
    const list = await runbookSql("-- audit export");
    const read = async () => {
      const [{ expected }] = await sql.unsafe(count);
      const urls = (await sql.unsafe(list)).map((row) => row.url as string);
      return { expected: Number(expected), urls };
    };
    const before = await read();
    assertEquals(before.expected, before.urls.length);

    const shared = receipt();
    const withPort = receipt();
    withPort.url = withPort.url.replace(".com/", ".com:443/");
    const [first] = await sql`
      insert into public.content_submissions (user_id, city, name)
      values (${userId}, 'x', 'Other') returning id
    `;
    await insertAsset(sql, first.id, shared);
    const added = [
      shared.url,
      withPort.url,
      "HTTPS://res.cloudinary.com/test/image/upload/v1/random.webp",
      `https://res.cloudinary.com/demo/iu/v1/${newUploadId()}.jpg`,
      "https://example.test/not-cloudinary.jpg",
    ];
    for (const url of added) await insertAsset(sql, id, { ...shared, url });
    const after = await read();
    assertEquals(after.expected, before.expected + added.length);
    assertEquals(
      after.urls.filter((url) => !before.urls.includes(url)).sort(),
      [...added].sort(),
    );
    // The tool counts each of them in one status, so a short export is noticed
    // and only the image of another site is left out of the audit.
    const csv = ["url", ...after.urls].join("\n");
    const entries = await auditUrls(
      parseUrlList(csv),
      (() => Promise.resolve(new Response("x"))) as unknown as typeof fetch,
      () => Promise.resolve({ "File:MIMEType": "image/webp" }),
    );
    assertEquals(summarize(entries).total, after.expected);
    assertEquals(
      added.map((url) => entries.find((entry) => entry.url === url)?.status),
      ["clean", "clean", "clean", "unverified", "out_of_scope"],
    );

    await sql`update public.content_submissions set status = 'rejected' where user_id = ${userId}`;
    assertEquals(await read(), before);
  });
});

/** The rows of a submission, in the order of the app. */
async function photosOf(sql: Sql, id: DbBigint) {
  return [
    ...await sql<{ id: number; url: string }[]>`
      select id::integer, url from public.submissions_assets
      where content_submission_id = ${id} order by id
    `,
  ];
}

/** The export of the runbook, only for the submissions of this test. */
async function associationExport(sql: Sql, userId: string): Promise<string> {
  const query = await runbookSql("-- association export");
  const all = await sql.unsafe(query);
  assert(all.every((row) => Number(row.associations) === all.length));
  const mine = await sql<{ id: DbBigint }[]>`
    select id from public.content_submissions where user_id = ${userId}
  `;
  const rows = all.filter((row) =>
    mine.some(({ id }) => id === row.submission_id)
  );
  const header = Object.keys(all[0] ?? {});
  return [
    header.join(","),
    ...rows.map((row) =>
      header.map((name) =>
        name === "url"
          ? `"${row.url}"`
          : name === "associations"
          ? rows.length
          : row[name]
      ).join(",")
    ),
  ].join("\n");
}

Deno.test("the repair batch replaces photos under the real rules of the database", async () => {
  await withSubmission(async (sql, { id, userId }) => {
    const [full, own, rejected] = (await sql<{ id: DbBigint }[]>`
      insert into public.content_submissions (user_id, city, name)
      select ${userId}, 'x', 'Other' from generate_series(1, 3) returning id
    `).map((row) => row.id);
    const services = new Services(createAdminSubmissionStore(
      createClient<Database>(
        Deno.env.get("API_URL")!,
        Deno.env.get("SERVICE_ROLE_KEY")!,
        { auth: { persistSession: false, autoRefreshToken: false } },
      ),
    ));
    const insert = (submission: DbBigint, url: string) =>
      insertAsset(sql, submission, {
        ...receipt(),
        url,
        width: 640,
        height: 480,
      });
    const image = (label: string): FakeImage => ({ label, tags: lateText });
    const shared = services.addImage(image("shared"));
    await insert(id, shared);
    const kept = services.addImage({ label: "kept" });
    for (const url of [shared, kept, kept, kept, kept]) await insert(full, url);
    // An upload under the name of the same bytes would replay this row.
    const upload = image("own");
    await insert(
      own,
      services.addImage(upload, await services.uploadName(upload)),
    );
    await insert(rejected, shared);
    await sql`update public.content_submissions set status = 'rejected' where id = ${rejected}`;

    const workspace = await Deno.makeTempDir();
    try {
      const { dependencies } = services;
      const exportFile = `${workspace}/export.csv`;
      const text = await associationExport(sql, userId);
      assertEquals(parseExport(text, Date.now() / 1000).length, 7);
      await Deno.writeTextFile(exportFile, text);
      const planned = await plan(dependencies, workspace, {
        project,
        cloud,
        exportFile,
      });
      assertEquals(planned.to_repair, {
        associations: 3,
        urls: 2,
        submissions: 3,
        submissions_at_limit: 1,
        submissions_with_new_order: 1,
      });

      const state = async () =>
        await Promise.all(
          [id, full, own, rejected].map((submission) =>
            photosOf(sql, submission)
          ),
        );
      const before = await state();
      const options = { project, limit: 10 };
      assertEquals(
        (await dryRun(dependencies, workspace, options)).actions,
        { add_then_delete: 2, delete_then_add: 1 },
      );
      assertEquals(await state(), before);

      // As announced, only the photo at the limit goes before its copy.
      services.before = async () => {
        assert((await photosOf(sql, id)).length >= 1);
        assert((await photosOf(sql, own)).length >= 1);
      };
      // Every change loses its answer once: the batch must find it again.
      const lost = new Set<string>();
      let runs = 0;
      services.fault = ({ name }) => {
        const key = `${name} ${runs}`;
        if (
          runs > 5 || lost.has(key) ||
          !/associate|delete|upload/.test(name)
        ) return undefined;
        lost.add(key);
        return "lost_response";
      };
      let result;
      do {
        result = await execute(dependencies, workspace, options);
        runs++;
      } while (result.unresolved > 0 && runs < 20);
      assertEquals([result.stopped, result.by_state], [null, { done: 3 }]);
      assert(lost.size > 3);

      const after = await state();
      assertEquals(after.map((rows) => rows.length), [1, 5, 1, 1]);
      assertEquals(after[3], before[3]);
      assertEquals(after[1].slice(0, 4), before[1].slice(1));
      const copies = [after[0][0], after[1][4], after[2][0]];
      assertEquals(new Set(copies.map(({ url }) => url)).size, 3);
      for (const [index, { url }] of copies.entries()) {
        assert(url.includes("/submissions/"));
        assertEquals(services.imageAt(url), {
          label: index === 2 ? "own" : "shared",
          mime: "image/webp",
        });
      }
      assertEquals(
        (await loadManifest(workspace)).entries.map((entry) =>
          entry.replacement?.id
        ).sort(),
        copies.map((copy) => copy.id).sort(),
      );
      await accept(workspace, { project, count: 3 });
      assertEquals(
        (await check(dependencies, workspace, { project })).accepted,
        true,
      );
      // What gets published is the copy.
      assertEquals((await promote(sql, id)).outcome, "created");
    } finally {
      await Deno.remove(workspace, { recursive: true });
    }
  });
});

Deno.test("the runbook preflight lists every ambiguous reference and changes nothing", async () => {
  await withSubmission(async (sql, { id }) => {
    const preflight = await runbookSql("-- reference preflight");
    assertEquals([...await sql.unsafe(preflight)], []);
    await insertAsset(sql, id, receipt());
    await addAssets(sql, id, [copy()]);
    assertEquals([...await sql.unsafe(preflight)], []);
    const [url] = ambiguousForms(newUploadId());
    const assetId = await insertAsset(sql, id, { ...receipt(), url });
    await sql.begin("read only", async (tx) => {
      assertEquals([...await tx.unsafe(preflight)], [
        { source: "submissions_assets", id: assetId },
      ]);
    });
  });
});

Deno.test("the runbook finds a transaction that started before the second migration", async () => {
  const sql = databaseClient();
  const old = databaseClient();
  try {
    const query = await runbookSql("-- old transactions");
    const check = async (time: string) => {
      const [row] = await sql.unsafe(
        query.replace("<time after the migration>", time),
      );
      return row;
    };
    await old.begin(async (tx) => {
      await tx`select 1`;
      const [{ time }] = await sql`select clock_timestamp()::text as time`;
      const during = await check(time);
      assertEquals([during.sees_every_session, Number(during.prepared)], [
        true,
        0,
      ]);
      assert(Number(during.still_running) >= 1);
      assertEquals(
        Number((await check("2000-01-01 00:00:00+00")).still_running),
        0,
      );
    });
  } finally {
    await Promise.all([sql.end(), old.end()]);
  }
});

Deno.test("the runbook tells a complete scan from a destruction", async () => {
  const sql = databaseClient();
  try {
    const query = await runbookSql("-- run result");
    await sql.begin(async (tx) => {
      const run = async (values: Record<string, unknown>) => {
        await tx`insert into public.submission_image_cleanup_runs ${
          tx({
            dry_run: false,
            complete: true,
            ended_at: new Date(),
            listing_capacity: 1,
            uploads_kept: 9,
            ...values,
          })
        }`;
        return (await tx.unsafe(query))[0].result;
      };
      for (
        const [values, result] of [
          [{ ended_at: null, complete: false }, "incomplete scan"],
          [{ complete: false, uploads_destroyed: 1 }, "incomplete scan"],
          [{}, "complete scan, no eligible image"],
          [{ dry_run: true }, "complete scan, no eligible image"],
          [
            { dry_run: true, uploads_undestroyed: 1 },
            "complete scan, eligible images found",
          ],
          [
            { uploads_destroyed: 1, copies_undestroyed: 1 },
            "complete scan, images left undestroyed",
          ],
          [
            { uploads_destroyed: 1 },
            "complete scan, no eligible image left: confirm the sample",
          ],
        ] as const
      ) assertEquals(await run(values), result);
      throw new Error("rollback");
    }).catch((error) => assertEquals(error.message, "rollback"));
  } finally {
    await sql.end();
  }
});

Deno.test("the runbook schedules one executable daily destructive request", async () => {
  const sql = databaseClient();
  try {
    const schedule = await runbookSql("select cron.schedule(");
    const dryRun = await runbookSql("-- dry run");
    // Rolled back: no job is left and pg_net never sends the requests.
    await sql.begin(async (tx) => {
      await tx`select vault.create_secret('http://127.0.0.1:9/cleanup', 'cleanup_submission_images_function_url')`;
      await tx`select vault.create_secret('test-secret', 'cleanup_submission_images_cron_secret')`;
      await tx.unsafe(schedule);
      await tx.unsafe(schedule);
      const jobs = await tx`
        select schedule, active, command from cron.job
        where jobname = 'cleanup-submission-images'
      `;
      assertEquals(jobs.length, 1);
      assertEquals([jobs[0].schedule, jobs[0].active], ["20 3 * * *", true]);
      assert(!jobs[0].command.includes("test-secret"));
      for (
        const [command, expected] of [
          [jobs[0].command, false],
          [dryRun, true],
        ] as const
      ) {
        const [{ request_id }] = await tx.unsafe(command);
        const [request] = await tx`
          select method::text, url, headers, timeout_milliseconds,
            convert_from(body, 'UTF8')::jsonb as body
          from net.http_request_queue where id = ${request_id}
        `;
        assertEquals({ ...request }, {
          method: "POST",
          url: "http://127.0.0.1:9/cleanup",
          headers: {
            "Content-Type": "application/json",
            "x-cleanup-secret": "test-secret",
          },
          timeout_milliseconds: 150000,
          body: { dry_run: expected },
        });
      }
      throw new Error("rollback");
    }).catch((error) => assertEquals(error.message, "rollback"));
  } finally {
    await sql.end();
  }
});

Deno.test("the privileged image contracts are service_role only", async () => {
  const sql = databaseClient();
  try {
    for (
      const signature of [
        "public.managed_image_public_id(text)",
        "public.is_ambiguous_managed_image_url(text)",
        "public.find_admin_submission_asset(bigint,jsonb)",
        "public.find_content_submission_replay(uuid,uuid)",
        "public.unreferenced_submission_images(jsonb)",
        "public.add_submission_assets(bigint,jsonb)",
        "public.add_admin_submission_asset_once(bigint,jsonb)",
        "public.promote_content_submission(bigint,text,uuid,boolean,text)",
      ]
    ) {
      const [row] = await sql`
        select has_function_privilege('service_role', ${signature}, 'execute') as service,
          has_function_privilege('anon', ${signature}, 'execute') as anon,
          has_function_privilege('authenticated', ${signature}, 'execute') as authenticated
      `;
      assertEquals(
        { ...row },
        { service: true, anon: false, authenticated: false },
        signature,
      );
    }
    const [table] = await sql`
      select relrowsecurity as rls,
        has_table_privilege('service_role', oid, 'insert') as service,
        has_table_privilege('anon', oid, 'select, insert, update, delete') as anon,
        has_table_privilege('authenticated', oid, 'select, insert, update, delete') as authenticated
      from pg_class where oid = 'public.submission_image_cleanup_runs'::regclass
    `;
    assertEquals(
      { ...table },
      { rls: true, service: true, anon: false, authenticated: false },
    );
  } finally {
    await sql.end();
  }
});

Deno.test("service_role writes through the indexed tables and anon still reads media", async () => {
  await withSubmission(async (sql, { id }) => {
    await sql.begin(async (tx) => {
      await tx`set local role service_role`;
      const [row] = await addAssets(tx, id, [copy()]);
      assertEquals(row.outcome, "created");
      await associate(tx, id, copy({ sourceReceipt: receipt() }));
      await tx`select * from public.unreferenced_submission_images('[]')`;
      const [run] = await tx`
        insert into public.submission_image_cleanup_runs (dry_run, listing_capacity)
        values (true, 1) returning id, ended_at, complete
      `;
      assertEquals([run.ended_at, run.complete], [null, false]);
      await tx`update public.submission_image_cleanup_runs set ended_at = now() where id = ${run.id}`;
      await tx`set local role postgres`;
      await tx`delete from public.submission_image_cleanup_runs where id = ${run.id}`;
    });
    await sql.begin(async (tx) => {
      await tx`set local role anon`;
      assert(Array.isArray(await tx`select url from public.media limit 1`));
    });
  });
});
