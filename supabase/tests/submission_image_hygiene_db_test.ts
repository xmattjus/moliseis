import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { createClient } from "npm:@supabase/supabase-js@2.112.3";
import type { Sql } from "npm:postgres@3.4.5";

import type { Database } from "../functions/_shared/database.types.ts";
import { createAdminSubmissionStore } from "../functions/admin-content-submissions/admin_submission_store.ts";
import {
  createCleanupStore,
  createHandler,
} from "../functions/cleanup-submission-images/index.ts";
import { createSubmissionStore } from "../functions/submit-content/submission_store.ts";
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
  openEntries,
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
        body: JSON.stringify({ dry_run: false, mode: "scheduled" }),
      }),
    );
    const body = await response.json();
    assertEquals(response.status, 200);
    try {
      assertEquals(destroyed.sort(), [orphan, upload].sort());
      const [run] = await sql`
        select complete, dry_run, mode, ended_at >= started_at as ended,
          array[uploads_listed, uploads_kept, uploads_destroyed, uploads_undestroyed,
            copies_listed, copies_kept, copies_destroyed, copies_undestroyed] as counts
        from public.submission_image_cleanup_runs where id = ${body.run_id}
      `;
      assertEquals({ ...run }, {
        complete: true,
        dry_run: false,
        mode: "scheduled",
        ended: true,
        counts: [2, 1, 1, 0, 2, 1, 1, 0],
      });
      // The runbook recognizes the real answer of the function as this run.
      const query = await runbookSql("-- run of a request");
      await rolledBack(async (tx) => {
        await tx`insert into net._http_response ${
          tx({
            id: 900_000_000,
            status_code: 200,
            timed_out: false,
            content: JSON.stringify(body),
          })
        }`;
        const [row] = await tx.unsafe(
          query.replace("<request_id>", "900000000"),
        );
        assertEquals(
          [Number(row.id), row.result],
          [
            body.run_id,
            "complete scan, no eligible image left: confirm the sample",
          ],
        );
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
      const compared = `${workspace}/open-entries.tsv`;
      await Deno.writeTextFile(
        compared,
        openEntries((await loadManifest(workspace)).entries),
      );
      await accept(workspace, { project, count: 3, compared });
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

/** Runs `test` in a transaction that is always rolled back. */
async function rolledBack(test: (tx: Sql) => Promise<void>): Promise<void> {
  const sql = databaseClient();
  try {
    await sql.begin(async (tx) => {
      await test(tx as unknown as Sql);
      throw new Error("rollback");
    }).catch((error) => {
      if (error.message !== "rollback") throw error;
    });
  } finally {
    await sql.end();
  }
}

const runCounts = {
  uploads_listed: 0,
  uploads_kept: 0,
  uploads_destroyed: 0,
  uploads_undestroyed: 0,
  copies_listed: 0,
  copies_kept: 0,
  copies_destroyed: 0,
  copies_undestroyed: 0,
};

/** A recorded run, and the answer that the function gave for it. */
async function recordRun(tx: Sql, values: Record<string, unknown> = {}) {
  const [row] = await tx`
    insert into public.submission_image_cleanup_runs ${
    tx({
      dry_run: false,
      mode: "manual",
      complete: true,
      started_at: new Date(),
      ended_at: new Date(),
      listing_capacity: 25_000,
      ...runCounts,
      ...values,
    })
  } returning *`;
  const counts = Object.fromEntries(
    Object.keys(runCounts).map((key) => [key, row[key]]),
  );
  return {
    id: row.id,
    body: {
      run_id: Number(row.id),
      dry_run: row.dry_run,
      mode: row.mode,
      complete: row.complete,
      blocked: row.blocked,
      start_ms: 100,
      uploads_pages: 1,
      uploads_ms: 500,
      copies_pages: 1,
      copies_ms: 500,
      duration_ms: 1_200,
      ...counts,
    } as Record<string, unknown>,
  };
}

Deno.test("the runbook reads only the run of its own request", async () => {
  const query = await runbookSql("-- run of a request");
  await rolledBack(async (tx) => {
    let request = 900_000_000;
    const read = async (response: Record<string, unknown> | null) => {
      request++;
      if (response) {
        await tx`insert into net._http_response ${
          tx({ id: request, status_code: 200, timed_out: false, ...response })
        }`;
      }
      const rows = await tx.unsafe(
        query.replace("<request_id>", String(request)),
      );
      assertEquals(rows.length, 1);
      return rows[0];
    };
    const answer = async (
      values: Record<string, unknown>,
      body: Record<string, unknown> = {},
    ) => {
      const run = await recordRun(tx, values);
      const row = await read({
        content: JSON.stringify({ ...run.body, ...body }),
      });
      if (row.result.startsWith("not verified")) return row;
      assertEquals(row.id, run.id);
      return row;
    };

    for (
      const [values, result] of [
        [{ complete: false }, "incomplete scan"],
        [{ complete: false, uploads_destroyed: 1 }, "incomplete scan"],
        [{ uploads_kept: 9 }, "complete scan, no eligible image"],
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
    ) assertEquals((await answer(values)).result, result);
    assertEquals(
      (await answer({ uploads_destroyed: 1 }, { sample: "candidate" })).sample,
      "candidate",
    );
    // A blocked run says so, whether its scan was complete or not.
    for (
      const [complete, sample, reason] of [
        [true, "not_listed", "the sample is not_listed"],
        [true, "not_candidate", "the sample is not_candidate"],
        [false, "candidate", "incomplete scan"],
      ] as const
    ) {
      const row = await answer(
        { complete, blocked: true, uploads_undestroyed: 3 },
        { sample },
      );
      assertEquals(
        [row.result, row.complete, row.blocked],
        [`blocked, nothing destroyed: ${reason}`, complete, true],
      );
    }

    // From here the latest row is a success, of another request.
    const success = await recordRun(tx, { uploads_destroyed: 1 });
    for (
      const [response, result] of [
        [null, "not verified: no answer yet, or expired"],
        [
          { status_code: null, timed_out: true, error_msg: "Timeout" },
          "not verified: timeout",
        ],
        [
          { status_code: null, error_msg: "Couldn't connect" },
          "not verified: HTTP error",
        ],
        // A wrong secret.
        [
          { status_code: 401, content: '{"code":"UNAUTHORIZED"}' },
          "not verified: HTTP 401",
        ],
        [
          { status_code: 500, content: '{"code":"INTERNAL_ERROR"}' },
          "not verified: HTTP 500",
        ],
        // Another function, or a page, behind the URL.
        [{ content: "<html>" }, "not verified: no run for this answer"],
        [{ content: '{"inserted":1}' }, "not verified: no run for this answer"],
        [
          { content: JSON.stringify({ ...success.body, run_id: 1e9 }) },
          "not verified: no run for this answer",
        ],
      ] as const
    ) {
      const row = await read(response);
      assertEquals([row.result, row.id], [result, null]);
    }

    const differs = "not verified: the run differs from its answer";
    for (
      const [values, body] of [
        [{}, { uploads_destroyed: 1 }],
        [{ dry_run: true }, { dry_run: false }],
        [{}, { mode: "scheduled" }],
        [{ complete: false }, { complete: true }],
        [{ blocked: true }, { blocked: false }],
        // An earlier version of the function, which would not have blocked.
        [{}, { blocked: undefined }],
        [{ ended_at: null }, {}],
        [{ started_at: new Date(Date.now() - 3_600_000) }, {}],
      ] as const
    ) assertEquals((await answer(values, body)).result, differs);

    // Two overlapping runs, each with its own answer.
    const first = await recordRun(tx, { uploads_undestroyed: 2 });
    const second = await recordRun(tx);
    assertEquals(
      [
        (await read({ content: JSON.stringify(second.body) })).id,
        (await read({ content: JSON.stringify(first.body) })).id,
      ],
      [second.id, first.id],
    );
  });
});

Deno.test("the runbook allows destruction only with room for twice the images", async () => {
  const query = await runbookSql("-- run of a request");
  await rolledBack(async (tx) => {
    let request = 900_000_000;
    const read = async (
      [uploads, uploadPages, uploadMs]: readonly number[],
      [copies, copyPages, copyMs]: readonly number[],
      startMs = 0,
      values: Record<string, unknown> = {},
      body: Record<string, unknown> = {},
    ) => {
      const run = await recordRun(tx, {
        dry_run: true,
        uploads_listed: uploads,
        copies_listed: copies,
        ...values,
      });
      await tx`insert into net._http_response ${
        tx({
          id: ++request,
          status_code: 200,
          timed_out: false,
          content: JSON.stringify({
            ...run.body,
            start_ms: startMs,
            uploads_pages: uploadPages,
            uploads_ms: uploadMs,
            copies_pages: copyPages,
            copies_ms: copyMs,
            duration_ms: startMs + uploadMs + copyMs,
            ...body,
          }),
        })
      }`;
      const [row] = await tx.unsafe(
        query.replace("<request_id>", String(request)),
      );
      return [row.uploads_per_run, row.copies_per_run, row.room_to_double];
    };
    const small = [100, 1, 100] as const;

    // The average page takes 5.5 seconds, but the fourth page of the uploads
    // would start at 30 seconds, when the worker starts none.
    assertEquals(
      await read([1_000, 2, 20_000], [1_000, 2, 2_000]),
      [1_500, 10_000, false],
    );
    // A page starts just before 30 seconds, not at 30 seconds.
    assertEquals((await read([1_000, 2, 19_998], small))[2], true);
    assertEquals((await read([1_000, 2, 20_000], small))[2], false);
    // The start of the run takes time from both.
    assertEquals((await read([1_000, 2, 16_000], small, 5_999))[2], true);
    assertEquals((await read([1_000, 2, 16_000], small, 6_000))[2], false);
    assertEquals((await read([1_000, 2, 100], small, 30_000))[2], false);
    // The copies start after twice the uploads: 28 seconds, then 4 pages of 10.
    assertEquals(
      await read([1_000, 2, 14_000], [1_000, 2, 20_000]),
      [2_500, 2_000, true],
    );
    assertEquals(
      await read([1_000, 2, 14_000], [1_000, 2, 20_000], 2_000),
      [2_000, 1_500, false],
    );
    // An empty prefix costs its page, however slow.
    assertEquals(
      await read([0, 1, 29_000], [1_000, 2, 14_000]),
      [1_000, 2_500, true],
    );
    assertEquals(
      await read([0, 1, 29_000], [1_000, 2, 22_000]),
      [1_000, 1_500, false],
    );
    // 50 whole pages are the limit of each prefix, however fast.
    assertEquals(
      await read([12_500, 25, 2_500], [12_500, 25, 2_500]),
      [25_000, 25_000, true],
    );
    for (const [listed, pages] of [[12_501, 26], [12_500, 26]]) {
      assertEquals((await read([listed, pages, 2_600], small))[2], false);
      assertEquals((await read(small, [listed, pages, 2_600]))[2], false);
    }

    // Without credible times there is no estimate, and never a true.
    for (
      const [values, body] of [
        [{ complete: false }, {}],
        [{}, { start_ms: undefined }],
        [{}, { uploads_pages: undefined, listing_pages: 2, listing_ms: 200 }],
        [{}, { copies_ms: null }],
        [{}, { uploads_ms: 0 }],
        [{}, { copies_pages: 0 }],
        [{}, { copies_pages: 51 }],
        [{}, { start_ms: -1 }],
        [{}, { duration_ms: 199 }],
        [{ uploads_listed: 501 }, {}],
        // The times of an answer that is not of this run.
        [{ mode: "scheduled" }, { mode: "manual" }],
      ] as const
    ) {
      assertEquals(
        await read(small, small, 0, values, body),
        [null, null, null],
      );
    }
  });
});

Deno.test("the runbook proves a run of the cron itself, after its activation", async () => {
  const query = await runbookSql("-- scheduled run");
  const schedule = await runbookSql("select cron.schedule(");
  await rolledBack(async (tx) => {
    const activate = (run: { id: unknown }) =>
      tx.unsafe(schedule.replace("<id of the run>", String(run.id)));
    const activation = new Date(Date.now() - 24 * 3_600_000);
    const read = async () => {
      const rows = await tx.unsafe(
        query.replace("<time of the activation>", activation.toISOString()),
      );
      assertEquals(rows.length, 1);
      return rows[0].result;
    };
    const minutes = (value: number) =>
      new Date(activation.getTime() + value * 60_000);
    let runid = 900_000_000;
    const start = (at: Date, status = "succeeded") =>
      tx`insert into cron.job_run_details (runid, jobid, username, status, start_time)
        select ${++runid}::bigint, jobid, current_user, ${status}, ${at}::timestamptz from cron.job
        where jobname = 'cleanup-submission-images'`;
    // Only a run that destroyed something, and everything, can be the reason.
    const proof = { uploads_destroyed: 1 };
    for (
      const values of [
        { blocked: true, uploads_undestroyed: 1 },
        { ...proof, blocked: true },
        { ...proof, dry_run: true },
        { ...proof, complete: false },
        { ...proof, ended_at: null },
        { ...proof, copies_undestroyed: 1 },
        {},
      ]
    ) assertEquals((await activate(await recordRun(tx, values))).length, 0);
    assertEquals(await read(), "not verified: no job");
    assertEquals((await activate(await recordRun(tx, proof))).length, 1);

    // The cron never starts, whatever ran by hand or before the activation.
    await recordRun(tx, { started_at: minutes(60) });
    await start(minutes(-60));
    await recordRun(tx, { mode: "scheduled", started_at: minutes(-60) });
    const notStarted = "not verified: the cron has not started since then";
    assertEquals(await read(), notStarted);
    await tx`select cron.alter_job(jobid, active := false) from cron.job
      where jobname = 'cleanup-submission-images'`;
    assertEquals(await read(), "not verified: the job is not active");
    await tx`select cron.alter_job(jobid, active := true) from cron.job
      where jobname = 'cleanup-submission-images'`;

    await start(minutes(100), "failed");
    assertEquals(await read(), "not verified: the cron statement failed");

    // It starts, but the function refuses it: a run by hand does not count.
    await start(minutes(200));
    await recordRun(tx, { started_at: minutes(201) });
    const noRun = "not verified: no run recorded for that start";
    assertEquals(await read(), noRun);
    await recordRun(tx, {
      mode: "scheduled",
      dry_run: true,
      started_at: minutes(201),
    });
    assertEquals(await read(), noRun);

    for (
      const [at, values, result] of [
        [300, { ended_at: null, complete: false }, "incomplete scan"],
        [
          400,
          { copies_undestroyed: 1 },
          "scheduled run verified, images left undestroyed",
        ],
        [500, {}, "scheduled run verified"],
      ] as const
    ) {
      await start(minutes(at));
      await recordRun(tx, {
        mode: "scheduled",
        started_at: minutes(at + 0.1),
        ...values,
      });
      assertEquals(await read(), result);
    }
  });
});

Deno.test("the status check is not satisfied by runs sent by hand", async () => {
  const query = await runbookSql("-- status check");
  await rolledBack(async (tx) => {
    await tx`delete from public.submission_image_cleanup_runs`;
    const read = async () => Object.values((await tx.unsafe(query))[0]);
    assertEquals(await read(), [true, false, false]);
    await recordRun(tx);
    await recordRun(tx, { mode: "scheduled", dry_run: true });
    assertEquals(await read(), [true, false, false]);
    await recordRun(tx, { mode: "scheduled", copies_undestroyed: 1 });
    assertEquals(await read(), [false, false, false]);
    // A blocked run was not going to destroy them.
    await recordRun(tx, { blocked: true, uploads_undestroyed: 1 });
    assertEquals(await read(), [false, false, false]);
    // Each prefix has its own limit.
    await recordRun(tx, {
      uploads_undestroyed: 1,
      uploads_listed: 12_000,
      copies_listed: 12_000,
    });
    assertEquals(await read(), [false, true, false]);
    await recordRun(tx, { copies_listed: 12_501 });
    assertEquals(await read(), [false, false, true]);
  });
});

Deno.test("the runbook checks the sample as Cloudinary describes it now", async () => {
  await withSubmission(async (sql, { id }) => {
    const query = await runbookSql("-- sample eligibility");
    const name = newUploadId();
    const eligible = async (hours: number) =>
      (await sql.unsafe(query.replace(
        "<output of sample_images>",
        JSON.stringify([{
          public_id: name,
          created_at: minutesFromNow(-hours * 60),
        }]),
      ))).map((row) => row.public_id);
    assertEquals(await eligible(49), [name]);
    assertEquals(await eligible(47), []);
    await insertAsset(sql, id, receipt(name));
    assertEquals(await eligible(49), []);
  });
});

Deno.test("the runbook lists the import images that nobody uses or that stay open", async () => {
  const unrecorded = await runbookSql("-- imports without a reference");
  await withSubmission(async (sql, { id }) => {
    const names = {
      used: `Import${crypto.randomUUID().slice(0, 8)}`,
      unused: `import${crypto.randomUUID().slice(0, 8)}`,
      refused: crypto.randomUUID(),
      recent: crypto.randomUUID(),
      lost: crypto.randomUUID(),
    };
    await sql`insert into public.submissions_assets (content_submission_id, url, width, height)
      values (${id}, ${`https://res.cloudinary.com/c/image/upload/v1/${names.used}.webp`}, 1, 1)`;
    await sql`insert into public.external_event_image_uploads (public_id, state, claimed_at)
      values (${names.refused}, 'refused', now()), (${names.recent}, 'started', now()),
        (${names.lost}, 'started', now() - interval '25 hours')`;
    try {
      assertEquals(
        (await sql.unsafe(unrecorded.replace(
          "<output of root_names>",
          JSON.stringify(Object.values(names)),
        ))).map((row) => row.name),
        [names.unused],
      );
    } finally {
      await sql`delete from public.external_event_image_uploads
        where public_id in ${sql([names.refused, names.recent, names.lost])}`;
    }
  });
});

const importerJob = "import-external-events-eventimolise-provenance";
const validCounts = {
  images_destroyed_in_batch: 1,
  images_failed_in_batch: 0,
  images_unrecorded_in_batch: 0,
};

/**
 * One night of the importer, read with the query of the runbook at `at`. Times
 * are seconds from the last midnight in Rome.
 */
async function importerNight(
  test: (night: {
    tx: Sql;
    at: Date;
    read: () => Promise<unknown[][]>;
    clear: () => Promise<void>;
    start: (
      seconds?: number,
      values?: Record<string, unknown>,
    ) => Promise<unknown>;
    respond: (
      body: unknown,
      seconds?: number,
      values?: Record<string, unknown>,
    ) => Promise<unknown>;
    report: (
      counts?: Record<string, unknown>,
      seconds?: number,
      values?: Record<string, unknown>,
    ) => Promise<unknown>;
  }) => Promise<void>,
  { at, resumed = -3_600 }: { at?: Date; resumed?: number } = {},
) {
  const query = await runbookSql("-- open import images");
  await rolledBack(async (tx) => {
    const instant = at ?? new Date();
    const [{ midnight }] = await tx`
      select date_trunc('day', ${instant}::timestamptz at time zone 'Europe/Rome')
        at time zone 'Europe/Rome' as midnight`;
    const time = (seconds: number) =>
      new Date(midnight.getTime() + seconds * 1_000);
    // Never by chance while the run of this midnight could be going.
    const now = at ??
      new Date(Math.max(instant.getTime(), time(300).getTime()));
    const [{ jobid }] = await tx`
      select cron.schedule(${importerJob}, '0 22,23 * * *', 'select 1') as jobid`;
    let next = 900_000_000;
    const respond = (
      body: unknown,
      seconds = 1,
      values: Record<string, unknown> = {},
    ) =>
      tx`insert into net._http_response ${
        tx({
          id: ++next,
          status_code: 200,
          timed_out: false,
          created: time(seconds),
          content: typeof body === "string" ? body : JSON.stringify(body),
          ...values,
        })
      }`;
    const clear = async () => {
      await tx`delete from net._http_response`;
      await tx`delete from cron.job_run_details`;
      await tx`delete from public.external_event_image_uploads`;
    };
    await clear();
    await test({
      tx,
      at: now,
      clear,
      respond,
      read: async () =>
        (await tx.unsafe(
          query.replace("<time of the resume>", time(resumed).toISOString())
            .replaceAll("now()", `'${now.toISOString()}'::timestamptz`),
        )).map((row) => [row.result, row.situation]),
      start: (seconds = 0, values = {}) =>
        tx`insert into cron.job_run_details ${
          tx({
            runid: ++next,
            jobid,
            username: "postgres",
            command: "select 1",
            status: "succeeded",
            return_message: "1 row",
            start_time: time(seconds),
            ...values,
          })
        }`,
      report: (counts = validCounts, seconds = 1, values = {}) =>
        respond(
          {
            source: "eventimolise",
            dry_run: false,
            mode: "scheduled",
            observations_processed: 3,
            errors: [],
            ...counts,
          },
          seconds,
          values,
        ),
    });
  });
}

const verified = [["recovery verified", null]];

Deno.test("only the run of the cron at this midnight verifies the importer", async () => {
  await importerNight(async ({ tx, read, clear, start, respond, report }) => {
    const manual = (seconds = 3_600) =>
      report({ ...validCounts, mode: "manual" }, seconds);
    const notStarted = [[
      "not verified: the cron has not started at this midnight, after the resume",
      null,
    ]];
    const noReport = [[
      "not verified: no report of the run, or it expired",
      null,
    ]];
    const failed = [["not verified: a request of that time failed", null]];
    const ambiguous = [[
      "not verified: more than one answer can be of that run",
      null,
    ]];

    // The cron never starts, whatever answers.
    await manual();
    await report();
    assertEquals(await read(), notStarted);
    // The other window of the day, in summer before or in winter after midnight.
    await start(-3_600 + 1);
    await start(3_600);
    await respond({ source: "eventimolise", skipped: true }, 3_601);
    await report(validCounts, 3_602);
    assertEquals(await read(), notStarted);
    // The run of the day before, also if its answer has not expired.
    await clear();
    await start(-86_400);
    await report(validCounts, -86_399);
    assertEquals(await read(), notStarted);

    // The statement fails, and a request by hand succeeds.
    await clear();
    await start(0, { status: "failed", return_message: "ERROR" });
    await manual();
    await report();
    assertEquals(await read(), [[
      "not verified: the cron statement failed",
      null,
    ]]);

    // It queues a request that times out, fails, is skipped or cannot be read.
    for (
      const [body, values] of [
        ["", { status_code: null, timed_out: true, content: null }],
        ["", { status_code: null, error_msg: "refused", content: null }],
        [{ code: "SOURCE_DISCOVERY_FAILED" }, { status_code: 502 }],
        [{ source: "eventimolise", skipped: true }, {}],
        ["<html>", {}],
        ["[1]", {}],
        ['{"observations_processed":1,"mode":"sched', {}],
        // Correct JSON that jsonb refuses.
        ['{"mode":"scheduled","errors":["\\u0000"]}', {}],
        ['{"mode":"scheduled","images_failed_in_batch":1e999999}', {}],
      ] as const
    ) {
      await clear();
      await start();
      await respond(body, 1, values);
      await manual();
      assertEquals(await read(), failed);
      // Neither does a report of that time, that nobody can tell apart.
      await report(validCounts, 60);
      assertEquals(await read(), ambiguous);
    }

    // Its answer is missing, or expired, or is of an earlier version.
    await clear();
    await start();
    await manual(1);
    assertEquals(await read(), noReport);
    await report({ ...validCounts, mode: undefined });
    await report({ ...validCounts, dry_run: true });
    await respond({ mode: "scheduled", run_id: 1 });
    await report(validCounts, -1);
    await report(validCounts, 161);
    assertEquals(await read(), noReport);

    // Requests by hand, in the same minute or later, change nothing.
    await report();
    assertEquals(await read(), verified);
    await report({ ...validCounts, images_failed_in_batch: 5, mode: "manual" });
    await respond("", 3_600, { status_code: 500 });
    await start(3_600);
    await respond({ source: "eventimolise", skipped: true }, 3_601);
    assertEquals(await read(), verified);
    await report();
    assertEquals(await read(), ambiguous);

    // A later start of the same midnight that failed is not hidden by this one.
    await clear();
    await start();
    await report();
    await start(600, { status: "failed" });
    assertEquals(await read(), [[
      "not verified: the cron statement failed",
      null,
    ]]);

    // The report could be the one of another job.
    await clear();
    await start();
    await report();
    await start(0, {
      jobid: 1,
      command: "select 'import_external_events_function_url'",
    });
    assertEquals(await read(), [[
      "not verified: another job called the importer",
      null,
    ]]);
    await tx`update cron.job_run_details set command = 'select 2' where jobid = 1`;
    assertEquals(await read(), verified);

    await tx`select cron.alter_job(jobid, active := false) from cron.job where jobname = ${importerJob}`;
    assertEquals(await read(), [["not verified: the job is not active", null]]);
    await tx`select cron.unschedule(${importerJob})`;
    assertEquals(await read(), [[
      "not verified: not exactly one importer job",
      null,
    ]]);
  });

  // The importer was resumed after the start of this midnight.
  await importerNight(async ({ read, start, report }) => {
    await start();
    await report();
    assertEquals(await read(), [[
      "not verified: the cron has not started at this midnight, after the resume",
      null,
    ]]);
  }, { resumed: 1 });
});

Deno.test("midnight in Rome is found in winter, in summer and when the clocks change", async () => {
  for (
    const [at, utc] of [
      ["2027-01-15T04:00:00Z", "2027-01-14T23:00:00Z"],
      ["2027-07-15T04:00:00Z", "2027-07-14T22:00:00Z"],
      ["2027-03-28T04:00:00Z", "2027-03-27T23:00:00Z"],
      ["2027-03-29T04:00:00Z", "2027-03-28T22:00:00Z"],
      ["2027-10-31T04:00:00Z", "2027-10-30T22:00:00Z"],
      ["2027-11-01T04:00:00Z", "2027-10-31T23:00:00Z"],
    ]
  ) {
    await importerNight(async ({ read, start, respond, report }) => {
      // Both starts of the cron, of which the importer skips one.
      for (const hour of [22, 23]) {
        const time = new Date(utc);
        time.setUTCHours(hour);
        const answered = { created: new Date(time.getTime() + 1_000) };
        await start(0, { start_time: time });
        if (time.getTime() === new Date(utc).getTime()) {
          await report(validCounts, 0, answered);
        } else await respond({ skipped: true }, 0, answered);
      }
      assertEquals(await read(), verified, at);
    }, { at: new Date(at), resumed: -7_200 });
  }
  // The request of the cron can still be answered, or time out.
  await importerNight(async ({ read, start, report }) => {
    await start();
    await report();
    assertEquals(await read(), [[
      "not verified: the run may still be going",
      null,
    ]]);
  }, { at: new Date("2027-01-14T23:02:00Z") });
});

Deno.test("only a report with three valid counts verifies the recovery", async () => {
  await importerNight(async ({ read, clear, start, report }) => {
    const names = Object.keys(validCounts);
    const invalid: Record<string, unknown>[] = [
      { images_failed_in_batch: 0 },
      {},
      ...names.flatMap((name) =>
        [undefined, null, 0.5, -1, "0", "none", "", true, [0], {}, 11, 1e300]
          .map((value) => ({ ...validCounts, [name]: value }))
      ),
      // Whole numbers that do not agree.
      { ...validCounts, images_unrecorded_in_batch: 2 },
      {
        ...validCounts,
        images_destroyed_in_batch: 6,
        images_failed_in_batch: 5,
      },
    ];
    for (const counts of invalid) {
      await clear();
      await start();
      await report(counts);
      assertEquals(
        await read(),
        [["not verified: the counts of the report are not valid", null]],
        JSON.stringify(counts),
      );
    }
    for (const destroyed of [0, 1, 10]) {
      await clear();
      await start();
      await report({ ...validCounts, images_destroyed_in_batch: destroyed });
      assertEquals(await read(), verified);
    }
  });
});

Deno.test("the recovery of imports is verified only with no open image in the database", async () => {
  await withSubmission(async (fixture, { id }) => {
    const used = crypto.randomUUID();
    await fixture`insert into public.submissions_assets (content_submission_id, url, width, height)
      values (${id}, ${`https://res.cloudinary.com/c/image/upload/v1/${used.toUpperCase()}.webp`}, 1, 1)`;
    await importerNight(async ({ tx, at, read, start, report }) => {
      const record = async (
        state: string,
        hours = 0,
        name: string = crypto.randomUUID(),
      ) => {
        await tx`insert into public.external_event_image_uploads (public_id, state, claimed_at)
          values (${name}, ${state}, ${at}::timestamptz - make_interval(hours => ${hours}))`;
        return name;
      };
      const settle = (name: string) =>
        tx`update public.external_event_image_uploads set state = 'destroyed' where public_id = ${name}`;
      const batch = async (destroyed: number, failed = 0, unrecorded = 0) => {
        await tx`delete from net._http_response`;
        await report({
          images_destroyed_in_batch: destroyed,
          images_failed_in_batch: failed,
          images_unrecorded_in_batch: unrecorded,
        });
      };
      await start();

      // Eleven images could be recovered, and the batch destroyed ten.
      const eleventh = await record("refused");
      assertEquals(await read(), [
        ["not verified: no report of the run, or it expired", "refused"],
      ]);
      await batch(10);
      assertEquals(await read(), [["open", "refused"]]);
      await settle(eleventh);
      assertEquals(await read(), verified);

      // Confirmed by Cloudinary and not recorded, or not confirmed.
      for (const [failed, unrecorded] of [[0, 1], [1, 0]]) {
        await batch(1, failed, unrecorded);
        assertEquals(await read(), [["open: the batch was partial", null]]);
      }
      await batch(1);

      // An image that a row uses is safe, and is no work left.
      await record("started", 30, used);
      await record("associated", 30);
      assertEquals(await read(), verified);
      const names = [
        await record("started", 25),
        await record("started", 23),
        await record("refused", 1),
      ];
      assertEquals(await read(), [
        ["open", "uncertain, due"],
        ["open", "uncertain, within 24 hours"],
        ["open", "refused"],
      ]);
      // It agrees with the function that chooses what to destroy.
      const recoverable =
        await tx`select public_id from public.recoverable_external_event_images(100)`;
      assertEquals(
        recoverable.map((row) => row.public_id).sort(),
        [names[0], names[2]].sort(),
      );
      for (const name of names) await settle(name);
      await tx`update public.external_event_image_uploads set state = 'refused' where public_id = ${used}`;
      assertEquals(await read(), [["open", "refused, but a row uses it"]]);
    });
  });
});

Deno.test("failed copies are limited for a user and for everybody, also when concurrent", async () => {
  const sql = databaseClient();
  const users = [crypto.randomUUID(), crypto.randomUUID()];
  const client = createClient<Database>(
    Deno.env.get("API_URL")!,
    Deno.env.get("SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false, autoRefreshToken: false } },
  );
  const store = createSubmissionStore(client);
  try {
    for (const userId of users) {
      await sql`insert into auth.users (id, aud, role, email)
        values (${userId}, 'authenticated', 'authenticated', ${`copies-${userId}@example.test`})`;
    }
    const [userId, other] = users;
    const reserve = (user = userId, images = 5) =>
      store.reserveCopies({ userId: user, images });
    const outcomes = await Promise.all(
      Array.from({ length: 12 }, () => reserve()),
    );
    const reserved = outcomes.flatMap((result) =>
      result.outcome === "reserved" ? [result.reservationId] : []
    );
    assertEquals([reserved.length, new Set(reserved).size], [5, 5]);
    assertEquals(
      outcomes.filter(({ outcome }) => outcome === "user_limit").length,
      7,
    );
    // A created submission gives back its own place, and only that one.
    await store.releaseCopies(reserved[0]);
    assertEquals((await reserve()).outcome, "reserved");
    assertEquals((await reserve(userId, 1)).outcome, "user_limit");

    // Many users together: 25 of these 150 images are of this user.
    const [{ held }] = await sql`
      select coalesce(sum(images), 0)::integer as held
      from public.submission_copy_reservations
    `;
    await sql`insert into public.submission_copy_reservations (images)
      values (${150 - held - 5})`;
    const last = await Promise.all([reserve(other), reserve(other)]);
    assertEquals(last.map(({ outcome }) => outcome).sort(), [
      "global_limit",
      "reserved",
    ]);

    // An hour later there is room again, and nothing accumulates.
    await sql`update public.submission_copy_reservations
      set reserved_at = clock_timestamp() - interval '1 hour'`;
    assertEquals((await reserve()).outcome, "reserved");
    const [{ count }] = await sql`
      select count(*)::integer as count from public.submission_copy_reservations
    `;
    assertEquals(count, 1);
    // Six accounts, each with five failed submissions of five photos, use up
    // the hour of everybody. A refused attempt does not make it longer.
    await sql`delete from public.submission_copy_reservations`;
    for (let account = 0; account < 6; account++) {
      const guest = crypto.randomUUID();
      users.push(guest);
      await sql`insert into auth.users (id, aud, role, is_anonymous)
        values (${guest}, 'authenticated', 'authenticated', true)`;
      for (let attempt = 0; attempt < 5; attempt++) {
        assertEquals((await reserve(guest)).outcome, "reserved");
      }
    }
    const latest = () =>
      sql`select count(*)::integer as count, max(reserved_at)::text as at
        from public.submission_copy_reservations`;
    const [before] = await latest();
    assertEquals((await reserve(userId, 1)).outcome, "global_limit");
    assertEquals((await latest())[0], before);
    await sql`delete from public.submission_copy_reservations`;
    assertEquals((await reserve()).outcome, "reserved");

    // Deleting an account does not give its failed work back.
    await sql`delete from auth.users where id = ${userId}`;
    assertEquals(
      [
        ...await sql`select user_id, images from public.submission_copy_reservations`,
      ].map((row) => ({ ...row })),
      [{ user_id: null, images: 5 }],
    );
  } finally {
    // The local database has no other reservation.
    await sql`delete from public.submission_copy_reservations`;
    await sql`delete from auth.users where id = any(${users}::uuid[])`;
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
      const { id } = await recordRun(tx as unknown as Sql, {
        uploads_destroyed: 1,
      });
      for (let time = 0; time < 2; time++) {
        await tx.unsafe(schedule.replace("<id of the run>", String(id)));
      }
      const jobs = await tx`
        select schedule, active, command from cron.job
        where jobname = 'cleanup-submission-images'
      `;
      assertEquals(jobs.length, 1);
      assertEquals([jobs[0].schedule, jobs[0].active], ["20 3 * * *", true]);
      assert(!jobs[0].command.includes("test-secret"));
      for (
        const [command, expected] of [
          [jobs[0].command, { dry_run: false, mode: "scheduled" }],
          [dryRun, { dry_run: true }],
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
          body: expected,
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
        "public.claim_external_event_source_asset(bigint)",
        "public.recoverable_external_event_images(integer)",
        "public.reserve_submission_copies(uuid,integer)",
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
    for (
      const name of [
        "submission_image_cleanup_runs",
        "external_event_image_uploads",
        "submission_copy_reservations",
      ]
    ) {
      const [table] = await sql`
        select relrowsecurity as rls,
          has_table_privilege('service_role', oid, 'insert') as service,
          has_table_privilege('anon', oid, 'select, insert, update, delete') as anon,
          has_table_privilege('authenticated', oid, 'select, insert, update, delete') as authenticated
        from pg_class where oid = ${`public.${name}`}::regclass
      `;
      assertEquals(
        { ...table },
        { rls: true, service: true, anon: false, authenticated: false },
        name,
      );
    }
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
