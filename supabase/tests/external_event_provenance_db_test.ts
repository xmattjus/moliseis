import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import postgres, { type Sql } from "npm:postgres@3.4.5";

const databaseUrl = Deno.env.get("SUPABASE_DB_URL");
if (
  !databaseUrl ||
  !["localhost", "127.0.0.1"].includes(new URL(databaseUrl).hostname)
) {
  throw new Error(
    "Use run_external_event_provenance_db_test.sh with a local database.",
  );
}

async function fixture(run: (sql: Sql) => Promise<void>) {
  const sql = postgres(databaseUrl!, { max: 1 });
  try {
    await sql`begin`;
    await run(sql);
  } finally {
    await sql`rollback`;
    await sql.end();
  }
}

async function failure(sql: Sql, statement: string, code = "23514") {
  await sql`savepoint invalid_write`;
  try {
    const error = await assertRejects(() => sql.unsafe(statement));
    assertEquals((error as { code: string }).code, code);
  } finally {
    await sql`rollback to savepoint invalid_write`;
  }
}

async function record(sql: Sql) {
  const [row] =
    await sql`insert into public.external_event_records(provider, external_id)
    values ('test', ${crypto.randomUUID()}) returning id`;
  return String(row.id);
}

Deno.test("external identity is unique, nullable occurrence included, and well formed", () =>
  fixture(async (sql) => {
    const id = await record(sql);
    await failure(
      sql,
      `insert into public.external_event_records (provider, external_id)
    select provider, external_id from public.external_event_records where id = ${id}`,
      "23505",
    );
    await sql`insert into public.external_event_records (provider, external_id, occurrence_key)
    select provider, external_id, 'second' from public.external_event_records where id = ${id}`;
    for (
      const assignment of [
        "provider = 'Bad-Provider'",
        "provider = ''",
        "external_id = '   '",
        "occurrence_key = ' '",
      ]
    ) {
      await failure(
        sql,
        `update public.external_event_records set ${assignment} where id = ${id}`,
      );
    }
    await failure(
      sql,
      `update public.external_event_records set event_id = -1 where id = ${id}`,
      "23503",
    );
  }));

async function submission(sql: Sql, externalId?: string) {
  const userId = crypto.randomUUID();
  await sql`insert into auth.users(id) values (${userId})`;
  const [row] = await sql`insert into public.content_submissions
    (name, city, user_id, external_event_record_id)
    values ('Fixture event', 'Fixture city', ${userId}, ${externalId ?? null})
    returning id`;
  return String(row.id);
}

Deno.test("only an imported submission can claim an image, and referenced rows cannot be deleted", () =>
  fixture(async (sql) => {
    const recordId = await record(sql);
    const id = await submission(sql, recordId);
    const humanId = await submission(sql);
    await failure(
      sql,
      clonedSubmission(humanId, { external_event_record_id: "-1" }),
      "23503",
    );
    await failure(
      sql,
      `update public.content_submissions set source_asset_import_claimed_at = now() where id = ${humanId}`,
    );
    await sql`update public.content_submissions set source_asset_import_claimed_at = now() where id = ${id}`;
    await failure(
      sql,
      `delete from public.external_event_records where id = ${recordId}`,
      "23503",
    );
    const [event] =
      await sql`insert into public.events(name, start_date, latitude, longitude)
    values ('Target', now(), 41, 14) returning id`;
    await sql`update public.external_event_records set event_id = ${event.id} where id = ${recordId}`;
    await failure(
      sql,
      `delete from public.events where id = ${event.id}`,
      "23503",
    );
  }));

function clonedSubmission(id: string, overrides: Record<string, string>) {
  const fields = [
    "name",
    "city",
    "user_id",
    "status",
    "external_event_record_id",
  ];
  return `insert into public.content_submissions (${fields.join(",")}) select ${
    fields.map((field) => overrides[field] ?? field).join(",")
  } from public.content_submissions where id = ${id}`;
}

Deno.test("a source record has one submission whatever their statuses, and human ones are unlimited", () =>
  fixture(async (sql) => {
    const recordId = await record(sql);
    const id = await submission(sql, recordId);
    for (const current of ["pending", "rejected", "accepted"]) {
      await sql`update public.content_submissions set status = ${current} where id = ${id}`;
      for (const status of ["pending", "rejected", "accepted"]) {
        await failure(
          sql,
          clonedSubmission(id, { status: `'${status}'` }),
          "23505",
        );
      }
    }
    const humanId = await submission(sql);
    await sql.unsafe(clonedSubmission(humanId, {}));
    await sql.unsafe(clonedSubmission(humanId, {}));
  }));

Deno.test("the source record of a submission is set at creation and never changes", () =>
  fixture(async (sql) => {
    const recordId = await record(sql);
    const otherRecordId = await record(sql);
    const id = await submission(sql, recordId);
    const humanId = await submission(sql);
    await sql`set local role service_role`;
    for (
      const [submissionId, value] of [
        [id, otherRecordId],
        [id, "null"],
        [humanId, otherRecordId],
      ]
    ) {
      await sql`savepoint immutable`;
      const error = await assertRejects(() =>
        sql.unsafe(
          `update public.content_submissions set external_event_record_id = ${value} where id = ${submissionId}`,
        )
      );
      assertEquals(
        (error as { message: string }).message,
        "external_provenance_immutable",
      );
      await sql`rollback to savepoint immutable`;
    }
    for (const status of ["pending", "rejected", "accepted"]) {
      const [row] =
        await sql`update public.content_submissions set name = 'Moderator name', status = ${status},
        external_event_record_id = external_event_record_id where id = ${id}
        returning external_event_record_id::text, name, status`;
      assertEquals(row, {
        external_event_record_id: recordId,
        name: "Moderator name",
        status,
      });
    }
  }));

Deno.test("DB-owned merge tokens cover every column, microsecond advance and no-op Save", () =>
  fixture(async (sql) => {
    const id = await submission(sql);
    await sql`update public.content_submissions set modified_at = '2099-01-01T00:00:00.123456Z' where id = ${id}`;
    for (
      const assignment of [
        "name = 'Changed name'",
        "category = 'nature'",
        "description = 'Description'",
        'description_delta = \'[{"insert":"Description\\n"}]\'::jsonb',
        "start_date = '2026-10-02T10:00:00.123456Z'",
        "end_date = '2026-10-02T11:00:00.654321Z'",
        "all_day = true",
        "city = 'Changed city'",
        "latitude = 41.5",
        "longitude = 14.5",
      ]
    ) {
      const [before] =
        await sql`select modified_at::text as token from public.content_submissions where id = ${id}`;
      await sql.unsafe(
        `update public.content_submissions set ${assignment}, modified_at = '2000-01-01Z' where id = ${id}`,
      );
      const [after] = await sql`select modified_at::text as token,
      modified_at = ${before.token}::text::timestamptz as old_token_matches,
      modified_at = ${before.token}::text::timestamptz + interval '1 microsecond' as advanced_exactly
      from public.content_submissions where id = ${id}`;
      assertEquals(after.old_token_matches, false);
      assertEquals(
        after.advanced_exactly,
        true,
        `${assignment}: ${before.token} => ${after.token}`,
      );
      const [noOp] = await sql`update public.content_submissions set
      name = name, category = category, description = description, description_delta = description_delta,
      start_date = start_date, end_date = end_date, all_day = all_day, city = city,
      latitude = latitude, longitude = longitude, modified_at = '2000-01-01Z'
      where id = ${id} returning modified_at::text as token`;
      assertEquals(noOp.token, after.token);
    }
    // A wall-clock timestamp wins when OLD is in the past, rather than now()'s transaction start.
    await sql`update public.content_submissions set modified_at = '2000-01-01Z' where id = ${id}`;
    const [clock] =
      await sql`update public.content_submissions set name = 'Clock advanced'
    where id = ${id} returning modified_at > transaction_timestamp() as after_transaction_start`;
    assertEquals(clock.after_transaction_start, true);
  }));

Deno.test("external records are client-closed through RLS and explicit ACLs", () =>
  fixture(async (sql) => {
    const recordId = await record(sql);
    const [table] =
      await sql`select relrowsecurity from pg_class where oid = 'public.external_event_records'::regclass`;
    assertEquals(table.relrowsecurity, true);
    const [policies] =
      await sql`select count(*)::integer as count from pg_policy where polrelid = 'public.external_event_records'::regclass`;
    assertEquals(policies.count, 0);
    for (const role of ["anon", "authenticated"]) {
      for (
        const privilege of [
          "SELECT",
          "INSERT",
          "UPDATE",
          "DELETE",
          "TRUNCATE",
          "REFERENCES",
          "TRIGGER",
        ]
      ) {
        const [acl] =
          await sql`select has_table_privilege(${role}, 'public.external_event_records', ${privilege}) as allowed`;
        assertEquals(acl.allowed, false);
      }
      const [sequence] =
        await sql`select has_sequence_privilege(${role}, 'public.external_event_records_id_seq', 'USAGE') as allowed`;
      assertEquals(sequence.allowed, false);
      await sql.unsafe(`set local role ${role}`);
      for (
        const statement of [
          "select * from public.external_event_records",
          `update public.external_event_records set source_url = 'https://example.test' where id = ${recordId}`,
          `delete from public.external_event_records where id = ${recordId}`,
          "insert into public.external_event_records(provider, external_id) values ('test', 'denied')",
          "select nextval('public.external_event_records_id_seq')",
        ]
      ) {
        await failure(sql, statement, "42501");
      }
      await sql`reset role`;
    }
    for (
      const functionName of [
        "guard_submission_external_provenance",
        "maintain_submission_merge_modified_at",
      ]
    ) {
      for (const role of ["anon", "authenticated", "service_role"]) {
        const [acl] = await sql`select has_function_privilege(${role}, ${
          "private." + functionName + "()"
        }, 'EXECUTE') as allowed`;
        assertEquals(acl.allowed, false);
      }
    }
    await sql`set local role service_role`;
    const newRecord = await record(sql);
    await sql`update public.external_event_records set source_url = 'https://example.test' where id = ${newRecord}`;
    const [read] =
      await sql`select provider from public.external_event_records where id = ${newRecord}`;
    assertEquals(read.provider, "test");
    await sql`delete from public.external_event_records where id = ${newRecord}`;
  }));
