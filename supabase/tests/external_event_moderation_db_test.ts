import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import type { Sql } from "npm:postgres@3.4.5";
import {
  adminApi,
  committed,
  connect,
  type Fixture,
  ingest,
  rolledBack,
  type Source,
  waitForLock,
} from "./external_event_fixtures.ts";

/** An imported event that a moderator has made ready for publication. */
async function publishable(
  { sql, userId, provider, city }: Fixture,
): Promise<Source> {
  const source = await ingest(sql, userId, { provider, city });
  await sql`update public.content_submissions set category = 'experience', latitude = 41, longitude = 14
    where id = ${source.submission_id}`;
  return source;
}

const promote = (sql: Sql, source: Source, userId: string, target = "event") =>
  sql`select * from public.promote_content_submission(${source.submission_id}, ${target}, ${userId})`;
// The same guarded update as the Admin store.
const reject = (sql: Sql, source: Source, userId: string) =>
  sql`update public.content_submissions set status = 'rejected', handled_by = ${userId}
    where id = ${source.submission_id} and status = 'pending' returning id`;
const claim = (sql: Sql, source: Source) =>
  sql`select * from public.claim_external_event_source_asset(${source.submission_id})`;

async function state(sql: Sql, source: Source) {
  const [row] = await sql`select submission.status, submission.handled_by,
      submission.promoted_event_id, record.event_id, record.modified_at::text as record_version,
      (select count(*)::int from public.events as event
        where event.id in (submission.promoted_event_id, record.event_id)) as events
    from public.external_event_records as record
    join public.content_submissions as submission on submission.external_event_record_id = record.id
    where record.id = ${source.record_id}`;
  return row;
}

Deno.test("publishing an imported submission creates its Event and links the record", () =>
  rolledBack(async (fixture) => {
    const { sql, userId } = fixture;
    const source = await publishable(fixture);
    await sql`set local role service_role`;
    const [promotion] = await promote(sql, source, userId);
    assertEquals(
      [promotion.outcome, promotion.target_type],
      ["created", "event"],
    );
    const after = await state(sql, source);
    assertEquals(after.status, "accepted");
    assertEquals(after.handled_by, userId);
    assertEquals(after.promoted_event_id, promotion.entity_id);
    assertEquals(after.event_id, promotion.entity_id);
    assertEquals(after.events, 1);

    const [retry] = await promote(sql, source, userId);
    assertEquals(retry, { ...promotion, outcome: "already_promoted" });
    assertEquals(await state(sql, source), after);
  }));

Deno.test("a refused publication leaves the submission pending and the record unlinked", () =>
  rolledBack(async (fixture) => {
    const { sql, userId } = fixture;
    const source = await publishable(fixture);
    const before = await state(sql, source);
    for (
      const [target, change, outcome] of [
        ["place", "name = name", "place_has_event_dates"],
        ["event", "category = 'unknown'", "category_required"],
        [
          "event",
          "latitude = null, longitude = null",
          "coordinates_required",
        ],
        ["event", "city = 'No such city'", "city_not_found"],
        // The dates cannot be removed in the Admin; the function still refuses.
        ["event", "start_date = null", "start_date_required"],
        ["place", "start_date = null", "place_has_event_dates"],
      ]
    ) {
      await sql`savepoint refused`;
      await sql.unsafe(
        `update public.content_submissions set ${change} where id = ${source.submission_id}`,
      );
      const [refused] = await promote(sql, source, userId, target);
      assertEquals(refused, { outcome, target_type: null, entity_id: null });
      assertEquals(await state(sql, source), before);
      await sql`rollback to savepoint refused`;
    }
  }));

Deno.test("a record that is already linked stops the whole publication as an error", () =>
  committed(async (fixture) => {
    const { sql, userId } = fixture;
    const source = await publishable(fixture);
    const [other] =
      await sql`insert into public.events(name, start_date, latitude, longitude)
      values ('Other Event', now(), 41, 14) returning id`;
    try {
      await sql`insert into public.submissions_assets(content_submission_id, url, width, height)
        values (${source.submission_id}, ${`https://res.cloudinary.com/test/image/upload/v1/submissions/${crypto.randomUUID()}.webp`}, 1, 1)`;
      await sql`update public.external_event_records set event_id = ${other.id} where id = ${source.record_id}`;
      const before = await state(sql, source);
      const totals = async () =>
        (await sql`select (select count(*) from public.events) as events,
          (select count(*) from public.media) as media`)[0];
      const initial = await totals();
      const error = await assertRejects(() => promote(sql, source, userId));
      assertEquals((error as { code: string }).code, "55000");
      const answer = await adminApi(userId)({
        operation: "promote",
        submission_id: Number(source.submission_id),
        target: "event",
      });
      assertEquals([answer.status, answer.body.code], [500, "DATABASE_ERROR"]);
      assertEquals(await state(sql, source), before);
      assertEquals(before.status, "pending");
      assertEquals(await totals(), initial);
    } finally {
      await sql`update public.external_event_records set event_id = null where id = ${source.record_id}`;
      await sql`delete from public.events where id = ${other.id}`;
    }
  }));

Deno.test("the Admin rejects an imported submission as any other and leaves its record alone", () =>
  committed(async (fixture) => {
    const { sql, userId, provider } = fixture;
    const admin = adminApi(userId);
    const source = await ingest(sql, userId, { provider });
    const before = await state(sql, source);
    const request = {
      operation: "changeStatus",
      submission_id: Number(source.submission_id),
      status: "rejected",
    };
    assertEquals(await admin(request), {
      status: 200,
      body: { ok: true, status: "rejected" },
    });
    assertEquals(await state(sql, source), {
      ...before,
      status: "rejected",
      handled_by: userId,
    });
    const again = await admin(request);
    assertEquals(
      [again.status, again.body.code],
      [409, "INVALID_STATUS_TRANSITION"],
    );
    const published = await admin({
      operation: "promote",
      submission_id: Number(source.submission_id),
      target: "event",
    });
    assertEquals(
      [published.status, published.body.code],
      [409, "INVALID_STATUS_TRANSITION"],
    );
  }));

async function overlapping(
  run: (
    fixture: Fixture & { source: Source; first: Sql; second: Sql; pid: number },
  ) => Promise<void>,
) {
  await committed(async (fixture) => {
    const source = await publishable(fixture);
    const first = connect(), second = connect();
    try {
      await second`set statement_timeout = '10s'`;
      const [{ pid }] = await second`select pg_backend_pid() as pid`;
      await run({ ...fixture, source, first, second, pid });
    } finally {
      await first.end();
      await second.end();
    }
  });
}

Deno.test("two overlapping publications create one Event", () =>
  overlapping(async ({ sql, userId, source, first, second, pid }) => {
    await first`begin`;
    const [created] = await promote(first, source, userId);
    const retrying = Promise.resolve(promote(second, source, userId));
    await waitForLock(sql, pid);
    await first`commit`;
    const [retried] = await retrying;
    assertEquals(retried, { ...created, outcome: "already_promoted" });
    const after = await state(sql, source);
    assertEquals([after.event_id, after.events], [created.entity_id, 1]);
  }));

const operations = {
  publication: promote,
  rejection: reject,
  "image claim": claim,
};

for (const [name, operation] of Object.entries(operations)) {
  // A publication has updated the record, so the observation waits for it.
  const waits = name === "publication";
  Deno.test(`an observation during an open ${name} adds nothing and cannot deadlock`, () =>
    overlapping(
      async ({ sql, userId, provider, source, first, second, pid }) => {
        await first`begin`;
        await operation(first, source, userId);
        const observing = ingest(second, userId, {
          provider,
          externalId: source.external_id,
          name: "Changed",
        });
        if (waits) await waitForLock(sql, pid);
        else await observing;
        await first`commit`;
        const observed = await observing;
        assertEquals(observed, {
          ...source,
          created: false,
          submission_id: waits ? null : source.submission_id,
        });
        const submissions =
          await sql`select name from public.content_submissions
          where external_event_record_id = ${source.record_id}`;
        assertEquals([...submissions], [{ name: "Concerto" }]);
      },
    ));

  Deno.test(`an open observation does not hold up a ${name}`, () =>
    overlapping(async ({ sql, userId, provider, source, first, second }) => {
      await first`begin`;
      await ingest(first, userId, { provider, externalId: source.external_id });
      assertEquals((await operation(second, source, userId)).length, 1);
      await first`commit`;
      const after = await state(sql, source);
      assertEquals(
        after.status,
        { publication: "accepted", rejection: "rejected" }[name] ?? "pending",
      );
    }));
}

for (
  const [name, operation] of [["publication", promote], [
    "claim",
    claim,
  ]] as const
) {
  Deno.test(`a ${name} locks the submission before its record`, () =>
    overlapping(async ({ sql, userId, source, first, second, pid }) => {
      await first`begin`;
      await first`select id from public.external_event_records where id = ${source.record_id} for update`;
      const waiting = Promise.resolve(operation(second, source, userId));
      await waitForLock(sql, pid);
      const error = await assertRejects(() =>
        sql`select id from public.content_submissions where id = ${source.submission_id} for update nowait`
      );
      assertEquals((error as unknown as { code: string }).code, "55P03");
      await first`commit`;
      assertEquals(
        (await waiting)[0].outcome,
        name === "claim" ? "claimed" : "created",
      );
    }));
}

Deno.test("a publication and an image claim that overlap end in one consistent state", async (t) => {
  await t.step(
    "publication first",
    () =>
      overlapping(async ({ sql, userId, source, first, second, pid }) => {
        await first`begin`;
        await promote(first, source, userId);
        const claiming = Promise.resolve(claim(second, source));
        await waitForLock(sql, pid);
        await first`commit`;
        assertEquals((await claiming)[0].outcome, "not_pending");
        assertEquals((await state(sql, source)).status, "accepted");
      }),
  );
  await t.step(
    "claim first",
    () =>
      overlapping(async ({ sql, userId, source, first, second, pid }) => {
        await first`begin`;
        assertEquals((await claim(first, source))[0].outcome, "claimed");
        const publishing = Promise.resolve(promote(second, source, userId));
        await waitForLock(sql, pid);
        await first`commit`;
        assertEquals((await publishing)[0].outcome, "created");
        assertEquals((await state(sql, source)).events, 1);
      }),
  );
});
