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

const readme = await Deno.readTextFile(
  new URL("../tools/README.md", import.meta.url),
);
const checkout = Deno.env.get("RELEASE_CHECKOUT") ?? "";
assert(checkout);

/** Runs shell blocks of the README, as they are, in one Bash session. */
async function release(
  names: string[],
  { dir, target = url, first = "" }: {
    dir: string;
    target?: string;
    first?: string;
  },
) {
  const blocks = names.map((name) => {
    const found = [
      ...readme.matchAll(/^( *)```bash\n([\s\S]*?)^\1```$/gm),
    ].map((match) => match[2]).filter((text) =>
      text.trimStart().startsWith(`# release: ${name}\n`)
    );
    assertEquals(found.length, 1, name);
    return found[0];
  });
  const { success, stdout, stderr } = await new Deno.Command("bash", {
    args: ["-c", [first, ...blocks].join("\n")],
    cwd: checkout,
    env: { release_project_ref: target, release_dir: dir },
  }).output();
  const text = new TextDecoder();
  const answer = text.decode(stdout);
  return { success, answer, output: answer + text.decode(stderr) };
}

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

/** What the export must hold: only the dropped columns, with their row IDs. */
async function dropped(sql: Sql) {
  const values = async (table: Table, where = "true") =>
    (await sql`
      select jsonb_object_agg(key, value) as row
      from ${sql(`public.${table}`)} t, jsonb_each(to_jsonb(t))
      where key in ${sql(["id", ...DROPPED[table]])} and ${sql.unsafe(where)}
      group by t.id order by t.id`).map(({ row }) => row);
  return {
    external_event_records: await values("external_event_records"),
    content_submissions: await values(
      "content_submissions",
      "t.external_event_record_id is not null",
    ),
  };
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

    // The release steps, from here on with the commands of the README.
    let attempt = 0;
    const newFolder = async () => {
      const dir = `${checkout}/export-${++attempt}`;
      await Deno.mkdir(dir);
      return dir;
    };
    const stopsWithoutExport = async (reason: string) => {
      const before = await fingerprint(sql);
      const pushed = await release(["migrate"], { dir: checkout });
      assertEquals(pushed.success, false, reason);
      assert(
        pushed.output.includes("no export of the values as they are now"),
        `${reason}: ${pushed.output}`,
      );
      assertEquals(await fingerprint(sql), before, reason);
    };
    const receipt = async () =>
      (await sql`select col_description(attrelid, attnum) as value from pg_attribute
        where attrelid = 'public.external_event_records'::regclass and attname = 'normalized'`)[
        0
      ].value;

    // As in a database that is not the one that was exported.
    await stopsWithoutExport("no receipt");

    // An export that fails leaves no checksum, so it cannot leave a receipt.
    const failed = await newFolder();
    const unreachable = await release(["export"], {
      dir: failed,
      target: "postgresql://postgres:postgres@127.0.0.1:1/postgres",
    });
    assertEquals(unreachable.success, false);
    assertEquals(
      (await release(["receipt"], { dir: failed })).success,
      false,
    );
    assertEquals(await receipt(), null);

    // A saved file that changed is refused before anything is written.
    const damaged = await newFolder();
    assert((await release(["export"], { dir: damaged })).success);
    const saved = await Deno.readTextFile(`${damaged}/export.json`);
    await Deno.writeTextFile(`${damaged}/export.json`, saved.slice(0, -100));
    assertEquals(
      (await release(["receipt"], { dir: damaged })).success,
      false,
    );
    assertEquals(await receipt(), null);
    // Also when its checksum was made after the damage.
    const receiptOfDamaged = await release(["receipt"], {
      dir: damaged,
      first:
        '(cd "$release_dir" && sha256sum export.json > export.sha256) || exit',
    });
    assert(receiptOfDamaged.success, receiptOfDamaged.output);
    assert((await receipt()).startsWith("export "));
    await stopsWithoutExport("damaged file");
    // A folder is used once, so a new attempt cannot overwrite a good export.
    assertEquals(
      (await release(["export"], { dir: damaged })).success,
      false,
    );

    // The old writers change values after the export, and no count changes.
    const dir = await newFolder();
    const exported = await release(["export", "receipt"], { dir });
    assert(exported.success, exported.output);
    await sql`update public.external_event_records set proposed_hash = ${
      "b".repeat(64)
    } where id = ${rejected.record_id}`;
    await stopsWithoutExport("a moderation after the export");
    await sql`update public.external_event_records set proposed_hash = moderation_hash where id = ${rejected.record_id}`;
    // Also one that was admitted earlier and ends while the migration waits.
    const importing = postgres(url, { max: 1, onnotice: () => {} });
    const rename = (name: string) =>
      importing`update public.external_event_records set normalized = normalized || ${
        importing.json({ name })
      } where id = ${pending.record_id}`;
    try {
      await importing`begin`;
      await rename("Corrected by the source");
      const pushing = release(["migrate"], { dir });
      const until = Date.now() + 20000;
      while (
        (await sql`select 1 from pg_locks where not granted
          and relation = 'public.external_event_records'::regclass`).length ===
          0
      ) {
        assert(Date.now() < until, "the migration did not wait for the import");
        await new Promise((resolve) => setTimeout(resolve, 20));
      }
      await importing`commit`;
      const pushed = await pushing;
      assertEquals(pushed.success, false);
      assert(
        pushed.output.includes("no export of the values as they are now"),
        pushed.output,
      );
      await rename("Concerto");
    } finally {
      await importing.end();
    }

    // One snapshot of every value that goes away, and of the counts.
    assertEquals(
      JSON.parse(await Deno.readTextFile(`${dir}/export.json`)),
      await dropped(sql),
    );
    const counts = JSON.parse(await Deno.readTextFile(`${dir}/counts.json`));
    assertEquals(counts, {
      records: 4,
      linked_records: 2,
      submissions: 5,
      imported_submissions: 3,
    });
    const migrated = await release(["migrate"], { dir });
    assert(migrated.success, migrated.output);
    const counted = await release(["count"], {
      dir,
      // Defined by the export step, which the operator ran in the same shell.
      first: readme.match(
        /^ *release_sql\(\) \{[\s\S]*?imported_submissions'$/m,
      )![0],
    });
    assertEquals(JSON.parse(counted.answer), [counts]);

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
