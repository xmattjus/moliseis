import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import type { Sql } from "npm:postgres@3.4.5";
import {
  ingestExternalEvent,
  ingestPreparedObservations,
} from "../functions/import-external-events/index.ts";
import type { PreparedExternalEvent } from "../functions/import-external-events/import_logic.ts";
import {
  adminApi,
  committed,
  connect,
  ingest,
  type Observation,
  rolledBack,
  serviceClient,
  type Source,
  waitForLock,
} from "./external_event_fixtures.ts";

const RPC =
  "public.ingest_external_event(text,text,text,text,text,text,boolean,timestamptz,timestamptz,text,uuid)";

/** Every column of a record and its submissions, versions included. */
async function snapshot(sql: Sql, recordId: string) {
  const [row] = await sql`select
    (select to_jsonb(record) from public.external_event_records as record where id = ${recordId}) as record,
    (select jsonb_agg(to_jsonb(submission) order by id) from public.content_submissions as submission
      where external_event_record_id = ${recordId}) as submissions`;
  return row;
}

function records(sql: Sql, provider: string) {
  return sql`select id from public.external_event_records where provider = ${provider}`;
}

Deno.test("the first valid observation creates the record and its pending submission", () =>
  rolledBack(async ({ sql, userId }) => {
    await sql`set local role service_role`;
    const source = await ingest(sql, userId, {
      endDate: "2026-10-02T12:00:00.654321Z",
    });
    assertEquals(source.created, true);
    const { record, submissions } = await snapshot(sql, source.record_id);
    assertEquals(record.source_url, "https://example.test/source");
    assertEquals(record.event_id, null);
    assertEquals(submissions.length, 1);
    const [submission] = submissions;
    assertEquals(String(submission.id), source.submission_id);
    assertEquals(String(submission.external_event_record_id), source.record_id);
    assertEquals(
      [
        submission.name,
        submission.city,
        submission.all_day,
        submission.internal_notes,
        submission.user_id,
        submission.status,
        submission.category,
      ],
      [
        "Concerto",
        "Campobasso",
        false,
        "Imported fixture",
        userId,
        "pending",
        "unknown",
      ],
    );
    assertEquals(
      [submission.start_date, submission.end_date],
      [
        "2026-10-02T10:00:00.123456+00:00",
        "2026-10-02T12:00:00.654321+00:00",
      ],
    );
    for (
      const empty of [
        "description",
        "description_delta",
        "latitude",
        "longitude",
        "address",
        "client_submission_id",
        "source_asset_import_claimed_at",
        "handled_at",
        "handled_by",
      ]
    ) assertEquals(submission[empty], null, empty);
  }));

const laterObservations: Array<[string, Partial<Observation>]> = [
  ["equal", {}],
  ["changed", {
    name: "New title",
    city: "Isernia",
    startDate: "2026-11-05T18:00:00Z",
    endDate: "2026-11-06T18:00:00Z",
    sourceUrl: "https://example.test/moved",
    internalNotes: "New notes",
  }],
  // Nothing of a known event is read again, so nothing of it can be refused.
  ["invalid", { startDate: null, name: "x".repeat(151) }],
];

for (const [kind, change] of laterObservations) {
  Deno.test(`a later ${kind} observation changes nothing in any state of the submission`, () =>
    rolledBack(async ({ sql, userId, city }) => {
      const observeAgain = async (source: Source, pending: boolean) => {
        const before = await snapshot(sql, source.record_id);
        const again = await ingest(sql, userId, {
          ...change,
          externalId: source.external_id,
        });
        assertEquals(again, {
          ...source,
          created: false,
          submission_id: pending ? source.submission_id : null,
        });
        assertEquals(await snapshot(sql, source.record_id), before);
      };

      const untouched = await ingest(sql, userId);
      await observeAgain(untouched, true);

      const edited = await ingest(sql, userId);
      await sql`update public.content_submissions set name = 'Moderator title', city = ${city},
        category = 'experience', latitude = 41, longitude = 14, start_date = '2027-01-01T10:00:00Z'
        where id = ${edited.submission_id}`;
      await observeAgain(edited, true);

      const rejected = await ingest(sql, userId);
      await sql`update public.content_submissions set status = 'rejected', handled_by = ${userId}
        where id = ${rejected.submission_id}`;
      await observeAgain(rejected, false);

      const [promotion] =
        await sql`select * from public.promote_content_submission(${edited.submission_id}, 'event', ${userId})`;
      assertEquals(promotion.outcome, "created");
      await observeAgain(edited, false);
      const published = () =>
        sql`select * from public.events where id = ${promotion.entity_id}`;
      for (const deletedAt of ["2026-12-01T00:00:00Z", null]) {
        await sql`update public.events set deleted_at = ${deletedAt} where id = ${promotion.entity_id}`;
        const before = [...await published()];
        await observeAgain(edited, false);
        assertEquals([...await published()], before);
      }
    }));
}

Deno.test("a record without a submission never gets one", () =>
  rolledBack(async ({ sql, userId, provider }) => {
    const [record] =
      await sql`insert into public.external_event_records(provider, external_id)
      values (${provider}, 'legacy') returning id`;
    const before = await snapshot(sql, record.id);
    const again = await ingest(sql, userId, { provider, externalId: "legacy" });
    assertEquals([again.submission_id, again.created], [null, false]);
    assertEquals(await snapshot(sql, record.id), before);
    assertEquals(before.submissions, null);
  }));

Deno.test("identity is provider, external id and occurrence, a missing occurrence included", () =>
  rolledBack(async ({ sql, userId, provider }) => {
    const externalId = crypto.randomUUID();
    const sources = [
      await ingest(sql, userId, { provider, externalId }),
      await ingest(sql, userId, { provider: `${provider}_2`, externalId }),
      await ingest(sql, userId, { provider, externalId, occurrenceKey: "2" }),
      await ingest(sql, userId, { provider, externalId: `${externalId}-2` }),
    ];
    assert(sources.every((source) => source.created));
    assertEquals(new Set(sources.map((s) => s.submission_id)).size, 4);
    assertEquals(
      (await ingest(sql, userId, { provider, externalId })).submission_id,
      sources[0].submission_id,
    );
    assertEquals(
      (await ingest(sql, userId, { provider, externalId, occurrenceKey: "2" }))
        .submission_id,
      sources[2].submission_id,
    );
  }));

Deno.test("an invalid first observation leaves nothing, and a later valid one is the first", () =>
  rolledBack(async ({ sql, userId, provider }) => {
    const cases: Array<[string, Partial<Observation>, string?]> = [
      ["22023", { startDate: null }],
      ["22023", {}, crypto.randomUUID()],
      ["22023", {}, "missing"],
      ["23514", {
        startDate: "2026-10-02T10:00:00.000002Z",
        endDate: "2026-10-02T10:00:00.000001Z",
      }],
      ["23514", { name: "x".repeat(151) }],
      ["23514", { city: "x".repeat(101) }],
      ["23514", { externalId: " " }],
      ["23514", { occurrenceKey: "" }],
      ["23514", { provider: "INVALID" }],
      ["22007", { startDate: "not a date" }],
      ["23502", { name: null as unknown as string }],
      ["23502", { allDay: null as unknown as boolean }],
    ];
    for (const [code, invalid, importer] of cases) {
      const externalId = crypto.randomUUID();
      const identity = { provider, externalId, ...invalid };
      await sql`savepoint invalid`;
      const error = await assertRejects(() =>
        ingest(
          sql,
          (importer === "missing" ? null : importer ?? userId) as string,
          identity,
        )
      );
      assertEquals(
        (error as { code: string }).code,
        code,
        JSON.stringify(invalid),
      );
      await sql`rollback to savepoint invalid`;
      assertEquals((await records(sql, identity.provider)).length, 0);
      const valid = await ingest(sql, userId, { provider, externalId });
      assertEquals(valid.created, true);
      await sql`rollback to savepoint invalid`;
    }
  }));

Deno.test("the importer account comes from the configuration at the first observation only", () =>
  rolledBack(async ({ sql, userId }) => {
    const nextUser = crypto.randomUUID();
    await sql`insert into auth.users(id) values (${nextUser})`;
    const first = await ingest(sql, userId);
    await ingest(sql, nextUser, { externalId: first.external_id });
    const second = await ingest(sql, nextUser);
    const owner = async (id: string | null) =>
      (await sql`select user_id from public.content_submissions where id = ${id}`)[
        0
      ].user_id;
    assertEquals(await owner(first.submission_id), userId);
    assertEquals(await owner(second.submission_id), nextUser);
  }));

Deno.test("only the service role can run the import and moderation functions", () =>
  rolledBack(async ({ sql, userId }) => {
    const source = await ingest(sql, userId);
    const calls: Array<[string, () => Promise<unknown>]> = [
      [RPC, () => ingest(sql, userId)],
      [
        "public.promote_content_submission(bigint,text,uuid)",
        () =>
          sql`select * from public.promote_content_submission(${source.submission_id}, 'event', ${userId})`,
      ],
      [
        "public.claim_external_event_source_asset(bigint)",
        () =>
          sql`select * from public.claim_external_event_source_asset(${source.submission_id})`,
      ],
    ];
    for (const [signature, call] of calls) {
      const allowed = async (role: string) =>
        (await sql`select has_function_privilege(${role}, ${signature}, 'EXECUTE') as allowed`)[
          0
        ].allowed;
      for (const role of ["anon", "authenticated"]) {
        assertEquals(await allowed(role), false, `${role} ${signature}`);
        await sql`savepoint denied`;
        await sql.unsafe(`set local role ${role}`);
        const error = await assertRejects(call);
        assertEquals((error as { code: string }).code, "42501");
        await sql`rollback to savepoint denied`;
      }
      assertEquals(await allowed("service_role"), true, signature);
    }
  }));

for (const winner of ["commits", "rolls back"] as const) {
  Deno.test(`a concurrent first observation waits, and the winner ${winner}`, () =>
    committed(async ({ sql, userId, provider }) => {
      const first = connect(), second = connect();
      const identity = { provider, externalId: crypto.randomUUID() };
      let following: Promise<Source> | undefined;
      try {
        await first`begin`;
        const won = await ingest(first, userId, identity);
        assertEquals(won.created, true);
        await second`set statement_timeout = '10s'`;
        const [{ pid }] = await second`select pg_backend_pid() as pid`;
        following = ingest(second, userId, { ...identity, name: "Follower" });
        await waitForLock(sql, pid);
        await first.unsafe(winner === "commits" ? "commit" : "rollback");
        const followed = await following;
        assertEquals(followed.created, winner === "rolls back");
        if (winner === "commits") {
          assertEquals(followed.submission_id, won.submission_id);
        }
        const rows =
          await sql`select name from public.content_submissions as submission
          join public.external_event_records as record on record.id = external_event_record_id
          where provider = ${provider}`;
        assertEquals([...rows], [{
          name: winner === "commits" ? "Concerto" : "Follower",
        }]);
        assertEquals((await records(sql, provider)).length, 1);
      } finally {
        await first.end();
        await following?.catch(() => {});
        await second.end();
      }
    }));
}

function prepared(
  provider: string,
  overrides: Partial<PreparedExternalEvent> = {},
): PreparedExternalEvent {
  return {
    provider: provider as "eventimolise",
    externalId: "1",
    occurrenceKey: null,
    sourceId: 1,
    sourceUrl: "https://example.test/source",
    name: "Concerto",
    city: "Campobasso",
    allDay: false,
    startDate: "2026-10-02T10:00:00.123456Z",
    endDate: null,
    imageUrl: null,
    internalNotes: "Imported fixture",
    ...overrides,
  };
}

Deno.test("the importer reports an event the database refuses and goes on with the others", () =>
  committed(async ({ sql, userId, provider }) => {
    const batch = await ingestPreparedObservations(
      serviceClient(),
      [
        prepared(provider, { externalId: "1" }),
        prepared(provider, {
          externalId: "2",
          sourceId: 2,
          endDate: "2026-10-01T10:00:00Z",
        }),
        prepared(provider, { externalId: "3", sourceId: 3 }),
      ],
      userId,
      10,
    );
    assertEquals(batch.created, 2);
    assertEquals(batch.errors.map((error) => error.sourceId), [2]);
    assertEquals(
      (await sql`select external_id from public.external_event_records
        where provider = ${provider} order by external_id`).map((row) =>
        row.external_id
      ),
      ["1", "3"],
    );
  }));

Deno.test("one event goes from the importer through the Admin to its publication, and stays as edited", () =>
  committed(async ({ sql, userId, provider, city }) => {
    const event = prepared(provider);
    const observe = () => ingestExternalEvent(serviceClient(), event, userId);
    const created = await observe();
    assertEquals(created.created, true);
    const submission_id = Number(created.submission_id);

    const admin = adminApi(userId);
    const shown = (await admin({ operation: "getById", submission_id })).body
      .submission;
    assertEquals(shown.name, "Concerto");
    assert(shown.external_event_record_id > 0);
    // The version the app sends back must keep its microseconds.
    const [{ exact }] =
      await sql`select ${shown.modified_at}::text::timestamptz = modified_at as exact
      from public.content_submissions where id = ${submission_id}`;
    assertEquals(exact, true);

    const update = {
      operation: "update",
      submission_id,
      expected_modified_at: shown.modified_at,
      input: {
        name: "Concerto in piazza",
        city,
        category: "experience",
        description: null,
        description_delta: null,
        all_day: false,
        start_calendar_date: null,
        end_calendar_date: null,
        start_date: shown.start_date,
        end_date: null,
        latitude: 41.5,
        longitude: 14.5,
      },
    };
    const withoutDate = await admin({
      ...update,
      input: { ...update.input, start_date: null },
    });
    assertEquals(
      [withoutDate.status, withoutDate.body.code],
      [422, "START_DATE_REQUIRED"],
    );
    const saved = await admin(update);
    assertEquals(saved.status, 200);
    const stale = await admin(update);
    assertEquals([stale.status, stale.body.code], [409, "SUBMISSION_CHANGED"]);
    assertEquals(await observe(), { submission_id, created: false });

    const place = await admin({
      operation: "promote",
      submission_id,
      target: "place",
    });
    assertEquals(
      [place.status, place.body.code],
      [422, "PROMOTION_PLACE_HAS_EVENT_DATES"],
    );
    const promoted = await admin({
      operation: "promote",
      submission_id,
      target: "event",
    });
    assertEquals(promoted.status, 200);
    const eventId = promoted.body.promotion.entity_id;
    assertEquals(await observe(), { submission_id: null, created: false });

    const [published] =
      await sql`select event.name, event.latitude, event.start_date = submission.start_date as same_start,
        record.event_id = event.id as linked, submission.name as submission_name, submission.status
      from public.events as event
      join public.content_submissions as submission on submission.promoted_event_id = event.id
      join public.external_event_records as record on record.id = submission.external_event_record_id
      where event.id = ${eventId}`;
    assertEquals(published, {
      name: "Concerto in piazza",
      latitude: 41.5,
      same_start: true,
      linked: true,
      submission_name: "Concerto in piazza",
      status: "accepted",
    });
  }));
