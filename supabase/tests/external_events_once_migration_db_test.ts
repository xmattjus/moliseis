import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import postgres, { type Sql } from "npm:postgres@3.4.5";

const url = Deno.env.get("SUPABASE_DB_URL") ?? "";
assert(["localhost", "127.0.0.1"].includes(new URL(url).hostname));
// Dedicated disposable stack, stopped before the migration under test.
assertEquals(new URL(url).port, "15462");
const migration = await Deno.readTextFile(
  new URL(
    "../migrations/20261231100000_propose_external_events_once.sql",
    import.meta.url,
  ),
);

const DROPPED = {
  content_submissions: [
    "external_normalized",
    "external_normalization_version",
    "external_moderation_hash",
    "target_event_id",
  ],
  external_event_records: [
    "normalized",
    "normalization_version",
    "moderation_hash",
    "proposed_normalized",
    "proposed_normalization_version",
    "proposed_hash",
    "metadata",
    "metadata_version",
    "ignored_at",
  ],
};
type Table = keyof typeof DROPPED;
const TABLES = Object.keys(DROPPED) as Table[];

/** Every row, without the columns that the migration drops. */
async function rows(sql: Sql, table: Table) {
  const result = await sql`
    select to_jsonb(t) - ${DROPPED[table]}::text[] as row
    from ${sql(`public.${table}`)} t order by id`;
  return result.map(({ row }) => row);
}

/** What a stopped migration must leave as it was: schema and data. */
async function fingerprint(sql: Sql) {
  const [schema] = await sql`select
    (select md5(string_agg(oid::regprocedure::text || prosrc || coalesce(proacl::text, ''), '|' order by oid))
      from pg_proc where pronamespace in ('public'::regnamespace, 'private'::regnamespace)) as functions,
    (select md5(string_agg(attrelid::regclass::text || attname || attisdropped::text, '|' order by attrelid, attnum))
      from pg_attribute where attrelid in ('public.content_submissions'::regclass, 'public.external_event_records'::regclass)) as columns,
    (select md5(string_agg(pg_get_constraintdef(oid), '|' order by oid))
      from pg_constraint where connamespace = 'public'::regnamespace) as constraints,
    (select md5(string_agg(indexdef, '|' order by indexname)) from pg_indexes where schemaname = 'public') as indexes,
    (select md5(string_agg(pg_get_triggerdef(oid), '|' order by oid)) from pg_trigger where not tgisinternal) as triggers`;
  const data = await Promise.all(
    TABLES.map((table) =>
      sql`select to_jsonb(t) as row from ${
        sql(`public.${table}`)
      } t order by id`.then((result) => result.map(({ row }) => row))
    ),
  );
  return { schema, data };
}

Deno.test("the migration stops without a change, then keeps every identity, origin and link", async () => {
  const sql = postgres(url, { max: 1, onnotice: () => {} });
  try {
    const importer = crypto.randomUUID();
    await sql`insert into auth.users(id) values (${importer})`;
    await sql`insert into public.cities(name) values ('Campobasso')`;
    const [event] = await sql`
      insert into public.events(name, start_date, latitude, longitude)
      values ('Published earlier', '2026-10-02', 41, 14) returning id`;

    // One imported submission for each status, made by the functions of the
    // preceding schema, and a record that the cut-over left without one.
    const normalized = {
      name: "Concerto",
      category: "history",
      description: null,
      description_delta: null,
      city: "Campobasso",
      latitude: "41",
      longitude: "14",
      all_day: false,
      start_date: "2026-10-02T10:00:00.123456Z",
      end_date: null,
    };
    const ingestOld = async (externalId: string) =>
      (await sql`select * from public.ingest_external_event(
        'fixture', ${externalId}, null, 'https://example.test/source',
        ${sql.json(normalized)}, 1, ${"a".repeat(64)},
        '{"internal_notes":"Source URL"}', 1, ${importer})`)[0];
    const pending = await ingestOld("pending");
    const rejected = await ingestOld("rejected");
    const accepted = await ingestOld("accepted");
    await sql`select * from public.reject_external_event_submission(${rejected.pending_submission_id}, ${importer})`;
    const [published] =
      await sql`select * from public.promote_content_submission(${accepted.pending_submission_id}, 'event', ${importer})`;
    assertEquals(published.outcome, "created");
    await sql`update public.content_submissions set name = 'Edited by the operator' where id = ${pending.pending_submission_id}`;
    await sql`insert into public.external_event_records
      (provider, external_id, normalized, normalization_version, moderation_hash, metadata_version, event_id)
      values ('fixture', 'without-submission', '{}', 1, ${
      "a".repeat(64)
    }, 1, ${event.id})`;
    const [human] =
      await sql`insert into public.content_submissions(user_id, city, name)
      values (${importer}, 'Campobasso', 'Human'), (${importer}, 'Campobasso', 'Human') returning id`;

    // Each check stops the file as it is, without a transaction around it.
    const stops: [string, string, string][] = [
      [
        "an external event record is ignored",
        `update public.external_event_records set ignored_at = now() where id = ${rejected.record_id}`,
        `update public.external_event_records set ignored_at = null where id = ${rejected.record_id}`,
      ],
      [
        "a submission has a link target",
        `update public.content_submissions set status = 'accepted', target_event_id = ${event.id} where id = ${human.id}`,
        `update public.content_submissions set status = 'pending', target_event_id = null where id = ${human.id}`,
      ],
      [
        "an external event record has two submissions",
        `insert into public.content_submissions
          (user_id, city, name, status, external_event_record_id, external_normalized, external_normalization_version, external_moderation_hash)
          select user_id, city, 'Second', 'rejected', external_event_record_id, external_normalized, external_normalization_version, external_moderation_hash
          from public.content_submissions where id = ${pending.pending_submission_id}`,
        "delete from public.content_submissions where name = 'Second'",
      ],
      [
        "a pending submission has a linked record",
        `update public.external_event_records set event_id = ${event.id} where id = ${pending.record_id}`,
        `update public.external_event_records set event_id = null where id = ${pending.record_id}`,
      ],
    ];
    for (const [message, violate, restore] of stops) {
      await sql.unsafe(violate);
      const before = await fingerprint(sql);
      await assertRejects(() => sql.unsafe(migration), Error, message);
      assertEquals(await fingerprint(sql), before, message);
      await sql.unsafe(restore);
    }

    const before = {
      content_submissions: await rows(sql, "content_submissions"),
      external_event_records: await rows(sql, "external_event_records"),
    };
    const [promoteSource] =
      await sql`select prosecdef, proconfig, proacl::text from pg_proc where proname = 'promote_content_submission'`;
    await sql.unsafe(migration);

    for (const table of TABLES) {
      assertEquals(await rows(sql, table), before[table], table);
      const [columns] = await sql`select count(*)::int as count
        from information_schema.columns where table_schema = 'public'
        and table_name = ${table} and column_name in ${sql(DROPPED[table])}`;
      assertEquals(columns.count, 0);
    }
    // A plpgsql body is checked only when it runs. Comments may use the words.
    const removed = [
      ...Object.values(DROPPED).flat(),
      "app\\.external_resolution",
      "(enqueue_external_event_proposal_if_needed|set_source_ignored)",
      "(link_content_submission_to_event|(apply|reject)_external_event_submission)",
    ].join("|");
    assertEquals(
      [
        ...await sql`select oid::regprocedure::text as name from pg_proc
        where pronamespace in ('public'::regnamespace, 'private'::regnamespace)
        and (regexp_replace(prosrc, '--[^\n]*', '', 'g') ~ ${`\\m(${removed})\\M`} or proname ~ ${`^(${removed})$`})`,
      ],
      [],
    );
    assertEquals(
      [
        ...await sql`select tgname from pg_trigger
        where tgrelid = 'public.content_submissions'::regclass and tgname like 'guard_%'
        order by tgname`,
      ].map((row) => row.tgname),
      [
        "guard_source_asset_claim_irreversible",
        "guard_submission_external_provenance",
      ],
    );
    assertEquals(
      (await sql`select prosecdef, proconfig, proacl::text from pg_proc where proname = 'promote_content_submission'`)[
        0
      ],
      promoteSource,
    );

    // The rows made before the migration follow the new rules.
    const ingest = async (externalId: string) => ({
      ...(await sql`select * from public.ingest_external_event(
        'fixture', ${externalId}, null, null, 'Changed', 'Isernia', false,
        '2027-01-01', null, null, ${importer})`)[0],
    });
    for (const id of ["rejected", "accepted", "without-submission"]) {
      assertEquals(await ingest(id), { submission_id: null, created: false });
    }
    assertEquals(await ingest("pending"), {
      submission_id: pending.pending_submission_id,
      created: false,
    });
    assertEquals(
      await rows(sql, "content_submissions"),
      before.content_submissions,
    );
    const [promoted] =
      await sql`select * from public.promote_content_submission(${pending.pending_submission_id}, 'event', ${importer})`;
    assertEquals(promoted.outcome, "created");
    const [linked] =
      await sql`select event_id from public.external_event_records where id = ${pending.record_id}`;
    assertEquals(linked.event_id, promoted.entity_id);
  } finally {
    await sql.end();
  }
});
