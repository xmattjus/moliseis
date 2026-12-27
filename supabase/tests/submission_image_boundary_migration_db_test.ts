import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";

import {
  addAssets,
  assetCount,
  associate,
  copy,
  minutesFromNow,
  promote,
  type Receipt,
  receipt,
  submit,
  withSubmission,
} from "./submission_image_fixtures.ts";

// Dedicated disposable stack, stopped before the migration under test.
assertEquals(new URL(Deno.env.get("SUPABASE_DB_URL") ?? "").port, "15452");
const migration = await Deno.readTextFile(
  new URL(
    "../migrations/20261227110000_refuse_upload_image_references.sql",
    import.meta.url,
  ),
);

/** The same upload, in a form that the Admin validator accepted before copies. */
const withPort = (value: Receipt): Receipt => ({
  ...value,
  url: value.url.replace(".com/", ".com:443/"),
});

Deno.test("the second migration refuses new uploads and keeps every earlier association", async () => {
  await withSubmission(async (sql, { id, userId }) => {
    // Before it, functions deployed earlier still store uploads as they are.
    const [added] = await addAssets(sql, id, [receipt()]);
    assertEquals(added.outcome, "created");
    const staged = receipt();
    const associated = await associate(sql, id, staged);
    assertEquals([associated.outcome, associated.url], ["created", staged.url]);
    const key = crypto.randomUUID();
    const publicUpload = receipt();
    const submitted = await submit(sql, userId, key, [publicUpload]);
    assertEquals(submitted.outcome, "created");
    // The new functions already store copies, inside their window only.
    const copied = receipt();
    const first = await associate(sql, id, copy({ sourceReceipt: copied }));
    assertEquals(first.outcome, "created");
    await assertRejects(
      () => addAssets(sql, id, [copy({ createdAt: minutesFromNow(-61) })]),
      Error,
      "asset_copy_outside_window",
    );
    assertEquals((await promote(sql, id)).outcome, "asset_not_sanitized");

    const grants = () =>
      sql`select prosecdef, proconfig, proacl::text from pg_proc
        where oid = 'public.add_submission_assets(bigint,jsonb)'::regprocedure`;
    const [before] = await grants();
    await sql.unsafe(migration);
    assertEquals((await grants())[0], before);

    const other = crypto.randomUUID();
    for (
      const write of [
        () => addAssets(sql, id, [receipt()]),
        () => associate(sql, id, receipt()),
        () => submit(sql, userId, other, [receipt()]),
        () => addAssets(sql, id, [withPort(receipt())]),
        () => associate(sql, id, withPort(receipt())),
        () => submit(sql, userId, other, [withPort(receipt())]),
      ]
    ) await assertRejects(write, Error, "asset_upload_not_copied");
    assertEquals(await assetCount(sql, id), 3);

    // Replays, from old and new callers, still find the committed rows.
    assertEquals(await submit(sql, userId, key, [publicUpload]), {
      outcome: "replayed",
      submission_id: submitted.submission_id,
    });
    assertEquals(await associate(sql, id, staged), {
      ...associated,
      outcome: "replayed",
    });
    assertEquals(await associate(sql, id, copy({ sourceReceipt: staged })), {
      ...associated,
      outcome: "replayed",
    });
    assertEquals(await associate(sql, id, copy({ sourceReceipt: copied })), {
      ...first,
      outcome: "replayed",
    });
    const [imported] = await addAssets(sql, id, [{
      ...receipt(),
      url: "https://res.cloudinary.com/test/image/upload/v1/random.webp",
    }]);
    assertEquals(imported.outcome, "created");
    assert((await addAssets(sql, id, [copy()]))[0].outcome === "created");
    assertEquals((await promote(sql, id)).outcome, "asset_not_sanitized");
  });
});
