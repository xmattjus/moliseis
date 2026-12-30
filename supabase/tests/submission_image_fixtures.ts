import postgres, { type Sql } from "npm:postgres@3.4.5";

export type DbBigint = string | number;
export type AssetOutcome = {
  outcome: string;
  id: DbBigint | null;
  url: string | null;
  width: number | null;
  height: number | null;
};
export type Receipt = {
  url: string;
  width: number;
  height: number;
  mime_type: string | null;
  duration_seconds: number | null;
};
export type Submission = { id: DbBigint; userId: string; city: string };

const base = "https://res.cloudinary.com/test/image/upload";

export function databaseClient(): Sql {
  const value = Deno.env.get("SUPABASE_DB_URL");
  if (!value || !["127.0.0.1", "localhost"].includes(new URL(value).hostname)) {
    throw new Error("Submission image tests require a local SUPABASE_DB_URL");
  }
  return postgres(value, { max: 1, onnotice: () => {} });
}

export function newUploadId(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return `content_submissions/${
    [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("")
  }`;
}

/** What the app reports for its upload. */
export function receipt(uploadId = newUploadId(), version = 1): Receipt {
  return {
    url: `${base}/v${version}/${uploadId}.jpg`,
    width: 100,
    height: 80,
    mime_type: "image/jpeg",
    duration_seconds: null,
  };
}

/** What the server stores for a copy, with the age that the window checks. */
export function copy(options: {
  createdAt?: string | null;
  sourceReceipt?: Receipt;
} = {}) {
  return {
    url: `${base}/v9/submissions/${crypto.randomUUID()}.webp`,
    width: 90,
    height: 70,
    mime_type: "image/webp",
    duration_seconds: null,
    ...(options.createdAt === null ? {} : {
      copy_created_at: options.createdAt ?? new Date().toISOString(),
    }),
    ...(options.sourceReceipt ? { source_receipt: options.sourceReceipt } : {}),
  };
}

export const minutesFromNow = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();

/** A pending submission ready for promotion, removed with all its effects. */
export async function withSubmission(
  run: (sql: Sql, submission: Submission) => Promise<void>,
): Promise<void> {
  const sql = databaseClient();
  const userId = crypto.randomUUID();
  const city = `Image hygiene ${userId}`;
  try {
    await sql`
      insert into auth.users (id, aud, role, email)
      values (${userId}, 'authenticated', 'authenticated', ${`image-${userId}@example.test`})
    `;
    await sql`insert into public.cities (name) values (${city})`;
    const [{ id }] = await sql<{ id: DbBigint }[]>`
      insert into public.content_submissions
        (user_id, city, name, category, latitude, longitude)
      values (${userId}, ${city}, 'Image hygiene', 'nature', 41.5, 14.5)
      returning id
    `;
    await run(sql, { id, userId, city });
  } finally {
    await sql`delete from public.content_submissions where user_id = ${userId}`;
    await sql`delete from public.places where city_id in (select id from public.cities where name = ${city})`;
    await sql`delete from public.cities where name = ${city}`;
    await sql`delete from public.submission_rate_limits where user_id = ${userId}`;
    await sql`delete from auth.users where id = ${userId}`;
    await sql.end();
  }
}

/** A row written before the boundary existed. */
export async function insertAsset(
  sql: Sql,
  id: DbBigint,
  value: Receipt,
): Promise<DbBigint> {
  const [row] = await sql<{ id: DbBigint }[]>`
    insert into public.submissions_assets
      (content_submission_id, url, width, height, mime_type, duration_seconds)
    values (${id}, ${value.url}, ${value.width}, ${value.height},
      ${value.mime_type}, ${value.duration_seconds})
    returning id
  `;
  return row.id;
}

export async function addAssets(
  sql: Sql,
  id: DbBigint,
  assets: unknown[],
): Promise<AssetOutcome[]> {
  return [
    ...await sql<AssetOutcome[]>`
    select * from public.add_submission_assets(${id}, ${
      sql.json(assets as never)
    })
  `,
  ];
}

export async function associate(
  sql: Sql,
  id: DbBigint,
  asset: unknown,
): Promise<AssetOutcome> {
  const [row] = await sql<AssetOutcome[]>`
    select * from public.add_admin_submission_asset_once(${id}, ${
    sql.json(asset as never)
  })
  `;
  return row;
}

export async function submit(
  sql: Sql,
  userId: string,
  key: string,
  assets: unknown[],
): Promise<{ outcome: string; submission_id: DbBigint | null }> {
  const [row] = await sql<
    { outcome: string; submission_id: DbBigint | null }[]
  >`
    select * from public.submit_content(
      ${userId}::uuid, ${key}::uuid, 'Campobasso', 'Submitted', null, null,
      null, null, null, null, null, null, ${sql.json(assets as never)}
    )
  `;
  return row;
}

export async function promote(
  sql: Sql,
  id: DbBigint,
): Promise<{ outcome: string; entity_id: DbBigint | null }> {
  const [row] = await sql<{ outcome: string; entity_id: DbBigint | null }[]>`
    select outcome, entity_id from public.promote_content_submission(
      ${id}, 'place', '11111111-1111-4111-8111-111111111111'
    )
  `;
  return row;
}

export async function assetCount(sql: Sql, id: DbBigint): Promise<number> {
  const [row] = await sql<{ count: number }[]>`
    select count(*)::integer as count from public.submissions_assets
    where content_submission_id = ${id}
  `;
  return row.count;
}
