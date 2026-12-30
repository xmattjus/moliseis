// The transaction of replace_historical_images.ts and the recovery of its
// runbook, on a local database with the deployed functions. Cloudinary is
// simulated: nothing here reaches a real service.
import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import type { Sql } from "npm:postgres@3.4.5";

import {
  copyCloudinaryUpload,
  listAllCloudinaryImages,
  parseCloudinaryUploadSource,
} from "../functions/_shared/cloudinary.ts";
import { assetCopyFailure } from "../functions/_shared/submission_asset_copy.ts";
import { createHandler } from "../functions/cleanup-submission-images/index.ts";
import {
  CLEANUP_WINDOW_SQL,
  createStore,
  type Replacement,
  type Store,
} from "../tools/replace_historical_images.ts";
import {
  cloud,
  config,
  type FakeImage,
  gps,
  withWorld,
  type World,
} from "../tools/replace_historical_images_fixtures.ts";
import {
  addAssets,
  associate,
  copy,
  databaseClient,
  type DbBigint,
  insertAsset,
  minutesFromNow,
  newUploadId,
  promote,
  type Receipt,
  type Submission,
  withSubmission,
} from "./submission_image_fixtures.ts";

const photo = (label: string, tags: FakeImage["tags"] = gps): FakeImage => ({
  label,
  tags,
});
const window = { open: true, reason: "open", next_start: null };

type Session = {
  sql: Sql;
  submission: Submission;
  world: World;
  /** The real transaction, with a window that does not depend on the hour. */
  store: Store;
  /** A photo on Cloudinary, and what the app reported for it. */
  upload: (name: string, label: string) => Receipt;
  /** Another submission of the same person. */
  another: (status?: string) => Promise<DbBigint>;
  place: () => Promise<DbBigint>;
  media: (
    place: DbBigint,
    url: string,
    deleted?: string | null,
  ) => Promise<DbBigint>;
  /** What every row shows now, by its table and ID. */
  shown: () => Promise<Record<string, string>>;
};

async function withSession(
  test: (session: Session) => Promise<void>,
): Promise<void> {
  await withSubmission(async (sql, submission) => {
    // The tool reads the whole database, and the recovery repairs all of it.
    const [{ others }] = await sql`
      select (select count(*)::int from public.media)
        + (select count(*)::int from public.submissions_assets) as others
    `;
    assertEquals(others, 0, "This suite needs a database without images");
    await withWorld(async (world) => {
      const { cloudinary } = world;
      const store = {
        ...createStore(sql),
        cleanupWindow: () => Promise.resolve(window),
      };
      world.time = Date.now();
      world.overrides = { store };
      await test({
        sql,
        submission,
        world,
        store,
        upload: (name, label) => {
          cloudinary.add(name, photo(label));
          return {
            url: cloudinary.url(name, "jpg"),
            width: 640,
            height: 480,
            mime_type: "image/jpeg",
            duration_seconds: null,
          };
        },
        another: async (status = "pending") => {
          const [{ id }] = await sql`
            insert into public.content_submissions
              (user_id, city, name, category, latitude, longitude, status)
            values (${submission.userId}, ${submission.city}, 'Another',
              'nature', 41.5, 14.5, ${status}::public.submission_status)
            returning id
          `;
          return id;
        },
        place: async () => {
          const [{ id }] = await sql`
            insert into public.places (name, latitude, longitude, city_id)
            select 'Catalogue', 41.5, 14.5, id from public.cities
            where name = ${submission.city} returning id
          `;
          return id;
        },
        media: async (place, url, deleted = null) => {
          const [{ id }] = await sql`
            insert into public.media (place_id, url, width, height, description,
              author, license, license_url, deleted_at, modified_at)
            values (${place}, ${url}, 640, 480, 'Description', 'Author',
              'License', 'https://example.test/license', ${deleted},
              '2025-01-01T00:00:00Z')
            returning id
          `;
          return id;
        },
        shown: async () => {
          const { rows } = await store.snapshot();
          return Object.fromEntries(rows.map((row) => {
            const name = row.managed ??
              /\/v\d+\/([\w-]+)\.\w+$/.exec(row.url)?.[1] ?? row.url;
            const image = cloudinary.images.get(name);
            return [
              `${row.table} ${row.id}`,
              image
                ? `${/^submissions\//.test(name) ? "copy of " : ""}${
                  JSON.parse(new TextDecoder().decode(image.bytes)).label
                }`
                : `missing ${name}`,
            ];
          }));
        },
      });
    });
  });
}

/** Two more connections, for a test where the order of the locks matters. */
async function withConnections(
  test: (first: Sql, second: Sql) => Promise<void>,
): Promise<void> {
  const [first, second] = [databaseClient(), databaseClient()];
  try {
    await first`select set_config('application_name', 'historical-first', false)`;
    await second`select set_config('application_name', 'historical-second', false)`;
    await test(first, second);
  } finally {
    await Promise.all([first.end(), second.end()]);
  }
}

async function waitForLock(sql: Sql, name: string): Promise<void> {
  for (let attempt = 0; attempt < 200; attempt++) {
    const [{ waiting }] = await sql`
      select exists (
        select 1 from pg_stat_activity
        where application_name = ${name} and wait_event_type = 'Lock'
      ) as waiting
    `;
    if (waiting) return;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`${name} does not wait for a lock`);
}

const row = async (sql: Sql, table: string, id: DbBigint) =>
  (await sql`
    select *, to_jsonb(value) as json from ${sql(`public.${table}`)} as value
    where id = ${id}
  `)[0];

// The transaction ------------------------------------------------------------

Deno.test("only the image of a row changes, whatever the state of its parent", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, upload, another, place, media } = session;
    // Published, with its media; the root name passes the promotion.
    const accepted = await insertAsset(
      sql,
      submission.id,
      upload("root-accepted", "accepted"),
    );
    const { entity_id } = await promote(sql, submission.id);
    const [{ id: published }] = await sql`
      select id from public.media where place_id = ${entity_id}
    `;
    const pendingId = await another();
    const pending = await insertAsset(
      sql,
      pendingId,
      upload(newUploadId(), "pending"),
    );
    const rejectedId = await another("rejected");
    const rejected = await insertAsset(
      sql,
      rejectedId,
      upload(newUploadId(), "rejected"),
    );
    // Hidden, and shown again only later; the other one is not touched.
    const deletedAt = "2025-02-03T04:05:06.789Z";
    const parent = await place();
    const hidden = await media(
      parent,
      upload("root-hidden", "hidden").url,
      deletedAt,
    );
    const hotlink = await media(parent, "https://example.test/photo.jpg");

    const rows: [string, DbBigint][] = [
      ["submissions_assets", accepted],
      ["submissions_assets", pending],
      ["submissions_assets", rejected],
      ["media", published],
      ["media", hidden],
      ["media", hotlink],
      ["content_submissions", submission.id],
      ["content_submissions", pendingId],
      ["content_submissions", rejectedId],
      ["places", entity_id!],
      ["places", parent],
    ];
    const read = () =>
      Promise.all(
        rows.map(async ([table, id]) =>
          (await row(sql, table, id)).json as Record<string, unknown>
        ),
      );
    const before = await read();
    const planned = await world.run("plan");
    assertEquals([planned.originals, planned.rows], [4, {
      media: 2,
      submissions_assets: 3,
    }]);
    const { outcomes } = await world.run("replace", "--execute");
    assertEquals(outcomes, { replaced: 4 });
    const after = await read();
    for (const [index, [table]] of rows.entries()) {
      const [old, now] = [before[index], after[index]];
      const changed = Object.keys(old).filter((name) =>
        JSON.stringify(old[name]) !== JSON.stringify(now[name])
      ).sort();
      // The copy has the same size here, so only its other values differ.
      const expected: Record<number, string[]> = {
        0: ["mime_type", "url"],
        1: ["mime_type", "source_receipt", "url"],
        2: ["mime_type", "source_receipt", "url"],
        3: ["modified_at", "url"],
        4: ["modified_at", "url"],
      };
      assertEquals(changed, expected[index] ?? [], `${table} ${index}`);
      if (table === "media" && expected[index]) {
        assert(String(now.modified_at) > String(old.modified_at));
      }
    }
    assertEquals(
      new Date(String(after[4].deleted_at)).toISOString(),
      deletedAt,
    );
    assertEquals(after[0].url, after[3].url);

    // Restored: the copy comes back, never the retired URL.
    await sql`update public.media set deleted_at = null where id = ${hidden}`;
    assertEquals((await session.shown())[`media ${hidden}`], "copy of hidden");
  });
});

Deno.test("a copy with another size changes the size of every row", async () => {
  await withSession(async ({ sql, submission, world, upload }) => {
    const name = "root-turned";
    const receipt = upload(name, "turned");
    // Stored on its side: the copy has its orientation applied.
    world.cloudinary.images.get(name)!.bytes = new TextEncoder().encode(
      JSON.stringify(photo("turned", { ...gps, "IFD0:Orientation": 6 })),
    );
    const asset = await insertAsset(sql, submission.id, receipt);
    const { entity_id } = await promote(sql, submission.id);
    await world.run("plan");
    await world.run("replace", "--execute");
    const [published] = await sql`
      select width, height from public.media where place_id = ${entity_id}
    `;
    const { width, height, mime_type } = await row(
      sql,
      "submissions_assets",
      asset,
    );
    assertEquals([width, height, mime_type], [480, 640, "image/webp"]);
    assertEquals([published.width, published.height], [480, 640]);
  });
});

Deno.test("an old Admin receipt still replays after the replacement", async () => {
  await withSession(async ({ sql, submission, world, upload }) => {
    const { id } = submission;
    const withoutReceipt = upload(newUploadId(), "without");
    const withReceipt = upload(newUploadId(), "with");
    const asset = await insertAsset(sql, id, withoutReceipt);
    const second = await insertAsset(sql, id, withReceipt);
    // A receipt that differs from the row in what the app reported.
    const reported = { ...withReceipt, width: 639, duration_seconds: 1 };
    await sql`
      update public.submissions_assets set source_receipt = ${
      sql.json(reported)
    } where id = ${second}
    `;
    const replay = async () => [
      await associate(sql, id, withoutReceipt),
      await associate(sql, id, reported),
    ];
    const before = await replay();
    assertEquals(before.map(({ outcome, id }) => [outcome, id]), [
      ["replayed", asset],
      ["replayed", second],
    ]);
    await world.run("plan");
    await world.run("replace", "--execute");
    const after = await replay();
    assertEquals(after.map(({ outcome, id }) => [outcome, id]), [
      ["replayed", asset],
      ["replayed", second],
    ]);
    assert(after.every(({ url }) => /\/submissions\//.test(url!)));
    assertEquals(
      (await row(sql, "submissions_assets", asset)).source_receipt,
      withoutReceipt,
    );
    assertEquals(
      (await row(sql, "submissions_assets", second)).source_receipt,
      reported,
    );
    // The same file, uploaded again through the preset that stores WebP.
    const again = {
      ...withoutReceipt,
      url: withoutReceipt.url.replace(/\/v\d+\//, "/v2/").replace(
        ".jpg",
        ".webp",
      ),
      mime_type: "image/webp",
    };
    const [conflict] = [await associate(sql, id, again)];
    assert(!["created", "replayed"].includes(conflict.outcome));
    assertEquals(
      (await sql`select 1 from public.submissions_assets`).length,
      2,
    );
  });
});

Deno.test("promotion passes only once no photo has an upload name", async () => {
  await withSession(async ({ sql, submission, world, upload, shown }) => {
    const { id } = submission;
    await insertAsset(sql, id, upload(newUploadId(), "first"));
    await insertAsset(sql, id, upload(newUploadId(), "second"));
    await world.run("plan");
    assertEquals((await promote(sql, id)).outcome, "asset_not_sanitized");
    await world.run("replace", "--execute", "--entry", 1);
    assertEquals((await promote(sql, id)).outcome, "asset_not_sanitized");
    await world.run("replace", "--execute", "--entry", 2);
    // The refusal of new upload names does not change.
    await assertRejects(
      () =>
        addAssets(sql, id, [{
          ...copy(),
          url: upload(newUploadId(), "new").url,
        }]),
      Error,
      "asset_upload_not_copied",
    );
    assertEquals((await promote(sql, id)).outcome, "created");
    assertEquals(
      new Set(Object.values(await shown())),
      new Set(["copy of first", "copy of second"]),
    );
    // The media of the promotion joins its holder at the next plan.
    await world.run("plan");
    const { originals } = await world.manifest();
    assertEquals(
      originals.map(({ holders }) =>
        holders.map(({ rows }) => rows.map(({ table }) => table))
      ),
      Array(2).fill([["submissions_assets", "media"]]),
    );
  });
});

Deno.test("a copy that is too old, already used or misnamed writes nothing", async () => {
  await withSession(async ({ sql, submission, store, upload, another }) => {
    const receipt = upload("root-window", "window");
    const asset = await insertAsset(sql, submission.id, receipt);
    const other = copy();
    await addAssets(sql, await another(), [other]);
    const request = (
      created_at: string,
      url = copy().url,
    ): Replacement => ({
      key: `submission:${submission.id}`,
      expected: "root-window",
      correction: false,
      rows: [{
        table: "submissions_assets",
        id: Number(asset),
        parent: `submission:${submission.id}`,
        url: receipt.url,
      }],
      copy: { url, width: 90, height: 70, created_at },
      cloud,
    });
    const before = (await row(sql, "submissions_assets", asset)).json;
    for (
      const [created, url, outcome] of [
        [-61, undefined, "copy_too_old"],
        [6, undefined, "copy_too_old"],
        [0, other.url, "copy_already_used"],
        [0, receipt.url, "copy_name_refused"],
      ] as const
    ) {
      assertEquals(
        await store.replace(request(minutesFromNow(created), url)),
        outcome,
      );
      assertEquals((await row(sql, "submissions_assets", asset)).json, before);
    }
    // The controls: the same request inside its window.
    assertEquals(
      await store.replace(request(minutesFromNow(-59))),
      "replaced",
    );
  });
});

Deno.test("the window is checked after the wait for the lock", async () => {
  await withSession(async ({ sql, submission, upload }) => {
    const receipt = upload("root-window", "window");
    const asset = await insertAsset(sql, submission.id, receipt);
    await withConnections(async (holder, waiter) => {
      let pending: Promise<string> | undefined;
      await holder.begin(async (tx) => {
        await tx`select 1 from public.content_submissions where id = ${submission.id} for update`;
        pending = createStore(waiter).replace({
          key: `submission:${submission.id}`,
          expected: "root-window",
          correction: false,
          rows: [{
            table: "submissions_assets",
            id: Number(asset),
            parent: `submission:${submission.id}`,
            url: receipt.url,
          }],
          copy: {
            url: copy().url,
            width: 90,
            height: 70,
            // Valid when it starts, expired when it gets the lock.
            created_at: new Date(Date.now() - 3_600_000 + 1_500).toISOString(),
          },
          cloud,
        });
        await waitForLock(sql, "historical-second");
        await new Promise((resolve) => setTimeout(resolve, 1_800));
      });
      assertEquals(await pending, "copy_too_old");
    });
    assertEquals(
      (await row(sql, "submissions_assets", asset)).url,
      receipt.url,
    );
  });
});

// Concurrent events ----------------------------------------------------------

/** Runs `change` after a copy was made, right before its transaction. */
function beforeCommit(world: World, store: Store, change: () => unknown) {
  let once = true;
  world.overrides = {
    store: {
      ...store,
      replace: async (request) => {
        if (once) {
          once = false;
          await change();
        }
        return await store.replace(request);
      },
    },
  };
}

Deno.test("a promotion that commits first stops the replacement", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, shown } = session;
    const asset = await insertAsset(
      sql,
      submission.id,
      upload("root-promoted", "photo"),
    );
    await world.run("plan");
    // The promotion has the lock when the transaction asks for it.
    await withConnections(async (promoter, replacer) => {
      world.overrides = {
        store: {
          ...createStore(replacer),
          cleanupWindow: store.cleanupWindow,
        },
      };
      let pending: Promise<{ outcomes: unknown }> | undefined;
      await promoter.begin(async (tx) => {
        const { outcome } = await promote(tx as unknown as Sql, submission.id);
        assertEquals(outcome, "created");
        pending = world.run("replace", "--execute");
        await waitForLock(sql, "historical-second");
      });
      assertEquals((await pending!).outcomes, { references_changed: 1 });
    });
    world.overrides = { store };
    const [{ id: media }] = await sql`select id from public.media`;
    assertEquals(await shown(), {
      [`submissions_assets ${asset}`]: "photo",
      [`media ${media}`]: "photo",
    });
    // Planned again, with the new media.
    await world.run("plan");
    assertEquals((await world.run("replace", "--execute")).outcomes, {
      replaced: 1,
    });
    assertEquals(await shown(), {
      [`submissions_assets ${asset}`]: "copy of photo",
      [`media ${media}`]: "copy of photo",
    });
  });
});

Deno.test("a promotion or a deletion that waits sees the copy", async () => {
  for (const event of ["promotion", "deletion"]) {
    await withSession(async (session) => {
      const { sql, submission, world, upload, shown } = session;
      const { id } = submission;
      const asset = await insertAsset(sql, id, upload(newUploadId(), "photo"));
      await world.run("plan");
      await withConnections(async (replacer, waiter) => {
        world.overrides = {
          store: {
            ...createStore(replacer),
            cleanupWindow: () => Promise.resolve(window),
          },
        };
        let replacement: Promise<{ outcomes: unknown }> | undefined;
        let waiting: Promise<unknown> | undefined;
        // The replacement has the lock of the submission, and waits for the row.
        await sql.begin(async (tx) => {
          await tx`select 1 from public.submissions_assets where id = ${asset} for update`;
          replacement = world.run("replace", "--execute");
          await waitForLock(tx as unknown as Sql, "historical-first");
          waiting = event === "promotion"
            ? promote(waiter, id).then(({ outcome }) => outcome)
            : waiter`select public.delete_submission_asset(${id}, ${asset}) as outcome`
              .then(([{ outcome }]) => outcome);
          await waitForLock(tx as unknown as Sql, "historical-second");
        });
        const { outcomes } = await replacement!;
        const later = await waiting;
        if (event === "promotion") {
          assertEquals([outcomes, later], [{ replaced: 1 }, "created"]);
        } else assertEquals(later, "deleted");
      });
      world.overrides = {
        store: {
          ...createStore(sql),
          cleanupWindow: () => Promise.resolve(window),
        },
      };
      assertEquals(
        Object.values(await shown()),
        event === "promotion" ? ["copy of photo", "copy of photo"] : [],
      );
      const { entries } = await world.run("replace");
      assertEquals(entries, {
        [event === "promotion" ? "replaced" : "removed"]: 1,
      });
    });
  }
});

Deno.test("a photo that an Admin deletes first is planned again or closed", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, shown } = session;
    const { id } = submission;
    const receipt = upload(newUploadId(), "photo");
    const [first, second] = [
      await insertAsset(sql, id, receipt),
      await insertAsset(sql, id, receipt),
    ];
    await world.run("plan");
    const remove = (asset: DbBigint) => () =>
      sql`select public.delete_submission_asset(${id}, ${asset})`;
    beforeCommit(world, store, remove(first));
    assertEquals((await world.run("replace", "--execute")).outcomes, {
      references_changed: 1,
    });
    assertEquals(await shown(), { [`submissions_assets ${second}`]: "photo" });
    await world.run("plan");
    beforeCommit(world, store, remove(second));
    await world.run("replace", "--execute");
    const { entries } = await world.run("replace");
    assertEquals([entries, await shown()], [{ removed: 1 }, {}]);
  });
});

Deno.test("media that move to another parent move to their new holder", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, place, shown } = session;
    await insertAsset(sql, submission.id, upload("root-moved", "photo"));
    await promote(sql, submission.id);
    const [{ id: media }] = await sql`select id from public.media`;
    const parent = await place();
    await world.run("plan");
    await withConnections(async (mover, replacer) => {
      world.overrides = {
        store: {
          ...createStore(replacer),
          cleanupWindow: store.cleanupWindow,
        },
      };
      let pending: Promise<{ outcomes: unknown }> | undefined;
      await mover.begin(async (tx) => {
        await tx`update public.media set place_id = ${parent} where id = ${media}`;
        pending = world.run("replace", "--execute");
        await waitForLock(sql, "historical-second");
      });
      assertEquals((await pending!).outcomes, { references_changed: 1 });
    });
    world.overrides = { store };
    assertEquals(Object.values(await shown()), ["photo", "photo"]);
    await world.run("plan");
    const holders = (await world.manifest()).originals[0].holders;
    assertEquals(
      holders.map(({ key, rows }) => [key, rows.map(({ table }) => table)]),
      [
        [`submission:${submission.id}`, ["submissions_assets"]],
        ["catalogue", ["media"]],
      ],
    );
    await world.run("replace", "--execute");
    // Two holders, so two copies.
    const { rows } = await createStore(sql).snapshot();
    assertEquals(new Set(rows.map(({ url }) => url)).size, 2);
    assertEquals(Object.values(await shown()), [
      "copy of photo",
      "copy of photo",
    ]);
  });
});

Deno.test("a change of status is no conflict", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, shown } = session;
    await insertAsset(sql, submission.id, upload(newUploadId(), "photo"));
    await world.run("plan");
    beforeCommit(
      world,
      store,
      () =>
        sql`update public.content_submissions set status = 'rejected' where id = ${submission.id}`,
    );
    assertEquals((await world.run("replace", "--execute")).outcomes, {
      replaced: 1,
    });
    assertEquals(Object.values(await shown()), ["copy of photo"]);
    assertEquals(
      (await row(sql, "content_submissions", submission.id)).status,
      "rejected",
    );
  });
});

Deno.test("after a lost answer the rows say what happened", async () => {
  for (const committed of [true, false]) {
    await withSession(async (session) => {
      const { sql, submission, world, store, upload, shown } = session;
      await insertAsset(sql, submission.id, upload(newUploadId(), "photo"));
      await world.run("plan");
      let calls = 0;
      world.overrides = {
        store: {
          ...store,
          replace: async (request) => {
            if (++calls > 1) return await store.replace(request);
            if (committed) await store.replace(request);
            throw new Error("connection lost");
          },
        },
      };
      assertEquals((await world.run("replace", "--execute")).outcomes, {
        replaced: 1,
      });
      assertEquals(calls, committed ? 1 : 2);
      assertEquals(world.cloudinary.count("upload"), 1);
      assertEquals(Object.values(await shown()), ["copy of photo"]);
      const extract = JSON.parse(
        await Deno.readTextFile(`${world.folders[1]}/provenance.json`),
      );
      const { rows } = await store.snapshot();
      assertEquals(
        extract.originals[0].holders[0].rows[0].new_url,
        rows[0].url,
      );
    });
  }
});

Deno.test("a reference in other text that appears after the plan stops it", async () => {
  const changes: [string, (session: Session, url: string) => unknown][] = [
    ["place", async ({ sql, place }, url) => {
      await sql`update public.places set description = ${`See ${url}`} where id = ${await place()}`;
    }],
    [
      "description of a submission",
      ({ sql, submission }, url) =>
        sql`update public.content_submissions set description = 'x',
        description_delta = ${
          sql.json([{ insert: { image: url } }])
        } where id = ${submission.id}`,
    ],
    [
      "city",
      ({ sql, submission }, url) =>
        sql`update public.cities set name = name where name = ${submission.city}`
          .then(() =>
            sql`update public.content_submissions set internal_notes = ${
              encodeURIComponent(url)
            } where id = ${submission.id}`
          ),
    ],
    ["credits of a media", async ({ sql, place, media }, url) => {
      const id = await media(await place(), "https://example.test/a.jpg");
      await sql`update public.media set license_url = ${url} where id = ${id}`;
    }],
  ];
  for (const [label, change] of changes) {
    await withSession(async (session) => {
      const { sql, submission, world, store, upload } = session;
      const receipt = upload(newUploadId(), "photo");
      const asset = await insertAsset(sql, submission.id, receipt);
      await world.run("plan");
      beforeCommit(world, store, () => change(session, receipt.url));
      assertEquals(
        (await world.run("replace", "--execute")).outcomes,
        { references_changed: 1 },
        label,
      );
      assertEquals(
        (await row(sql, "submissions_assets", asset)).url,
        receipt.url,
      );
      assertEquals((await world.run("plan")).blocked, { text: 1 }, label);
      await world.run("replace", "--execute");
      assertEquals(
        (await row(sql, "submissions_assets", asset)).url,
        receipt.url,
      );
    });
  }
});

Deno.test("an image of the importer is not replaced", async () => {
  await withSession(async ({ sql, submission, world, upload }) => {
    const name = crypto.randomUUID();
    await insertAsset(sql, submission.id, upload(name, "import"));
    await sql`
      insert into public.external_event_image_uploads (public_id, content_submission_id)
      values (${name}, ${submission.id})
    `;
    try {
      assertEquals((await world.run("plan")).blocked, { import: 1 });
      assertEquals((await world.run("replace", "--execute")).outcomes, {});
    } finally {
      await sql`delete from public.external_event_image_uploads where public_id = ${name}`;
    }
  });
});

// Cleanup window -------------------------------------------------------------

/** The statements of the runbook, by the comment at their start. */
async function runbookSql(name: string): Promise<string> {
  const runbook = await Deno.readTextFile(
    new URL(
      "../tools/historical_image_replacement_runbook.md",
      import.meta.url,
    ),
  );
  const found = [...runbook.matchAll(/^( *)```sql\n([\s\S]*?)^ *```/gm)]
    .map(([, indent, sql]) =>
      sql.replaceAll(new RegExp(`^${indent}`, "gm"), "")
    )
    .filter((sql) => sql.startsWith(`-- ${name}\n`));
  assertEquals(found.length, 1, name);
  return found[0];
}

Deno.test("the window is open only after a complete run and well before the next", async () => {
  assertEquals(
    await runbookSql("cleanup window"),
    `-- cleanup window\n${CLEANUP_WINDOW_SQL};\n`,
  );
  const sql = databaseClient();
  try {
    /** The state of one rolled back transaction, in minutes from now. */
    const read = async (state: {
      job?: number | string | null;
      active?: boolean;
      runs?: {
        started: number;
        ended?: boolean;
        complete?: boolean;
        mode?: string;
        dry_run?: boolean;
      }[];
    }) => {
      const { job = -120, active = true, runs = [{ started: -120 }] } = state;
      let window: Record<string, unknown> = {};
      await sql.begin(async (tx) => {
        await tx`delete from public.submission_image_cleanup_runs`;
        await tx`select cron.unschedule(jobid) from cron.job where jobname = 'cleanup-submission-images'`;
        if (job !== null) {
          const at = new Date(Date.now() + Number(job) * 60_000);
          const schedule = typeof job === "string"
            ? job
            : `${at.getUTCMinutes()} ${at.getUTCHours()} * * *`;
          await tx`select cron.schedule('cleanup-submission-images', ${schedule}, 'select 1')`;
          if (!active) {
            await tx`select cron.alter_job(jobid, active := false) from cron.job where jobname = 'cleanup-submission-images'`;
          }
        }
        for (const run of runs) {
          const {
            started,
            ended = true,
            complete = true,
            mode = "scheduled",
            dry_run = false,
          } = run;
          // A minute later than the start of the job, as the real one.
          await tx`
            insert into public.submission_image_cleanup_runs
              (started_at, ended_at, dry_run, complete, mode, listing_capacity)
            values (now() + ${`${started} minutes 59 seconds`}::interval,
              ${ended ? tx`now()` : null}, ${dry_run}, ${complete}, ${mode}, 1)
          `;
        }
        [window] = await tx.unsafe(CLEANUP_WINDOW_SQL);
        await tx`select 1`;
        throw new Error("rollback");
      }).catch((error) => {
        if (error.message !== "rollback") throw error;
      });
      assertEquals(window.open, window.reason === "open");
      return window.reason;
    };
    assertEquals(await read({}), "open");
    assertEquals(await read({ job: null }), "job_not_active");
    assertEquals(await read({ active: false }), "job_not_active");
    assertEquals(await read({ job: "*/5 * * * *" }), "job_not_active");
    for (
      const runs of [
        [],
        [{ started: -120, ended: false }],
        [{ started: -120, complete: false }],
        // Only the run of yesterday: the one of today never started.
        [{ started: -120 - 24 * 60 }],
        // A later run by hand does not replace it.
        [{ started: -120, complete: false }, { started: -60, mode: "manual" }],
        [{ started: -120, dry_run: true }],
      ]
    ) assertEquals(await read({ runs }), "last_run_not_complete");
    assertEquals(
      await read({
        runs: [{ started: -120 }, { started: -9, mode: "manual" }],
      }),
      "other_run_recent",
    );
    assertEquals(
      await read({
        runs: [{ started: -120 }, { started: -12, mode: "manual" }],
      }),
      "open",
    );
    const yesterday = (minutes: number) => [{ started: minutes - 24 * 60 }];
    assertEquals(
      await read({ job: 29, runs: yesterday(29) }),
      "next_start_close",
    );
    assertEquals(await read({ job: 32, runs: yesterday(32) }), "open");
  } finally {
    await sql.end();
  }
});

// Recovery -------------------------------------------------------------------

/** The clock of the tool and of Cloudinary is again the one of the database. */
const realTime = (world: World) => {
  world.time = Date.now();
};
const planId = async (world: World) => (await world.manifest()).plan_id;

Deno.test("a restore never keeps a refused copy in a row that no plan saw", async () => {
  await withSession(async ({ sql, submission, world, upload }) => {
    const asset = await insertAsset(
      sql,
      submission.id,
      upload("root-wrong", "photo"),
    );
    await world.run("plan");
    await world.run("replace", "--execute");
    const { url: wrong } = await row(sql, "submissions_assets", asset);
    // Published, saved in a backup and deleted, all before the next plan.
    assertEquals((await promote(sql, submission.id)).outcome, "created");
    const backup = await backupOf(sql, "media");
    const { id, url: published } = backup[0].json;
    assertEquals([backup.length, published], [1, wrong]);
    await sql`delete from public.media where id = ${String(id)}`;
    realTime(world);
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();
    assertEquals(
      (await world.run("replace", "--correct", 1, "--execute")).outcomes,
      { replaced: 1 },
    );
    const { url: right } = await row(sql, "submissions_assets", asset);
    assert(right !== wrong);
    const readExtract = async () =>
      JSON.parse(
        await Deno.readTextFile(`${world.folders[1]}/provenance.json`),
      );

    await restore(sql, "media", backup);
    const { message } = await assertRejects(() => recover(sql, world), Error);
    assertEquals(message, "not_reconciled");
    assertEquals((await row(sql, "media", String(id))).url, wrong);

    // Added by hand to the holder of that copy, with and without its photo.
    const key = `media ${id}`;
    for (
      const [new_url, result, shown] of [
        [right, "recovered", right],
        [null, "not in the mapping", "https://image-removed.invalid/"],
      ]
    ) {
      await restore(sql, "media", backup);
      const extract = await readExtract();
      const holder = extract.originals
        // deno-lint-ignore no-explicit-any
        .flatMap(({ holders }: any) => holders)
        // deno-lint-ignore no-explicit-any
        .find(({ wrong_copies }: any) => wrong_copies.includes(wrong));
      holder.rows.push({ table: "media", id, url: wrong, new_url });
      const { results, may_open } = await recover(sql, world, extract);
      assertEquals([results, may_open], [{ [key]: result }, true]);
      assertEquals((await row(sql, "media", String(id))).url, shown);
    }

    // Once the copy is destroyed no image is shown: the row is only cleared.
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assert(
      !world.cloudinary.images.has(/submissions\/[0-9a-f-]+/.exec(wrong)![0]),
    );
    await restore(sql, "media", backup);
    const last = await recover(sql, world);
    assertEquals(
      [last.results, last.may_open, last.cleanup_may_resume],
      [{ [key]: "not in the mapping" }, true, false],
    );
  });
});

Deno.test("a wrong copy is corrected after a promotion published it", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, shown } = session;
    const { cloudinary } = world;
    const name = newUploadId();
    const asset = await insertAsset(sql, submission.id, upload(name, "photo"));
    await insertAsset(sql, submission.id, upload("root-other", "other"));
    await world.run("plan");
    await world.run("replace", "--execute");
    await world.run("retire", "--execute");
    assert(!cloudinary.images.has(name));
    // Published only now, with the copy that turns out to be wrong.
    assertEquals((await promote(sql, submission.id)).outcome, "created");
    realTime(world);
    await world.run("plan");
    const { url: wrong } = await row(sql, "submissions_assets", asset);
    const { entry } = (await world.manifest()).originals.find((
      { public_id },
    ) => public_id === name)!.holders[0];
    // One network keeps it after its destroy.
    await cloudinary.fetch(wrong.replace("//res.", "//resa."), {
      redirect: "manual",
    });
    cloudinary.stale.add("akamai");

    await world.run("replace", "--correct", entry, "--execute");
    assertEquals((await row(sql, "submissions_assets", asset)).url, wrong);
    await world.acceptAll();
    assertEquals(
      (await world.run("replace", "--correct", entry, "--execute")).outcomes,
      { replaced: 1 },
    );
    const { url: second } = await row(sql, "submissions_assets", asset);
    const media =
      await sql`select url from public.media where url in (${wrong}, ${second})`;
    assertEquals([second === wrong, media.map(({ url }) => url)], [
      false,
      [second],
    ]);
    assertEquals(
      new Set(Object.values(await shown())),
      new Set(["copy of photo", "copy of other"]),
    );

    const check = async () =>
      (await world.run("check", "--plan-id", await planId(world))).exceptions;
    assertEquals(await check(), { original_stored: 1, url_open: 4 });
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    assertEquals(await check(), { url_open: 1 });
    // Also after a restart.
    await world.run("retire", "--execute");
    assertEquals(await check(), { url_open: 1 });
    cloudinary.caches.akamai.clear();
    await world.run("retire", "--execute");
    assertEquals(await check(), {});
    assertEquals((await store.snapshot()).rows.length, 4);
  });
});

Deno.test("a lock or an error of the database never changes a row", async () => {
  await withSession(async ({ sql, submission, world, store, upload }) => {
    const asset = await insertAsset(sql, submission.id, upload("root", "a"));
    await world.run("plan");
    const { url } = await row(sql, "submissions_assets", asset);
    await withConnections(async (holder, replacer) => {
      world.overrides = {
        store: {
          ...createStore(replacer),
          cleanupWindow: store.cleanupWindow,
        },
      };
      // Somebody keeps the lock: it gives up after ten seconds, then tries again.
      const started = Date.now();
      await holder.begin(async (tx) => {
        await tx`select 1 from public.content_submissions where id = ${submission.id} for update`;
        const pending = createStore(replacer).replace({
          key: `submission:${submission.id}`,
          expected: "root",
          correction: false,
          rows: [],
          copy: { url, width: 1, height: 1, created_at: "" },
          cloud,
        });
        const error = await assertRejects(() => pending, Error);
        assertEquals((error as { code?: string }).code, "55P03");
      });
      assert(Date.now() - started < 20_000);
      // A definite error is no reason to go on with the next holder.
      await replacer`set default_transaction_read_only = on`;
      assertEquals(
        await world.run("replace", "--execute"),
        "unexpected PostgresError 25006",
      );
    });
    assertEquals((await row(sql, "submissions_assets", asset)).url, url);
  });
});

Deno.test("a restore never settles on a copy that was refused", async () => {
  await withSession(async ({ sql, submission, world, store, upload }) => {
    const asset = await insertAsset(
      sql,
      submission.id,
      upload("root-wrong", "photo"),
    );
    const key = `submissions_assets ${asset}`;
    const shown = async () => (await row(sql, "submissions_assets", asset)).url;
    const original = await backupOf(sql, "submissions_assets");
    await world.run("plan");
    await world.run("replace", "--execute");
    const backup = await backupOf(sql, "submissions_assets");
    const wrong = await shown();
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    assertEquals(world.cloudinary.images.has("root-wrong"), false);
    realTime(world);
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();

    // The process ends right after the commit of the correction.
    let ended = false;
    world.overrides = {
      store: {
        ...store,
        snapshot: () =>
          ended ? Promise.reject(new Error("interrupted")) : store.snapshot(),
        replace: async (request) => {
          const outcome = await store.replace(request);
          ended = true;
          return outcome;
        },
      },
    };
    assertEquals(
      await world.run("replace", "--correct", 1, "--execute"),
      "unexpected Error",
    );
    world.overrides = { store };
    const right = await shown();
    assert(right !== wrong);
    const committed = await backupOf(sql, "submissions_assets");
    const extract = async () =>
      JSON.parse(
        await Deno.readTextFile(`${world.folders[1]}/provenance.json`),
      );
    const stale = await extract();
    const newUrls = ({ originals }: typeof stale) =>
      // deno-lint-ignore no-explicit-any
      originals.flatMap(({ holders }: any) => holders)
        // deno-lint-ignore no-explicit-any
        .flatMap(({ rows }: any) => rows);
    assertEquals(newUrls(stale)[0].new_url, wrong);

    // Neither the wrong copy nor the original is repaired to the wrong copy.
    for (const old of [backup, original]) {
      await restore(sql, "submissions_assets", old);
      const before = await shown();
      const { message } = await assertRejects(
        () => recover(sql, world, stale),
        Error,
      );
      assertEquals(message, "not_reconciled");
      assertEquals(await shown(), before);
    }

    // Reconciled by the plan, from the rows that production really has.
    await restore(sql, "submissions_assets", committed);
    await world.run("plan");
    for (const old of [backup, original]) {
      await restore(sql, "submissions_assets", old);
      const { states, results, may_open } = await recover(sql, world);
      assertEquals(
        [states, results, may_open],
        [{ [key]: "gone" }, { [key]: "recovered" }, true],
      );
      assertEquals(await shown(), right);
    }

    // Reconciled by hand, without an accepted copy: the photo is removed.
    await restore(sql, "submissions_assets", backup);
    newUrls(stale)[0].new_url = null;
    const { results, may_open, cleanup_may_resume } = await recover(
      sql,
      world,
      stale,
    );
    assertEquals(
      [results, may_open, cleanup_may_resume],
      [{ [key]: "not in the mapping" }, true, false],
    );
  });
});

Deno.test("a restore after an interrupted correction finds the accepted copy", async () => {
  await withSession(async ({ sql, submission, world, upload, shown }) => {
    const asset = await insertAsset(
      sql,
      submission.id,
      upload(newUploadId(), "photo"),
    );
    const backup = await backupOf(sql, "submissions_assets");
    await world.run("plan");
    await world.run("replace", "--execute");
    await world.run("replace", "--correct", 1, "--execute");
    await world.acceptAll();
    // The promotion commits between the two runs of the correction.
    assertEquals((await promote(sql, submission.id)).outcome, "created");
    realTime(world);
    assertEquals(
      (await world.run("replace", "--correct", 1, "--execute")).outcomes,
      { references_changed: 1 },
    );
    await world.run("plan");
    const { url: wrong } = await row(sql, "submissions_assets", asset);
    await world.run("replace", "--execute");
    assertEquals((await row(sql, "submissions_assets", asset)).url, wrong);
    assertEquals(
      (await world.run("replace", "--correct", 1, "--execute")).outcomes,
      { replaced: 1 },
    );
    const { url } = await row(sql, "submissions_assets", asset);
    world.time += 61 * 60_000;
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).exceptions,
      {},
    );

    await restore(sql, "submissions_assets", backup);
    const { results } = await recover(sql, world);
    assertEquals(results, { [`submissions_assets ${asset}`]: "recovered" });
    assertEquals((await row(sql, "submissions_assets", asset)).url, url);
    assertEquals(
      new Set(Object.values(await shown())),
      new Set(["copy of photo"]),
    );
  });
});

/** Steps 3 to 5 of the runbook, in one connection as in one session of psql. */
async function recover(sql: Sql, world: World, extract?: unknown) {
  const { images } = await listAllCloudinaryImages({
    config,
    fetchImpl: world.cloudinary.fetch,
  });
  const input = JSON.stringify({
    images,
    extract: extract ??
      JSON.parse(
        await Deno.readTextFile(`${world.folders[1]}/provenance.json`),
      ),
  });
  assert(!input.includes("$input$"));
  const session = databaseClient();
  try {
    await session.unsafe(
      (await runbookSql("restored database: load")).replace(
        ":'restore'",
        () => `$input$${input}$input$`,
      ),
    );
    const found = await session`
      select "table" || ' ' || id as key, state from restored_rows
    `;
    await session.unsafe(await runbookSql("restored database: repair"));
    const [verified] = await session.unsafe(
      await runbookSql("restored database: verify"),
    );
    return {
      states: Object.fromEntries(found.map(({ key, state }) => [key, state])),
      results: Object.fromEntries(
        (await session`select "table" || ' ' || id as key, result from image_repair`)
          .map(({ key, result }) => [key, result]),
      ),
      may_open: verified.may_open,
      cleanup_may_resume: verified.cleanup_may_resume,
    };
  } finally {
    await session.end();
  }
}

/** Puts rows back as a backup had them, with their IDs. */
async function restore(
  sql: Sql,
  table: "media" | "submissions_assets",
  rows: { json: Record<string, unknown> }[],
) {
  const name = sql(`public.${table}`);
  for (const { json } of rows) {
    await sql`delete from ${name} where id = ${String(json.id)}`;
    await sql`
      insert into ${name} overriding system value
      select * from jsonb_populate_record(null::${name}, ${
      sql.json(json as never)
    })
    `;
  }
}
const backupOf = async (sql: Sql, table: string) =>
  await sql<{ json: Record<string, unknown> }[]>`
    select to_jsonb(value) as json from ${sql(`public.${table}`)} as value
  `;

Deno.test("a restore after the closure puts every row back on its copy", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, upload, place, media, another, shown } =
      session;
    const name = newUploadId();
    const receipt = upload(name, "upload");
    const asset = await insertAsset(sql, submission.id, receipt);
    const parent = await place();
    const root = await media(parent, upload("root photo", "root").url);
    // A name with a folder, a space and an escaped letter.
    const strange = await media(
      parent,
      (world.cloudinary.add("folder/caffè v1", photo("strange")),
        world.cloudinary.url("folder/caffè v1", "jpg").replace(
          "caffè v1",
          "caff%C3%A8%20v1",
        )),
    );
    const cleanRoot = await media(
      parent,
      (world.cloudinary.add("root-clean", photo("clean", {})),
        world.cloudinary.url("root-clean", "jpg")),
    );
    const hotlink = await media(parent, "https://example.test/photo.jpg");
    const reused = await media(parent, upload("root-reused", "reused").url);
    const reusedGone = await media(parent, upload("root-later", "later").url);
    const final = await insertAsset(
      sql,
      await another("rejected"),
      upload("root-final", "final"),
    );
    await sql`update public.media set url = replace(url, ' ', '%20') where id = ${root}`;

    const backup = {
      media: await backupOf(sql, "media"),
      submissions_assets: await backupOf(sql, "submissions_assets"),
    };
    assertEquals((await world.run("plan")).originals, 6);
    await world.run("replace", "--execute");
    await world.run("retire", "--execute");
    await world.run("retire", "--execute");
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).accepted,
      true,
    );
    const closed = await shown();

    await restore(sql, "media", backup.media);
    await restore(sql, "submissions_assets", backup.submissions_assets);
    // These IDs belong to other photos in the backup, and one does not exist.
    await sql`update public.media set url = 'https://example.test/other.jpg' where id = ${reused}`;
    await sql`update public.media set url = ${
      upload("root-earlier", "earlier").url
    } where id = ${reusedGone}`;
    world.cloudinary.images.delete("root-earlier");
    // And this photo came after the plan, so no mapping has it: its image is gone.
    const unmapped = await media(parent, upload("root-unmapped", "gone").url);
    world.cloudinary.images.delete("root-unmapped");

    const result = await recover(sql, world);
    assertEquals(result.states, {
      [`submissions_assets ${asset}`]: "gone",
      [`submissions_assets ${final}`]: "gone",
      [`media ${root}`]: "gone",
      [`media ${strange}`]: "gone",
      [`media ${cleanRoot}`]: "kept",
      [`media ${hotlink}`]: "other site",
      [`media ${reused}`]: "other site",
      [`media ${reusedGone}`]: "gone",
      [`media ${unmapped}`]: "gone",
    });
    assertEquals(result.results, {
      [`submissions_assets ${asset}`]: "recovered",
      [`submissions_assets ${final}`]: "recovered",
      [`media ${root}`]: "recovered",
      [`media ${strange}`]: "recovered",
      [`media ${reusedGone}`]: "not in the mapping",
      [`media ${unmapped}`]: "not in the mapping",
    });
    // An incomplete mapping keeps the cleanup stopped.
    assertEquals([result.may_open, result.cleanup_may_resume], [true, false]);
    const after = await shown();
    for (const key of Object.keys(closed)) {
      if ([`media ${reused}`, `media ${reusedGone}`].includes(key)) continue;
      assertEquals(after[key], closed[key], key);
    }
    assertEquals(
      after[`media ${reused}`],
      "missing https://example.test/other.jpg",
    );
    const lost = await row(sql, "media", unmapped);
    assertEquals([lost.url, lost.deleted_at !== null], [
      "https://image-removed.invalid/",
      true,
    ]);
    // Nothing else of the rows changed.
    const old = backup.media.find(({ json }) =>
      String(json.id) === String(root)
    )!;
    const now = (await row(sql, "media", root)).json;
    assertEquals(
      Object.keys(now).filter((name) => now[name] !== old.json[name]).sort(),
      ["modified_at", "url"],
    );
    const replay = await associate(sql, submission.id, receipt);
    assertEquals([replay.outcome, replay.id], ["replayed", asset]);
    assertEquals((await promote(sql, submission.id)).outcome, "created");

    // The job that the restore brings back has the old secret.
    let calls = 0;
    const handler = createHandler({
      secret: "a new secret",
      createStore: () => {
        calls++;
        throw new Error("not authorized");
      },
      listImages: () => Promise.reject(new Error("not authorized")),
      destroyImage: () => Promise.reject(new Error("not authorized")),
      now: () => 0,
      random: () => 0,
      logSummary: () => {},
      logFailure: () => {},
    });
    const response = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { "x-cleanup-secret": "the secret of the backup" },
        body: JSON.stringify({ dry_run: false, mode: "scheduled" }),
      }),
    );
    assertEquals([response.status, calls], [401, 0]);
  });
});

Deno.test("a restore before the closure keeps only an original never sent a destroy", async () => {
  await withSession(async (session) => {
    const { sql, world, place, media, upload, submission } = session;
    const { cloudinary } = world;
    const parent = await place();
    const [gone, takenOver, asked, kept] = [
      newUploadId(),
      newUploadId(),
      "root-asked",
      "root-kept",
    ];
    const rows: DbBigint[] = [];
    for (const name of [gone, takenOver, asked, kept]) {
      rows.push(await media(parent, upload(name, name).url));
    }
    await insertAsset(sql, submission.id, upload("root-extra", "extra"));
    const backup = await backupOf(sql, "media");
    await world.run("plan");
    await world.run("replace", "--execute");
    // The pilot is open: its root image is still there, but asked for.
    let asksLeft = 0;
    cloudinary.fault = ({ kind, target }) => {
      if (kind !== "destroy") return;
      asksLeft++;
      return target.startsWith("root-") ? "lost_request" : undefined;
    };
    await world.run("retire", "--execute");
    assert(asksLeft > 0);
    cloudinary.fault = () => undefined;
    const manifest = await world.manifest();
    const sent = manifest.originals.filter(({ destroys }) =>
      destroys.length > 0
    ).map(({ public_id }) => public_id);
    const uploadsGone = [gone, takenOver].filter((name) => sent.includes(name));
    assertEquals([uploadsGone.length, sent.length], [1, 2]);
    // The other upload: destroyed by the cleanup, and its name used again.
    const other = [gone, takenOver].find((name) => !sent.includes(name))!;
    cloudinary.destroy(other);
    cloudinary.add(other, photo("another person", {}));

    await restore(sql, "media", backup);
    const { states, results, may_open } = await recover(sql, world);
    const state = (name: string) =>
      states[
        `media ${rows[[gone, takenOver, asked, kept].indexOf(name)]}`
      ];
    const stillThere = [asked, kept].filter((name) => !sent.includes(name));
    assertEquals([state(gone), state(takenOver)], ["gone", "gone"]);
    for (const name of [asked, kept]) {
      assertEquals(state(name), sent.includes(name) ? "gone" : "kept", name);
    }
    assertEquals(new Set(Object.values(results)), new Set(["recovered"]));
    assertEquals(may_open, true);
    const shown = await session.shown();
    for (const name of stillThere) {
      const index = [gone, takenOver, asked, kept].indexOf(name);
      assertEquals(shown[`media ${rows[index]}`], name);
    }
    assert(!Object.values(shown).includes("another person"));
    // The session goes on from the original that was left.
    realTime(world);
    await world.run("plan");
    await world.run("replace", "--execute");
    assert(
      Object.values(await session.shown()).every((label) =>
        label.startsWith("copy of")
      ),
    );
  });
});

Deno.test("a photo whose copy is gone never shows the new image of its name", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, another, place, media, upload } = session;
    const { cloudinary } = world;
    const names = [newUploadId(), newUploadId(), newUploadId()];
    const parent = await place();
    const published = await media(parent, upload(names[0], "published").url);
    const pending = await insertAsset(
      sql,
      submission.id,
      upload(names[1], "pending"),
    );
    const finalId = await another("rejected");
    const final = await insertAsset(sql, finalId, upload(names[2], "final"));
    const backup = {
      media: await backupOf(sql, "media"),
      submissions_assets: await backupOf(sql, "submissions_assets"),
    };
    const oldUrls = [...backup.media, ...backup.submissions_assets].map((
      { json },
    ) => String(json.url));
    await world.run("plan");
    await world.run("replace", "--execute");
    // Removed later, and the cleanup destroys the copies and the originals.
    await sql`delete from public.media`;
    await sql`delete from public.submissions_assets`;
    await world.run("plan");
    for (const name of [...cloudinary.images.keys()]) cloudinary.destroy(name);
    // The names are used again by another person.
    for (const name of names) cloudinary.add(name, photo("another person", {}));

    await restore(sql, "media", backup.media);
    await restore(sql, "submissions_assets", backup.submissions_assets);
    await sql.unsafe(await runbookSql("restored database: close to clients"));
    const anonymous = databaseClient();
    try {
      await anonymous`set role anon`;
      await assertRejects(
        () => anonymous`select url from public.media`,
        Error,
        "permission denied",
      );
      const result = await recover(sql, world);
      assertEquals(
        new Set(Object.values(result.results)),
        new Set([
          "its copy does not exist",
        ]),
      );
      assertEquals([result.may_open, result.cleanup_may_resume], [true, true]);
      await sql.unsafe(await runbookSql("restored database: open to clients"));

      const read = async () =>
        (await anonymous`select url, deleted_at from public.media`).map((
          { url, deleted_at },
        ) => [url, deleted_at !== null]);
      assertEquals(await read(), [["https://image-removed.invalid/", true]]);
      await sql`update public.media set deleted_at = null where id = ${published}`;
      assertEquals(await read(), [["https://image-removed.invalid/", false]]);
    } finally {
      await anonymous.end();
      await sql.unsafe(await runbookSql("restored database: open to clients"));
    }
    // No row counts as a reference: the new uploads are only candidates.
    const candidates = await sql`
      select public_id from public.unreferenced_submission_images(${
      sql.json(names.map((public_id) => ({
        public_id,
        created_at: minutesFromNow(-49 * 60),
      })))
    })
    `;
    assertEquals(candidates.length, 3);
    assertEquals(await row(sql, "submissions_assets", pending), undefined);
    const safe = await row(sql, "submissions_assets", final);
    assertEquals(
      [safe.url, safe.width, safe.source_receipt],
      ["https://image-removed.invalid/", 640, null],
    );
    const { rows } = await createStore(sql).snapshot();
    assert(rows.every(({ url }) => !oldUrls.includes(url)));
    const promoted = await promote(sql, submission.id);
    assertEquals(promoted.outcome, "created");
    assertEquals(
      (await sql`select 1 from public.media where place_id = ${promoted.entity_id}`)
        .length,
      0,
    );
  });
});

Deno.test("without the mapping every retired name leaves the rows", async () => {
  await withSession(async (session) => {
    const { sql, world, place, media, upload, another } = session;
    const parent = await place();
    const finalId = await another("rejected");
    const [clean, deleted, upload1] = [
      await media(parent, upload("root-still", "still").url),
      await media(parent, upload("root-destroyed", "x").url, "2025-01-01"),
      await insertAsset(sql, finalId, upload(newUploadId(), "y")),
    ];
    const foreign = await media(
      parent,
      "https://res.cloudinary.com/another/image/upload/v1/a.jpg",
    );
    const unversioned = await media(
      parent,
      `https://res.cloudinary.com/${cloud}/image/upload/w_100/root-still.jpg`,
    );
    // An answer without images proves nothing about any of them.
    const listed = world.cloudinary.images;
    world.cloudinary.images = new Map();
    await assertRejects(
      () => recover(sql, world, { cloud, originals: [] }),
      Error,
      "empty_listing",
    );
    world.cloudinary.images = listed;
    world.cloudinary.images.delete("root-destroyed");
    const before = (await row(sql, "media", deleted)).deleted_at;
    const result = await recover(sql, world, { cloud, originals: [] });
    assertEquals(result.states, {
      [`media ${clean}`]: "kept",
      [`media ${unversioned}`]: "kept",
      [`media ${deleted}`]: "gone",
      // An upload name is retired also while an image still has it.
      [`submissions_assets ${upload1}`]: "gone",
      [`media ${foreign}`]: "not recognized",
    });
    assertEquals([result.may_open, result.cleanup_may_resume], [false, false]);
    assertEquals((await row(sql, "media", deleted)).deleted_at, before);
    assertEquals(
      (await row(sql, "submissions_assets", upload1)).url,
      "https://image-removed.invalid/",
    );
  });
});

// One original of two people -------------------------------------------------

Deno.test("one original shared by two submissions, through every interruption", async () => {
  await withSession(async (session) => {
    const { sql, submission, world, store, upload, another, shown } = session;
    const { cloudinary } = world;
    const name = newUploadId();
    const receipt = upload(name, "photo");
    // The first one was promoted before promotion refused upload names.
    const first = await insertAsset(sql, submission.id, {
      ...receipt,
      url: "https://example.test/later.jpg",
    });
    const { entity_id } = await promote(sql, submission.id);
    await sql`update public.submissions_assets set url = ${receipt.url} where id = ${first}`;
    await sql`update public.media set url = ${receipt.url} where place_id = ${entity_id}`;
    const secondId = await another();
    await insertAsset(sql, secondId, receipt);
    // The pilot needs an image at the root too.
    await insertAsset(sql, secondId, upload("root-pilot", "pilot"));

    /** Every committed reference names an image that exists. */
    const noneMissing = async () => {
      const labels = Object.values(await shown());
      assert(
        labels.every((label) => !label.startsWith("missing")),
        String(labels),
      );
      return labels.filter((label) => label.startsWith("copy of")).length;
    };
    const destroys = () =>
      cloudinary.requests.filter(({ kind, target }) =>
        kind === "destroy" && target === name
      ).length;
    await world.run("plan");
    const { holders } = (await world.manifest()).originals.find((
      { public_id },
    ) => public_id === name)!;
    assertEquals(holders.map(({ rows }) => rows.length).sort(), [1, 2]);
    const entryOf = (id: DbBigint) =>
      holders.find(({ key }) => key === `submission:${id}`)!.entry;

    // The process ends right after the commit of the first holder.
    let ended = false;
    world.overrides = {
      store: {
        ...store,
        snapshot: () =>
          ended ? Promise.reject(new Error("interrupted")) : store.snapshot(),
        replace: async (request) => {
          ended = true;
          return await store.replace(request);
        },
      },
    };
    const interrupted = await world.run(
      "replace",
      "--execute",
      "--entry",
      entryOf(submission.id),
    );
    assertEquals(interrupted, "unexpected Error");
    world.overrides = { store };
    assertEquals(await noneMissing(), 2);

    // A restart does not retire it: the other submission still uses it.
    const early = await world.run("retire", "--execute");
    assertEquals([early.outcomes.holders_open > 0, destroys()], [true, 0]);
    assertEquals(await noneMissing(), 2);

    await world.run("replace", "--execute");
    assertEquals(await noneMissing(), 4);
    const { rows } = await store.snapshot();
    const urlsOf = (id: DbBigint) =>
      new Set(
        rows.filter(({ parent }) =>
          parent === `submission:${id}` || parent === `place:${entity_id}`
        ).map(({ url }) => url),
      );
    // Three copies: two people never share one.
    assertEquals(new Set(rows.map(({ url }) => url)).size, 3);
    assertEquals(urlsOf(submission.id).size, 1);

    // The answer of the destroy is lost, and the process ends before a lookup.
    let sent = false;
    cloudinary.fault = ({ kind, target }) => {
      if (kind === "destroy" && target === name) {
        sent = true;
        return "lost_request";
      }
      if (sent && kind === "lookup") return "lost_request";
    };
    assertEquals(
      String(await world.run("retire", "--execute")).startsWith("cloudinary_"),
      true,
    );
    assertEquals([destroys(), cloudinary.images.has(name)], [1, true]);
    assertEquals(await noneMissing(), 4);

    // Meanwhile the cleanup destroys it, and the name is used again.
    cloudinary.fault = () => undefined;
    cloudinary.destroy(name);
    const reused = cloudinary.add(name, photo("uploaded again", {}));
    const newUrl = cloudinary.url(name, "jpg");
    const last = await world.run("retire", "--execute");
    assertEquals([destroys(), last.originals], [1, { retired: 2 }]);
    assertEquals(cloudinary.images.get(name), reused);
    assertEquals(await noneMissing(), 4);

    // The first request arrives only now: it removes the new upload, as
    // accepted in change 2A, and nothing that a row names.
    cloudinary.destroy(name);
    assertEquals(await noneMissing(), 4);
    // So the association of that upload fails, and the app sends it again.
    const error = await copyCloudinaryUpload({
      source: parseCloudinaryUploadSource(newUrl, cloud)!,
      config,
      // Cloudinary fetches the upload by its URL, which names nothing now.
      fetchImpl: (input, init) =>
        init?.method === "POST"
          ? Promise.resolve(Response.json({ error: {} }, { status: 400 }))
          : cloudinary.fetch(input, init),
    }).then(() => null, (error) => error);
    const { code, status } = assetCopyFailure([error]);
    assertEquals([code, status], ["ASSET_UNAVAILABLE", 409]);
    await world.run("retire", "--execute");
    assertEquals(destroys(), 1);
    assertEquals(
      (await world.run("check", "--plan-id", await planId(world))).accepted,
      true,
    );
  });
});
