import type { SupabaseClient } from "npm:@supabase/supabase-js@2.112.3";
import type { Database } from "../functions/_shared/database.types.ts";
import {
  importObservedAssets,
  importSourceAssetIfEligible,
  recoverImportedImages,
} from "../functions/import-external-events/index.ts";
import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import type { Row, RowList, Sql } from "npm:postgres@3.4.5";
import {
  committed,
  connect,
  type Fixture,
  ingest,
  serviceClient as assetClient,
  type Source,
  waitForLock as waitForAssetLock,
} from "./external_event_fixtures.ts";
const provider = "assets";
async function fixture(
  run: (
    sql: Sql,
    userId: string,
    source: Source,
    eventId: string,
  ) => Promise<void>,
) {
  const sql = connect();
  const userId = crypto.randomUUID();
  await sql`begin`;
  try {
    await sql`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'assets@example.test','{"display_name":"Assets"}')`;
    const source = await ingest(sql, userId, { provider });
    const [event] =
      await sql`insert into public.events(name,start_date,latitude,longitude) values ('Existing Event','2026-10-02',41,14) returning id`;
    await run(sql, userId, source, String(event.id));
  } finally {
    await sql`rollback`;
    await sql.end();
  }
}

Deno.test("moderation never queues a status notification request", () =>
  fixture(async (sql, userId, source) => {
    // Any request queued by this transaction counts, whatever its body.
    const queued = async () =>
      (await sql`select count(*)::int as count from net.http_request_queue`)[0]
        .count;
    const initial = await queued();
    const rejected = await ingest(sql, userId, { provider });
    const humans =
      await sql`insert into public.content_submissions(user_id,city,name,start_date)
      select ${userId},'City','Human Event','2026-10-02' from generate_series(1,2) returning id`;
    const city = `Notification ${crypto.randomUUID()}`;
    await sql`insert into public.cities(name) values (${city})`;
    for (const id of [source.submission_id, humans[0].id]) {
      await sql`update public.content_submissions set city=${city},category='experience',latitude=41,longitude=14 where id=${id}`;
      const [promotion] =
        await sql`select outcome from public.promote_content_submission(${id},'event',${userId})`;
      assertEquals(promotion.outcome, "created");
    }
    for (const id of [rejected.submission_id, humans[1].id]) {
      await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${id}`;
    }
    assertEquals(
      (await sql`select status from public.content_submissions where id in ${
        sql([
          source.submission_id,
          rejected.submission_id,
          humans[0].id,
          humans[1].id,
        ])
      } order by id`).map((r) => r.status),
      ["accepted", "rejected", "accepted", "rejected"],
    );
    assertEquals(await queued(), initial);
    assertEquals(
      (await sql`select count(*)::int as count from pg_trigger
        where tgname='notify-submission-status'`)[0].count,
      0,
    );
  }));

Deno.test("M7 claim checks persisted imported/pending/unlinked/zero-assets state and consumes immutable budget", () =>
  fixture(async (sql, userId, source, eventId) => {
    const id = String(source.submission_id);
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(987654321)`)[
        0
      ].outcome,
      "not_found",
    );
    const [human] =
      await sql`insert into public.content_submissions(user_id,city,name) values (${userId},'City','Human') returning id`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${human.id})`)[
        0
      ].outcome,
      "not_imported",
    );
    await sql`savepoint linked`;
    await sql`update public.external_event_records set event_id=${eventId} where id=${
      String(source.record_id)
    }`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "source_already_linked",
    );
    assertEquals(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${id}`)[
        0
      ].source_asset_import_claimed_at,
      null,
    );
    await sql`rollback to savepoint linked`;
    await sql`savepoint assets`;
    await sql`select * from public.add_submission_assets(${id},'[ {"url":"https://res.cloudinary.com/test/image/upload/v1/asset.png","width":100,"height":100,"mime_type":"image/png","duration_seconds":null} ]')`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "assets_present",
    );
    assertEquals(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${id}`)[
        0
      ].source_asset_import_claimed_at,
      null,
    );
    await sql`rollback to savepoint assets`;
    for (const role of ["anon", "authenticated"]) {
      await sql`savepoint denied`;
      await sql.unsafe(`set local role ${role}`);
      const error = await assertRejects(() =>
        sql`select * from public.claim_external_event_source_asset(${id})`
      );
      assertEquals((error as unknown as { code: string }).code, "42501");
      await sql`rollback to savepoint denied`;
    }
    const [before] =
      await sql`select modified_at::text as token from public.content_submissions where id=${id}`;
    await sql`set local role service_role`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "claimed",
    );
    const [claimed] =
      await sql`select source_asset_import_claimed_at::text as claimed,modified_at::text as token from public.content_submissions where id=${id}`;
    assert(claimed.claimed !== null);
    assertEquals(claimed.token, before.token);
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "already_claimed",
    );
    await sql`reset role`;
    for (const reset of [null, "2000-01-01"]) {
      await sql`savepoint no_reset`;
      const error = await assertRejects(() =>
        sql`update public.content_submissions set source_asset_import_claimed_at=${reset}::timestamptz where id=${id}`
      );
      assertEquals((error as Error).message, "source_asset_claim_irreversible");
      await sql`rollback to savepoint no_reset`;
    }
    assertEquals(
      (await sql`select source_asset_import_claimed_at::text as claimed from public.content_submissions where id=${id}`)[
        0
      ].claimed,
      claimed.claimed,
    );
    await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${id}`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "not_pending",
    );
  }));

Deno.test("M7 overlapping claims have exactly one winner with submission→record locks", async () => {
  const observer = connect(),
    first = connect(),
    second = connect();
  const userId = crypto.randomUUID();
  let source: Source | undefined,
    firstActive = false,
    secondActive = false;
  let claiming: Promise<RowList<Row[]>> | undefined;
  try {
    await observer`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'race@example.test','{"display_name":"Race"}')`;
    source = await ingest(observer, userId, { provider });
    await first`begin`;
    firstActive = true;
    assertEquals(
      (await first`select * from public.claim_external_event_source_asset(${
        String(source.submission_id)
      })`)[0].outcome,
      "claimed",
    );
    for (
      const query of [
        `select id from public.content_submissions where id=${
          Number(source.submission_id)
        } for update nowait`,
        `select id from public.external_event_records where id=${
          Number(source.record_id)
        } for update nowait`,
      ]
    ) {
      const error = await assertRejects(() => observer.unsafe(query));
      assertEquals((error as unknown as { code: string }).code, "55P03");
    }
    await second`begin`;
    secondActive = true;
    await second`set local statement_timeout='10s'`;
    const [{ pid }] = await second`select pg_backend_pid() as pid`;
    claiming = Promise.resolve(
      second`select * from public.claim_external_event_source_asset(${
        String(source.submission_id)
      })`,
    );
    await waitForAssetLock(observer, pid);
    await first`commit`;
    firstActive = false;
    assertEquals((await claiming)[0].outcome, "already_claimed");
    await second`commit`;
    secondActive = false;
    assert(
      (await observer`select source_asset_import_claimed_at from public.content_submissions where id=${
        String(source.submission_id)
      }`)[0].source_asset_import_claimed_at !== null,
    );
  } finally {
    if (firstActive) await first`rollback`;
    if (claiming) await claiming.catch(() => {});
    if (secondActive) await second`rollback`;
    if (source) {
      await observer`delete from public.content_submissions where external_event_record_id=${
        String(source.record_id)
      }`;
      await observer`delete from public.external_event_records where id=${
        String(source.record_id)
      }`;
    }
    await observer`delete from auth.users where id=${userId}`;
    await Promise.all([observer.end(), first.end(), second.end()]);
  }
});

const imageUrl = "https://eventimolise.it/wp-content/uploads/fixture.png";
const cloudinaryFixture = {
  cloudName: "fixture",
  apiKey: "dummy",
  apiSecret: "dummy",
};
const uploadedFixture = {
  url: "https://res.cloudinary.com/fixture/image/upload/v1/source.webp",
  width: 100,
  height: 100,
  mimeType: "image/webp",
  publicId: "fixture/source",
};
async function committedAssetFixture(
  run: (
    sql: Sql,
    client: SupabaseClient<Database>,
    userId: string,
    source: Source,
    eventIds: string[],
    cityIds: string[],
  ) => Promise<void>,
) {
  const sql = connect(),
    userId = crypto.randomUUID(),
    eventIds: string[] = [],
    cityIds: string[] = [];
  let source: Source | undefined;
  try {
    await sql`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'image@example.test','{"display_name":"Image"}')`;
    source = await ingest(sql, userId, { provider });
    await run(sql, assetClient(), userId, source, eventIds, cityIds);
  } finally {
    if (source) {
      await sql`delete from public.external_event_image_uploads where content_submission_id in (select id from public.content_submissions where external_event_record_id=${
        String(source.record_id)
      })`;
      await sql`delete from public.submissions_assets where content_submission_id in (select id from public.content_submissions where external_event_record_id=${
        String(source.record_id)
      })`;
      await sql`delete from public.content_submissions where external_event_record_id=${
        String(source.record_id)
      }`;
      await sql`delete from public.external_event_records where id=${
        String(source.record_id)
      }`;
    }
    for (const id of eventIds) {
      await sql`delete from public.events where id=${id}`;
    }
    for (const id of cityIds) {
      await sql`delete from public.cities where id=${id}`;
    }
    await sql`delete from auth.users where id=${userId}`;
    await sql.end();
  }
}
function assetParams(source: Source) {
  return {
    event: { imageUrl },
    observation: {
      submission_id: source.submission_id === null
        ? null
        : Number(source.submission_id),
      created: false,
    },
    cloudinary: cloudinaryFixture,
  };
}
for (const promote of [false, true]) {
  Deno.test(
    `committed association survives lost response${
      promote ? " after real Event promotion" : ""
    }`,
    () =>
      committedAssetFixture(
        async (sql, _client, userId, source, eventIds, cityIds) => {
          const destroyed: string[] = [];
          let associationRequests = 0, committedBeforeFailure = false;
          let associatedId: string | undefined, promotedId: string | undefined;
          if (promote) {
            const cityName = `asset-response-loss-${crypto.randomUUID()}`;
            const [city] =
              await sql`insert into public.cities(name) values (${cityName}) returning id`;
            cityIds.push(String(city.id));
            await sql`update public.content_submissions set city=${cityName},category='experience',latitude=41,longitude=14 where id=${
              String(source.submission_id)
            }`;
          }
          const transport = assetClient(async (input, init) => {
            const url = new URL(
              input instanceof Request ? input.url : String(input),
            );
            assert(["localhost", "127.0.0.1"].includes(url.hostname));
            const response = await fetch(input, init);
            if (url.pathname !== "/rest/v1/rpc/add_submission_assets") {
              return response;
            }
            associationRequests++;
            assertEquals(response.status, 200);
            const reply = await response.json();
            assertEquals(reply.length, 1);
            assertEquals(reply[0].outcome, "created");
            // This SQL connection is separate from PostgREST's transaction.
            const [asset] =
              await sql`select id,url,width,height from public.submissions_assets where content_submission_id=${
                String(source.submission_id)
              }`;
            assert(asset);
            associatedId = String(asset.id);
            assertEquals(Number(asset.id), reply[0].id);
            assertEquals(asset.url, uploadedFixture.url);
            assertEquals(asset.width, uploadedFixture.width);
            assertEquals(asset.height, uploadedFixture.height);
            if (promote) {
              const [promotion] =
                await sql`select * from public.promote_content_submission(${
                  String(source.submission_id)
                },'event',${userId})`;
              assertEquals(promotion.outcome, "created");
              assertEquals(promotion.target_type, "event");
              assert(promotion.entity_id !== null);
              promotedId = String(promotion.entity_id);
              eventIds.push(promotedId);
              const [media] =
                await sql`select url,width,height from public.media where event_id=${promotedId}`;
              assertEquals(media, {
                url: uploadedFixture.url,
                width: uploadedFixture.width,
                height: uploadedFixture.height,
              });
            }
            committedBeforeFailure = true;
            throw new TypeError(
              "Injected response loss after committed association",
            );
          });
          const error = await assertRejects(() =>
            importSourceAssetIfEligible(transport, assetParams(source), {
              uploadRemoteImage: () => Promise.resolve(uploadedFixture),
              destroyCloudinaryImage: ({ publicId }) => {
                destroyed.push(publicId);
                return Promise.resolve();
              },
            })
          );
          assertEquals(
            (error as Error & { phase: string }).phase,
            "association",
          );
          assertEquals(
            (error as Error & { outcome: string }).outcome,
            "unknown",
          );
          assertEquals(committedBeforeFailure, true);
          assertEquals(associationRequests, 1);
          assertEquals(destroyed, []);
          const [asset] =
            await sql`select id,url from public.submissions_assets where content_submission_id=${
              String(source.submission_id)
            }`;
          assertEquals(asset, { id: associatedId, url: uploadedFixture.url });
          const [submission] =
            await sql`select source_asset_import_claimed_at,status,promoted_event_id from public.content_submissions where id=${
              String(source.submission_id)
            }`;
          assert(submission.source_asset_import_claimed_at !== null);
          assertEquals(submission.status, promote ? "accepted" : "pending");
          assertEquals(submission.promoted_event_id, promotedId ?? null);
          if (promotedId) {
            const [media] =
              await sql`select url from public.media where event_id=${promotedId}`;
            assertEquals(media, { url: uploadedFixture.url });
          }
        },
      ),
  );
}
Deno.test("lost real finalization rejection remains unknown and retains uploaded object", () =>
  committedAssetFixture(async (sql, _client, userId, source) => {
    const destroyed: string[] = [];
    let associationRequests = 0, rejectionVerified = false;
    const transport = assetClient(async (input, init) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      assert(["localhost", "127.0.0.1"].includes(url.hostname));
      const response = await fetch(input, init);
      if (url.pathname !== "/rest/v1/rpc/add_submission_assets") {
        return response;
      }
      associationRequests++;
      assertEquals(response.status, 200);
      assertEquals(await response.json(), [{
        outcome: "not_pending",
        id: null,
        url: null,
        width: null,
        height: null,
      }]);
      assertEquals(
        (await sql`select count(*)::int as count from public.submissions_assets where content_submission_id=${
          String(source.submission_id)
        }`)[0].count,
        0,
      );
      rejectionVerified = true;
      throw new TypeError(
        "Injected response loss after confirmed database rejection",
      );
    });
    const error = await assertRejects(() =>
      importSourceAssetIfEligible(transport, assetParams(source), {
        uploadRemoteImage: async () => {
          await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${source.submission_id}`;
          return uploadedFixture;
        },
        destroyCloudinaryImage: ({ publicId }) => {
          destroyed.push(publicId);
          return Promise.resolve();
        },
      })
    );
    assertEquals((error as Error & { phase: string }).phase, "association");
    assertEquals((error as Error & { outcome: string }).outcome, "unknown");
    assertEquals(rejectionVerified, true);
    assertEquals(associationRequests, 1);
    assertEquals(destroyed, []);
    const [submission] =
      await sql`select source_asset_import_claimed_at,status from public.content_submissions where id=${
        String(source.submission_id)
      }`;
    assert(submission.source_asset_import_claimed_at !== null);
    assertEquals(submission.status, "rejected");
  }));
Deno.test("existing unclaimed pending can import its first image after an earlier image-free observation", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    let uploads = 0, destroyed = 0;
    const dependencies = {
      uploadRemoteImage: () => {
        uploads++;
        return Promise.resolve(uploadedFixture);
      },
      destroyCloudinaryImage: () => {
        destroyed++;
        return Promise.resolve();
      },
    };
    assertEquals(
      await importSourceAssetIfEligible(client, {
        ...assetParams(source),
        event: { imageUrl: null },
      }, dependencies),
      "skipped",
    );
    assertEquals(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${
        String(source.submission_id)
      }`)[0].source_asset_import_claimed_at,
      null,
    );
    const repeated = await reobserveAssetSource(sql, userId, source);
    assertEquals(repeated.created, false);
    assertEquals(
      Number(repeated.submission_id),
      Number(source.submission_id),
    );
    assertEquals(
      await importSourceAssetIfEligible(
        client,
        assetParams(repeated),
        dependencies,
      ),
      "uploaded",
    );
    assertEquals(uploads, 1);
    assertEquals(destroyed, 0);
    const [asset] =
      await sql`select url from public.submissions_assets where content_submission_id=${
        String(source.submission_id)
      }`;
    assertEquals(asset, { url: uploadedFixture.url });
    assert(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${
        String(source.submission_id)
      }`)[0].source_asset_import_claimed_at !== null,
    );
  }));
Deno.test("M7 failed automatic upload consumes real committed claim and later observation never retries", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    let uploads = 0;
    const uploadError = new Error("Source permanently unavailable");
    const dependencies = {
      uploadRemoteImage: () => {
        uploads++;
        return Promise.reject(uploadError);
      },
      destroyCloudinaryImage: () => Promise.resolve(),
    };
    const error = await assertRejects(
      () =>
        importSourceAssetIfEligible(client, assetParams(source), dependencies),
      Error,
      "Cloudinary upload failed",
    );
    assertEquals(error.cause, uploadError);
    const [claim] =
      await sql`select source_asset_import_claimed_at::text as value from public.content_submissions where id=${
        String(source.submission_id)
      }`;
    assert(claim.value !== null);
    assertEquals(
      await importSourceAssetIfEligible(
        client,
        assetParams(await reobserveAssetSource(sql, userId, source)),
        dependencies,
      ),
      "skipped",
    );
    assertEquals(uploads, 1);
    assertEquals(
      (await sql`select source_asset_import_claimed_at::text as value from public.content_submissions where id=${
        String(source.submission_id)
      }`)[0],
      claim,
    );
  }));
Deno.test("M7 finalization after source upload claim cleans orphan and keeps irreversible budget", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    const destroyed: string[] = [];
    await assertRejects(
      () =>
        importSourceAssetIfEligible(client, assetParams(source), {
          uploadRemoteImage: async () => {
            await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${source.submission_id}`;
            return uploadedFixture;
          },
          destroyCloudinaryImage: ({ publicId }) => {
            destroyed.push(publicId);
            return Promise.resolve();
          },
        }),
      Error,
      "not_pending",
    );
    assertEquals(
      destroyed,
      (await sql`select public_id from public.external_event_image_uploads where state='destroyed' and content_submission_id=${
        String(source.submission_id)
      }`).map((row) => row.public_id),
    );
    assertEquals(destroyed.length, 1);
    const [row] =
      await sql`select source_asset_import_claimed_at,status from public.content_submissions where id=${
        String(source.submission_id)
      }`;
    assert(row.source_asset_import_claimed_at !== null);
    assertEquals(row.status, "rejected");
    assertEquals(
      (await sql`select count(*)::int as count from public.submissions_assets where content_submission_id=${
        String(source.submission_id)
      }`)[0].count,
      0,
    );
  }));

const imageWarning =
  "Warning: image import failed; inspect current assets before adding an image manually";
type Decision = "rejected" | "accepted";
async function finalize({ sql, userId }: Fixture, id: string, to: Decision) {
  if (to === "accepted") {
    const [promotion] =
      await sql`select outcome from public.promote_content_submission(${id},'event',${userId})`;
    assertEquals(promotion.outcome, "created");
  } else {
    await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${id}`;
  }
}
/**
 * The whole image step of a run, for a submission whose image fails and for the
 * next one, whose image must arrive all the same. `afterNoteRead` runs between
 * the read and the write of the failure note.
 */
async function importFailingAsset(
  { sql, userId, provider, city }: Fixture,
  steps: {
    upload: (id: string) => Promise<typeof uploadedFixture>;
    afterNoteRead?: (id: string) => Promise<unknown>;
  },
) {
  const sources = [
    await ingest(sql, userId, { provider, city }),
    await ingest(sql, userId, { provider, city }),
  ];
  const [id, nextId] = sources.map((source) => String(source.submission_id));
  await sql`update public.content_submissions set category='experience',latitude=41,longitude=14 where id=${id}`;
  const client = assetClient(async (input, init) => {
    const response = await fetch(input, init);
    if (
      init?.method === "GET" &&
      new URL(String(input)).pathname === "/rest/v1/content_submissions"
    ) await steps.afterNoteRead?.(id);
    return response;
  });
  const destroyed: string[] = [];
  let uploads = 0;
  const report = await importObservedAssets(
    client,
    sources.map((source, index) => ({
      event: {
        provider: "eventimolise" as const,
        externalId: source.external_id,
        occurrenceKey: null,
        allDay: false,
        sourceId: index + 1,
        sourceUrl: "https://eventimolise.it/event",
        name: "Concerto",
        city,
        startDate: "2026-10-02T10:00:00Z",
        endDate: null,
        internalNotes: "",
        imageUrl,
      },
      observation: {
        submission_id: Number(source.submission_id),
        created: false,
      },
    })),
    cloudinaryFixture,
    {
      uploadRemoteImage: () =>
        uploads++ === 0 ? steps.upload(id) : Promise.resolve(uploadedFixture),
      destroyCloudinaryImage: ({ publicId }) => {
        destroyed.push(publicId);
        return Promise.resolve();
      },
    },
  );
  const [submission] =
    await sql`select status, internal_notes, source_asset_import_claimed_at is not null as claimed,
      (select count(*)::int from public.submissions_assets where content_submission_id=s.id) as assets
    from public.content_submissions s where id=${id}`;
  const [image] =
    await sql`select public_id, state from public.external_event_image_uploads where content_submission_id=${id}`;
  // The failure of the first image never stops the next one.
  assertEquals([report.assets_uploaded, report.assets_failed], [1, 1]);
  assertEquals(
    (await sql`select count(*)::int as count from public.submissions_assets where content_submission_id=${nextId}`)[
      0
    ].count,
    1,
  );
  return { report, submission: { ...submission }, image, destroyed };
}

for (const decision of ["rejected", "accepted"] as const) {
  Deno.test(`a submission ${decision} during its image upload gets no failure note`, () =>
    committed(async (fixture) => {
      const { report, submission, image, destroyed } = await importFailingAsset(
        fixture,
        {
          upload: async (id) => {
            await finalize(fixture, id, decision);
            return uploadedFixture;
          },
        },
      );
      assertEquals(submission, {
        status: decision,
        internal_notes: "Imported fixture",
        claimed: true,
        assets: 0,
      });
      assertEquals(destroyed, [image.public_id]);
      assertEquals(image.state, "destroyed");
      const [error] = report.errors;
      assertEquals(
        [error.phase, error.outcome, error.cleanup, error.note, error.message],
        [
          "association",
          "rejected",
          "confirmed",
          "unconfirmed",
          "Asset association rejected: not_pending",
        ],
      );
    }));
}

for (
  const between of ["nothing", "another note", "rejected", "accepted"] as const
) {
  Deno.test(`a failure note after a failed upload, with ${between} between its read and its write`, () =>
    committed(async (fixture) => {
      const { report, submission, image, destroyed } = await importFailingAsset(
        fixture,
        {
          upload: () => Promise.reject(new Error("Source unavailable")),
          afterNoteRead: async (id) => {
            if (between === "another note") {
              await fixture
                .sql`update public.content_submissions set internal_notes='Written by the operator' where id=${id}`;
            } else if (between !== "nothing") {
              await finalize(fixture, id, between);
            }
          },
        },
      );
      const final = between === "rejected" || between === "accepted";
      assertEquals(submission, {
        status: final ? between : "pending",
        internal_notes: between === "nothing"
          ? `Imported fixture\n${imageWarning}`
          : between === "another note"
          ? "Written by the operator"
          : "Imported fixture",
        claimed: true,
        assets: 0,
      });
      // Without an answer the image may exist, so a later run looks for it.
      assertEquals([destroyed, image.state], [[], "started"]);
      const [error] = report.errors;
      assertEquals(
        [error.phase, error.outcome, error.note, error.message],
        [
          "upload",
          "failed",
          between === "nothing" ? "confirmed" : "unconfirmed",
          "Cloudinary upload failed",
        ],
      );
    }));
}

async function reobserveAssetSource(
  sql: Sql,
  userId: string,
  source: Source,
) {
  return await ingest(sql, userId, {
    provider,
    externalId: source.external_id,
    name: "Changed by the source",
  });
}
Deno.test("M7 overlapping Edge runs upload once; successful moderator removal is permanent across ingest", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    let uploads = 0;
    const dependencies = {
      uploadRemoteImage: () => {
        uploads++;
        return Promise.resolve(uploadedFixture);
      },
      destroyCloudinaryImage: () => Promise.resolve(),
    };
    const results = await Promise.all([
      importSourceAssetIfEligible(client, assetParams(source), dependencies),
      importSourceAssetIfEligible(client, assetParams(source), dependencies),
    ]);
    assertEquals([...results].sort(), ["skipped", "uploaded"]);
    assertEquals(uploads, 1);
    const [asset] =
      await sql`select id from public.submissions_assets where content_submission_id=${
        String(source.submission_id)
      }`;
    assert(asset);
    assertEquals(
      (await client.rpc("delete_submission_asset", {
        p_submission_id: Number(source.submission_id),
        p_asset_id: Number(asset.id),
      })).data,
      "deleted",
    );
    const repeated = await reobserveAssetSource(sql, userId, source);
    assertEquals(repeated.created, false);
    assertEquals(
      Number(repeated.submission_id),
      Number(source.submission_id),
    );
    assertEquals(
      await importSourceAssetIfEligible(
        client,
        assetParams(repeated),
        dependencies,
      ),
      "skipped",
    );
    assertEquals(uploads, 1);
    assertEquals(
      (await sql`select count(*)::int as count from public.submissions_assets where content_submission_id=${
        String(source.submission_id)
      }`)[0].count,
      0,
    );
  }));
Deno.test("M7 conservative migrated legacy budget blocks fresh import despite zero assets", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    // Migration-time suppression of a failed/unverifiable prior attempt, never a
    // fabricated historical upload timestamp. M8 owns audited classification.
    await sql`update public.content_submissions set source_asset_import_claimed_at=clock_timestamp() where id=${
      String(source.submission_id)
    }`;
    const [before] =
      await sql`select source_asset_import_claimed_at::text as value from public.content_submissions where id=${
        String(source.submission_id)
      }`;
    const repeated = await reobserveAssetSource(sql, userId, source);
    let uploads = 0;
    assertEquals(
      await importSourceAssetIfEligible(client, assetParams(repeated), {
        uploadRemoteImage: () => {
          uploads++;
          return Promise.resolve(uploadedFixture);
        },
        destroyCloudinaryImage: () => Promise.resolve(),
      }),
      "skipped",
    );
    assertEquals(uploads, 0);
    assertEquals(
      (await sql`select source_asset_import_claimed_at::text as value from public.content_submissions where id=${
        String(source.submission_id)
      }`)[0],
      before,
    );
  }));
Deno.test("a rejected or published event never gets its image from a later observation", () =>
  committedAssetFixture(async (sql, client, userId, source, eventIds) => {
    const observeAgain = async () => {
      const repeated = await reobserveAssetSource(sql, userId, source);
      assertEquals(repeated.created, false);
      assertEquals(repeated.submission_id, null);
      assertEquals(
        await importSourceAssetIfEligible(client, assetParams(repeated), {
          uploadRemoteImage: () =>
            Promise.reject(new Error("A handled event must never upload")),
          destroyCloudinaryImage: () => Promise.resolve(),
        }),
        "skipped",
      );
      assertEquals(
        (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${source.submission_id}`)[
          0
        ].source_asset_import_claimed_at,
        null,
      );
    };
    await sql`update public.content_submissions set status='rejected',handled_by=${userId} where id=${source.submission_id}`;
    await observeAgain();
    const [event] =
      await sql`insert into public.events(name,start_date,latitude,longitude) values ('Published','2026-10-02',41,14) returning id`;
    eventIds.push(String(event.id));
    await sql`update public.content_submissions set status='accepted',promoted_event_id=${event.id} where id=${source.submission_id}`;
    await observeAgain();
  }));
Deno.test("M7 existing-asset writer serializes with claim and denies fresh budget after commit", () =>
  committedAssetFixture(async (sql, _client, _userId, source) => {
    const writer = connect(),
      claimer = connect();
    let writerActive = false,
      claimerActive = false,
      claiming: Promise<RowList<Row[]>> | undefined;
    try {
      await writer`begin`;
      writerActive = true;
      await writer`select * from public.add_submission_assets(${
        String(source.submission_id)
      },'[ {"url":"https://res.cloudinary.com/test/image/upload/v1/moderator.png","width":100,"height":100,"mime_type":"image/png","duration_seconds":null} ]')`;
      await claimer`begin`;
      claimerActive = true;
      await claimer`set local statement_timeout='10s'`;
      const [{ pid }] = await claimer`select pg_backend_pid() as pid`;
      claiming = Promise.resolve(
        claimer`select * from public.claim_external_event_source_asset(${
          String(source.submission_id)
        })`,
      );
      await waitForAssetLock(sql, pid);
      await writer`commit`;
      writerActive = false;
      assertEquals((await claiming)[0].outcome, "assets_present");
      await claimer`commit`;
      claimerActive = false;
      assertEquals(
        (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${
          String(source.submission_id)
        }`)[0].source_asset_import_claimed_at,
        null,
      );
    } finally {
      if (writerActive) await writer`rollback`;
      if (claiming) await claiming.catch(() => {});
      if (claimerActive) await claimer`rollback`;
      await Promise.all([writer.end(), claimer.end()]);
    }
  }));

Deno.test("a claim and the record of its image commit together, once", () =>
  fixture(async (sql, _userId, source) => {
    const id = String(source.submission_id);
    const records = () =>
      sql`select public_id, state from public.external_event_image_uploads where content_submission_id=${id}`;
    await sql`set local role service_role`;
    await sql`savepoint claim`;
    await sql`select * from public.claim_external_event_source_asset(${id})`;
    await sql`rollback to savepoint claim`;
    assertEquals([...await records()], []);

    const [claim] =
      await sql`select * from public.claim_external_event_source_asset(${id})`;
    assertEquals(claim.outcome, "claimed");
    assertEquals([...await records()].map((row) => ({ ...row })), [
      { public_id: claim.public_id, state: "started" },
    ]);
    const [again] =
      await sql`select * from public.claim_external_event_source_asset(${id})`;
    assertEquals({ ...again }, { outcome: "already_claimed", public_id: null });
    assertEquals((await records()).length, 1);
  }));

Deno.test("only images without a reference are recovered, and an uncertain one after a day", () =>
  fixture(async (sql, _userId, source, eventId) => {
    const id = String(source.submission_id);
    const image = async (state: string, hours: number) => {
      const [row] =
        await sql`insert into public.external_event_image_uploads(state,claimed_at) values (${state},now()-make_interval(hours=>${hours})) returning public_id`;
      return String(row.public_id);
    };
    const url = (name: string) =>
      `https://res.cloudinary.com/test/image/upload/v1/${name}.webp`;
    const refused = await image("refused", 0);
    const recent = await image("started", 23);
    const lost = await image("started", 25);
    const associated = await image("started", 25);
    const published = await image("started", 25);
    const settled = await image("associated", 99);
    const destroyed = await image("destroyed", 99);
    await sql`insert into public.submissions_assets(content_submission_id,url,width,height) values (${id},${
      url(associated)
    },1,1)`;
    await sql`insert into public.media(event_id,url,width,height) values (${eventId},${
      url(published.toUpperCase())
    },1,1)`;
    await sql`set local role service_role`;
    const all = [
      refused,
      recent,
      lost,
      associated,
      published,
      settled,
      destroyed,
    ];
    const recoverable = async (limit = 1000) =>
      (await sql`select public_id from public.recoverable_external_event_images(${limit})`)
        .map((row) => row.public_id).filter((name) => all.includes(name))
        .sort();
    assertEquals(await recoverable(), [refused, lost].sort());
    const states =
      await sql`select public_id,state from public.external_event_image_uploads where public_id in ${
        sql(all)
      }`;
    const state = (name: string) =>
      states.find((row) => row.public_id === name)!.state;
    assertEquals(all.map(state), [
      "refused",
      "started",
      "started",
      "associated",
      "associated",
      "associated",
      "destroyed",
    ]);
    // Asking changes nothing else, so an interrupted recovery is repeated.
    assertEquals(await recoverable(), [refused, lost].sort());
    assertEquals(
      (await sql`select * from public.recoverable_external_event_images(1)`)
        .length,
      1,
    );
  }));

Deno.test("a refused import whose destroy fails is found in the database and destroyed later", () =>
  committedAssetFixture(async (sql, client, _userId, source) => {
    let uploadedId = "";
    const error = await assertRejects(() =>
      importSourceAssetIfEligible(client, assetParams(source), {
        uploadRemoteImage: ({ publicId }) => {
          uploadedId = publicId;
          return Promise.resolve({
            ...uploadedFixture,
            publicId,
            mimeType: "image/gif",
          });
        },
        destroyCloudinaryImage: () =>
          Promise.reject(new Error("not confirmed")),
      })
    );
    assertEquals((error as Error & { cleanup: string }).cleanup, "unconfirmed");
    const state = async () =>
      (await sql`select state from public.external_event_image_uploads where public_id=${uploadedId}`)[
        0
      ].state;
    assertEquals(await state(), "refused");
    const attempted: string[] = [];
    await recoverImportedImages(client, (publicId) => {
      attempted.push(publicId);
      return Promise.resolve("ok");
    });
    assertEquals(attempted.includes(uploadedId), true);
    assertEquals(await state(), "destroyed");
  }));
