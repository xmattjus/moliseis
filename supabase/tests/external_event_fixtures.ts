import { createClient, type User } from "npm:@supabase/supabase-js@2.112.3";
import postgres, { type Sql } from "npm:postgres@3.4.5";
import type { Database } from "../functions/_shared/database.types.ts";
import { createAdminSubmissionStore } from "../functions/admin-content-submissions/admin_submission_store.ts";
import { createHandler } from "../functions/admin-content-submissions/index.ts";

function localUrl(name: string): string {
  const value = Deno.env.get(name) ?? "";
  if (!["localhost", "127.0.0.1"].includes(URL.parse(value)?.hostname ?? "")) {
    throw new Error(`External Event tests require a local ${name}`);
  }
  return value;
}

export function connect(): Sql {
  return postgres(localUrl("SUPABASE_DB_URL"), { max: 1, onnotice: () => {} });
}

export function serviceClient(fetchImpl: typeof fetch = fetch) {
  return createClient<Database>(
    localUrl("API_URL"),
    Deno.env.get("SERVICE_ROLE_KEY")!,
    {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { fetch: fetchImpl },
    },
  );
}

const observation = {
  provider: "fixture",
  occurrenceKey: null as string | null,
  sourceUrl: "https://example.test/source" as string | null,
  name: "Concerto",
  city: "Campobasso",
  allDay: false,
  startDate: "2026-10-02T10:00:00.123456Z" as string | null,
  endDate: null as string | null,
  internalNotes: "Imported fixture" as string | null,
};

export type Observation = typeof observation & { externalId: string };
export type Source = {
  submission_id: string | null;
  created: boolean;
  record_id: string;
  external_id: string;
};

/**
 * One observation through the RPC, plus the record it belongs to. The dates go
 * as text because the driver would cut a timestamptz to milliseconds.
 */
export async function ingest(
  sql: Sql,
  userId: string,
  overrides: Partial<Observation> = {},
): Promise<Source> {
  const o = { ...observation, externalId: crypto.randomUUID(), ...overrides };
  const [result] =
    await sql`select * from public.ingest_external_event(${o.provider},${o.externalId},${o.occurrenceKey},${o.sourceUrl},
      ${o.name},${o.city},${o.allDay},${o.startDate}::text::timestamptz,${o.endDate}::text::timestamptz,${o.internalNotes},${userId})`;
  const [record] = await sql`select id from public.external_event_records
    where provider = ${o.provider} and external_id = ${o.externalId}
      and occurrence_key is not distinct from ${o.occurrenceKey}`;
  return {
    submission_id: result.submission_id,
    created: result.created,
    record_id: record.id,
    external_id: o.externalId,
  };
}

export type Fixture = {
  sql: Sql;
  userId: string;
  /** Unique, so that committed rows are found again and removed. */
  provider: string;
  /** The name of a published city, so that promotion resolves it. */
  city: string;
};

async function withFixture(
  sql: Sql,
  run: (fixture: Fixture) => Promise<void>,
  cleanUp: (fixture: Fixture) => Promise<unknown>,
) {
  const provider = `fixture_${crypto.randomUUID().replaceAll("-", "")}`;
  const fixture = {
    sql,
    userId: crypto.randomUUID(),
    provider,
    city: `City ${provider}`,
  };
  try {
    await sql`insert into auth.users(id) values (${fixture.userId})`;
    await sql`insert into public.cities(name) values (${fixture.city})`;
    await run(fixture);
  } finally {
    await cleanUp(fixture);
    await sql.end();
  }
}

export async function rolledBack(run: (fixture: Fixture) => Promise<void>) {
  const sql = connect();
  await sql`begin`;
  await withFixture(sql, run, () => sql`rollback`);
}

/** For tests that need several connections or the real API. */
export function committed(run: (fixture: Fixture) => Promise<void>) {
  return withFixture(
    connect(),
    run,
    async ({ sql, userId, provider, city }) => {
      const events = await sql`select promoted_event_id as id
      from public.content_submissions
      where user_id = ${userId} and promoted_event_id is not null`;
      await sql`delete from public.external_event_image_uploads where content_submission_id in
      (select id from public.content_submissions where user_id = ${userId})`;
      await sql`delete from public.content_submissions where user_id = ${userId}`;
      await sql`delete from public.external_event_records where provider = ${provider}`;
      for (const { id } of events) {
        await sql`delete from public.events where id = ${id}`;
      }
      await sql`delete from public.cities where name = ${city}`;
      await sql`delete from auth.users where id = ${userId}`;
    },
  );
}

export async function waitForLock(observer: Sql, pid: number) {
  const until = Date.now() + 5000;
  while (Date.now() < until) {
    const [activity] =
      await observer`select wait_event_type from pg_stat_activity where pid = ${pid}`;
    if (activity?.wait_event_type === "Lock") return;
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  throw new Error("Expected the overlapping transaction to wait on a lock");
}

/** The real Admin handler and store against the local API. */
export function adminApi(userId: string) {
  const handler = createHandler({
    authenticate: () =>
      Promise.resolve({
        id: userId,
        app_metadata: { admin: true },
        user_metadata: {},
        aud: "authenticated",
        created_at: "2026-10-02T10:00:00Z",
      } as User),
    createStore: () => createAdminSubmissionStore(serviceClient()),
    cloudName: "test",
    copyAsset: () => Promise.reject(new Error("No copy expected")),
    nowIso: () => new Date().toISOString(),
  });
  return async (body: Record<string, unknown>) => {
    const response = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { Authorization: "Bearer verified-test-admin" },
        body: JSON.stringify(body),
      }),
    );
    return { status: response.status, body: await response.json() };
  };
}
