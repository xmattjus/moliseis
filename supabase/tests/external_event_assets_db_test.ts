import {
  createClient,
  type SupabaseClient,
} from "npm:@supabase/supabase-js@2.112.3";
import type { Database } from "../functions/_shared/database.types.ts";
import {
  importSourceAssetIfEligible,
  recoverImportedImages,
} from "../functions/import-external-events/index.ts";
import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import postgres, { type Sql } from "npm:postgres@3.4.5";
import {
  canonicalizeExternalEvent,
  hashNormalizedExternalEvent,
} from "../functions/_shared/external_event_normalization.ts";
const databaseUrl = Deno.env.get("SUPABASE_DB_URL") ?? "";
assert(["localhost", "127.0.0.1"].includes(new URL(databaseUrl).hostname));
const normalized = canonicalizeExternalEvent({
  name: "Asset fixture",
  city: "City",
  description: null,
  description_delta: null,
  category: "experience",
  latitude: 41,
  longitude: 14,
  all_day: false,
  start_date: "2026-10-02T10:00:00.123456Z",
  end_date: null,
});
async function fixture(
  run: (
    sql: Sql,
    userId: string,
    source: Record<string, unknown>,
    eventId: string,
  ) => Promise<void>,
) {
  const sql = postgres(databaseUrl, { max: 1, onnotice: () => {} });
  const userId = crypto.randomUUID();
  await sql`begin`;
  try {
    await sql`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'assets@example.test','{"display_name":"Assets"}')`;
    const [source] =
      await sql`select * from public.ingest_external_event('assets',${crypto.randomUUID()},null,null,${
        sql.json(normalized)
      },1,${await hashNormalizedExternalEvent(normalized)},'{}',1,${userId})`;
    const [event] =
      await sql`insert into public.events(name,start_date,latitude,longitude) values ('Existing Event','2026-10-02',41,14) returning id`;
    await run(sql, userId, source, String(event.id));
  } finally {
    await sql`rollback`;
    await sql.end();
  }
}

Deno.test("moderation never queues a status notification request", () =>
  fixture(async (sql, userId, source, eventId) => {
    // Any request queued by this transaction counts, whatever its body.
    const queued = async () =>
      (await sql`select count(*)::int as count from net.http_request_queue`)[0]
        .count;
    const initial = await queued();
    await sql`select * from public.link_content_submission_to_event(${
      String(source.pending_submission_id)
    },${eventId},${userId})`;
    const [second] =
      await sql`select * from public.ingest_external_event('assets',${crypto.randomUUID()},null,null,${
        sql.json(normalized)
      },1,${await hashNormalizedExternalEvent(normalized)},'{}',1,${userId})`;
    await sql`select * from public.reject_external_event_submission(${
      String(second.pending_submission_id)
    },${userId})`;
    const humans =
      await sql`insert into public.content_submissions(user_id,city,name,start_date)
      select ${userId},'City','Human Event','2026-10-02' from generate_series(1,3) returning id`;
    await sql`select * from public.link_content_submission_to_event(${
      humans[0].id
    },${eventId},${userId})`;
    await sql`update public.content_submissions set status='accepted' where id=${
      humans[1].id
    }`;
    await sql`update public.content_submissions set status='rejected' where id=${
      humans[2].id
    }`;
    assertEquals(
      (await sql`select status from public.content_submissions where id in ${
        sql(humans.map((h) => h.id))
      } order by id`).map((r) => r.status),
      ["accepted", "accepted", "rejected"],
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
    const id = String(source.pending_submission_id);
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
    await sql`select * from public.reject_external_event_submission(${id},${userId})`;
    assertEquals(
      (await sql`select * from public.claim_external_event_source_asset(${id})`)[
        0
      ].outcome,
      "not_pending",
    );
  }));

async function waitForAssetLock(sql: Sql, pid: number) {
  const until = Date.now() + 5000;
  while (Date.now() < until) {
    if (
      (await sql`select wait_event_type from pg_stat_activity where pid=${pid}`)[
        0
      ]?.wait_event_type === "Lock"
    ) return;
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  throw new Error("Expected real asset-claim lock overlap");
}
Deno.test("M7 overlapping claims have exactly one winner with submission→record locks", async () => {
  const observer = postgres(databaseUrl, { max: 1, onnotice: () => {} }),
    first = postgres(databaseUrl, { max: 1, onnotice: () => {} }),
    second = postgres(databaseUrl, { max: 1, onnotice: () => {} });
  const userId = crypto.randomUUID();
  let source: Record<string, unknown> | undefined,
    firstActive = false,
    secondActive = false;
  let claiming: Promise<postgres.RowList<postgres.Row[]>> | undefined;
  try {
    await observer`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'race@example.test','{"display_name":"Race"}')`;
    [source] =
      await observer`select * from public.ingest_external_event('assets',${crypto.randomUUID()},null,null,${
        observer.json(normalized)
      },1,${await hashNormalizedExternalEvent(normalized)},'{}',1,${userId})`;
    assert(source);
    await first`begin`;
    firstActive = true;
    assertEquals(
      (await first`select * from public.claim_external_event_source_asset(${
        String(source.pending_submission_id)
      })`)[0].outcome,
      "claimed",
    );
    for (
      const query of [
        `select id from public.content_submissions where id=${
          Number(source.pending_submission_id)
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
        String(source.pending_submission_id)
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
        String(source.pending_submission_id)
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
function assetClient(
  fetchImpl: typeof fetch = fetch,
): SupabaseClient<Database> {
  const url = Deno.env.get("API_URL")!;
  assert(["localhost", "127.0.0.1"].includes(new URL(url).hostname));
  return createClient<Database>(url, Deno.env.get("SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: fetchImpl },
  });
}
async function committedAssetFixture(
  run: (
    sql: Sql,
    client: SupabaseClient<Database>,
    userId: string,
    source: Record<string, unknown>,
    eventIds: string[],
    cityIds: string[],
  ) => Promise<void>,
) {
  const sql = postgres(databaseUrl, { max: 1, onnotice: () => {} }),
    userId = crypto.randomUUID(),
    eventIds: string[] = [],
    cityIds: string[] = [];
  let source: Record<string, unknown> | undefined;
  try {
    await sql`insert into auth.users(id,email,raw_user_meta_data) values (${userId},'image@example.test','{"display_name":"Image"}')`;
    [source] =
      await sql`select * from public.ingest_external_event('assets',${crypto.randomUUID()},null,null,${
        sql.json(normalized)
      },1,${await hashNormalizedExternalEvent(normalized)},'{}',1,${userId})`;
    assert(source);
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
function assetParams(source: Record<string, unknown>) {
  return {
    event: { imageUrl },
    observation: {
      record_id: Number(source.record_id),
      event_id: source.event_id === null ? null : Number(source.event_id),
      pending_submission_id: source.pending_submission_id === null
        ? null
        : Number(source.pending_submission_id),
      pending_created: false,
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
            await sql`update public.content_submissions set city=${cityName} where id=${
              String(source.pending_submission_id)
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
                String(source.pending_submission_id)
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
                  String(source.pending_submission_id)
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
              String(source.pending_submission_id)
            }`;
          assertEquals(asset, { id: associatedId, url: uploadedFixture.url });
          const [submission] =
            await sql`select source_asset_import_claimed_at,status,promoted_event_id from public.content_submissions where id=${
              String(source.pending_submission_id)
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
  committedAssetFixture(async (sql, _client, userId, source, eventIds) => {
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
          String(source.pending_submission_id)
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
          const [event] =
            await sql`insert into public.events(name,start_date,latitude,longitude) values ('Finalize before lost rejection','2026-10-02',41,14) returning id`;
          eventIds.push(String(event.id));
          const [linked] =
            await sql`select * from public.link_content_submission_to_event(${
              String(source.pending_submission_id)
            },${event.id},${userId})`;
          assertEquals(linked.outcome, "linked");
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
        String(source.pending_submission_id)
      }`;
    assert(submission.source_asset_import_claimed_at !== null);
    assertEquals(submission.status, "accepted");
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
        String(source.pending_submission_id)
      }`)[0].source_asset_import_claimed_at,
      null,
    );
    const repeated = await reobserveAssetSource(sql, userId, source);
    assertEquals(repeated.pending_created, false);
    assertEquals(
      Number(repeated.pending_submission_id),
      Number(source.pending_submission_id),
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
        String(source.pending_submission_id)
      }`;
    assertEquals(asset, { url: uploadedFixture.url });
    assert(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${
        String(source.pending_submission_id)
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
        String(source.pending_submission_id)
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
        String(source.pending_submission_id)
      }`)[0],
      claim,
    );
  }));
Deno.test("M7 finalization after source upload claim cleans orphan and keeps irreversible budget", () =>
  committedAssetFixture(async (sql, client, userId, source, eventIds) => {
    const destroyed: string[] = [];
    await assertRejects(
      () =>
        importSourceAssetIfEligible(client, assetParams(source), {
          uploadRemoteImage: async () => {
            const [event] =
              await sql`insert into public.events(name,start_date,latitude,longitude) values ('Finalize during image upload','2026-10-02',41,14) returning id`;
            eventIds.push(String(event.id));
            await sql`select * from public.link_content_submission_to_event(${
              String(source.pending_submission_id)
            },${event.id},${userId})`;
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
        String(source.pending_submission_id)
      }`).map((row) => row.public_id),
    );
    assertEquals(destroyed.length, 1);
    const [row] =
      await sql`select source_asset_import_claimed_at,status from public.content_submissions where id=${
        String(source.pending_submission_id)
      }`;
    assert(row.source_asset_import_claimed_at !== null);
    assertEquals(row.status, "accepted");
    assertEquals(
      (await sql`select count(*)::int as count from public.submissions_assets where content_submission_id=${
        String(source.pending_submission_id)
      }`)[0].count,
      0,
    );
  }));

async function reobserveAssetSource(
  sql: Sql,
  userId: string,
  source: Record<string, unknown>,
) {
  const [record] =
    await sql`select external_id from public.external_event_records where id=${
      String(source.record_id)
    }`;
  return (await sql`select * from public.ingest_external_event('assets',${record.external_id},null,null,${
    sql.json(normalized)
  },1,${await hashNormalizedExternalEvent(normalized)},'{}',1,${userId})`)[0];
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
        String(source.pending_submission_id)
      }`;
    assert(asset);
    assertEquals(
      (await client.rpc("delete_submission_asset", {
        p_submission_id: Number(source.pending_submission_id),
        p_asset_id: Number(asset.id),
      })).data,
      "deleted",
    );
    const repeated = await reobserveAssetSource(sql, userId, source);
    assertEquals(repeated.pending_created, false);
    assertEquals(
      Number(repeated.pending_submission_id),
      Number(source.pending_submission_id),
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
        String(source.pending_submission_id)
      }`)[0].count,
      0,
    );
  }));
Deno.test("M7 conservative migrated legacy budget blocks fresh import despite zero assets", () =>
  committedAssetFixture(async (sql, client, userId, source) => {
    // Migration-time suppression of a failed/unverifiable prior attempt, never a
    // fabricated historical upload timestamp. M8 owns audited classification.
    await sql`update public.content_submissions set source_asset_import_claimed_at=clock_timestamp() where id=${
      String(source.pending_submission_id)
    }`;
    const [before] =
      await sql`select source_asset_import_claimed_at::text as value from public.content_submissions where id=${
        String(source.pending_submission_id)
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
        String(source.pending_submission_id)
      }`)[0],
      before,
    );
  }));
Deno.test("M7 linked source observations never import images for update pending", () =>
  committedAssetFixture(async (sql, client, userId, source, eventIds) => {
    const [event] =
      await sql`insert into public.events(name,start_date,latitude,longitude) values ('Already linked image target','2026-10-02',41,14) returning id`;
    eventIds.push(String(event.id));
    await sql`select * from public.link_content_submission_to_event(${
      String(source.pending_submission_id)
    },${event.id},${userId})`;
    const [record] =
      await sql`select external_id from public.external_event_records where id=${
        String(source.record_id)
      }`;
    const changed = { ...normalized, name: "Provider source update" };
    const [update] =
      await sql`select * from public.ingest_external_event('assets',${record.external_id},null,null,${
        sql.json(changed)
      },1,${await hashNormalizedExternalEvent(changed)},'{}',1,${userId})`;
    assert(update.pending_submission_id !== null);
    assertEquals(Number(update.event_id), Number(event.id));
    assertEquals(
      await importSourceAssetIfEligible(client, assetParams(update), {
        uploadRemoteImage: () =>
          Promise.reject(new Error("Linked update must never upload")),
        destroyCloudinaryImage: () => Promise.resolve(),
      }),
      "skipped",
    );
    assertEquals(
      (await sql`select source_asset_import_claimed_at from public.content_submissions where id=${
        String(update.pending_submission_id)
      }`)[0].source_asset_import_claimed_at,
      null,
    );
  }));
Deno.test("M7 existing-asset writer serializes with claim and denies fresh budget after commit", () =>
  committedAssetFixture(async (sql, _client, _userId, source) => {
    const writer = postgres(databaseUrl, { max: 1, onnotice: () => {} }),
      claimer = postgres(databaseUrl, { max: 1, onnotice: () => {} });
    let writerActive = false,
      claimerActive = false,
      claiming: Promise<postgres.RowList<postgres.Row[]>> | undefined;
    try {
      await writer`begin`;
      writerActive = true;
      await writer`select * from public.add_submission_assets(${
        String(source.pending_submission_id)
      },'[ {"url":"https://res.cloudinary.com/test/image/upload/v1/moderator.png","width":100,"height":100,"mime_type":"image/png","duration_seconds":null} ]')`;
      await claimer`begin`;
      claimerActive = true;
      await claimer`set local statement_timeout='10s'`;
      const [{ pid }] = await claimer`select pg_backend_pid() as pid`;
      claiming = Promise.resolve(
        claimer`select * from public.claim_external_event_source_asset(${
          String(source.pending_submission_id)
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
          String(source.pending_submission_id)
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
    const id = String(source.pending_submission_id);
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
    const id = String(source.pending_submission_id);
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
