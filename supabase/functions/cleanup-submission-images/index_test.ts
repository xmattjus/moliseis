import { assert, assertEquals } from "jsr:@std/assert@1";

import type { User } from "npm:@supabase/supabase-js@2.112.3";

import type { AdminSubmissionStore } from "../admin-content-submissions/admin_submission_store.ts";
import { createHandler as createAdminHandler } from "../admin-content-submissions/index.ts";
import {
  CloudinaryAssetUnavailableError,
  type CloudinaryDestroyOutcome,
  type CloudinaryListedImage,
} from "../_shared/cloudinary.ts";
import type { CopiedSubmissionAsset } from "../_shared/submission_asset_copy.ts";
import { createHandler as createSubmitHandler } from "../submit-content/index.ts";
import {
  type CleanupStore,
  createHandler,
  type HandlerDependencies,
} from "./index.ts";

const secret = "cleanup-secret";
const uploads = "content_submissions/";
const copies = "submissions/";
const old = "2026-12-01T00:00:00Z";
const recent = "2026-12-27T09:00:00Z";
const image = (publicId: string, createdAt = old) => ({ publicId, createdAt });

/** Cloudinary, the database and the clock of one test. */
class World {
  images: Record<string, CloudinaryListedImage[]> = {
    [uploads]: [],
    [copies]: [],
  };
  referenced = new Set<string>();
  outcomes = new Map<string, CloudinaryDestroyOutcome>();
  pageSize = 500;
  /** Cost of the start, of one page and of one destroy, on the test clock. */
  startMs = 0;
  pageMs = 0;
  destroyMs = 0;
  listingFailsAfterPages = Infinity;
  /** Zero-based reference checks that fail. */
  failedChecks = new Set<number>();
  startFails = false;
  finishFails = false;

  clock = 0;
  random = () => 0.5;
  stores = 0;
  listings = 0;
  runs: Record<string, unknown>[] = [];
  checks: string[][] = [];
  attempted: string[] = [];
  running = 0;
  maxRunning = 0;
  logs: Record<string, unknown>[] = [];
  failures: string[] = [];

  store: CleanupStore = {
    startRun: ({ dryRun, mode, listingCapacity }) => {
      if (this.startFails) return Promise.reject(new Error("database"));
      this.clock += this.startMs;
      this.runs.push({
        dry_run: dryRun,
        mode,
        listing_capacity: listingCapacity,
      });
      return Promise.resolve(this.runs.length);
    },
    findUnreferenced: (batch) => {
      const index = this.checks.push(batch.map(({ publicId }) => publicId)) - 1;
      if (this.failedChecks.has(index)) {
        return Promise.reject(new Error("database"));
      }
      return Promise.resolve(
        batch.filter(({ publicId, createdAt }) =>
          createdAt === old && !this.referenced.has(publicId)
        ).map(({ publicId }) => publicId),
      );
    },
    finishRun: (id, values) => {
      if (this.finishFails) return Promise.reject(new Error("database"));
      Object.assign(this.runs[id - 1], values);
      return Promise.resolve();
    },
  };

  dependencies: HandlerDependencies = {
    secret,
    createStore: () => {
      this.stores++;
      return this.store;
    },
    listImages: ({ prefix, maxPages, mayContinue }) => {
      this.listings++;
      const all = this.images[prefix];
      const found: CloudinaryListedImage[] = [];
      let pages = 0;
      while (pages < maxPages && mayContinue()) {
        if (pages >= this.listingFailsAfterPages) break;
        found.push(
          ...all.slice(pages * this.pageSize, (pages + 1) * this.pageSize),
        );
        pages++;
        this.clock += this.pageMs;
        if (pages * this.pageSize >= all.length) {
          return Promise.resolve({ images: found, pages, complete: true });
        }
      }
      return Promise.resolve({ images: found, pages, complete: false });
    },
    destroyImage: async (publicId) => {
      this.attempted.push(publicId);
      this.maxRunning = Math.max(this.maxRunning, ++this.running);
      await Promise.resolve();
      this.running--;
      this.clock += this.destroyMs;
      const outcome = this.outcomes.get(publicId) ?? "ok";
      if (outcome === "ok") this.remove(publicId);
      return outcome;
    },
    now: () => this.clock,
    random: () => this.random(),
    logSummary: (summary) => this.logs.push(summary),
    logFailure: (operation) => this.failures.push(operation),
  };

  /** Cloudinary destroys by name, whichever image has it at that moment. */
  remove(publicId: string) {
    for (const prefix of [uploads, copies]) {
      this.images[prefix] = this.images[prefix].filter((item) =>
        item.publicId !== publicId
      );
    }
  }

  async run(body: unknown = { dry_run: false }, headers: HeadersInit = {
    "x-cleanup-secret": secret,
  }): Promise<{ status: number; body: Record<string, unknown> }> {
    this.clock = 0;
    const response = await createHandler(this.dependencies)(
      new Request("https://example.test/cleanup-submission-images", {
        method: "POST",
        headers,
        body: typeof body === "string" ? body : JSON.stringify(body),
      }),
    );
    return { status: response.status, body: await response.json() };
  }
}

const counts = (row: Record<string, unknown>) =>
  [uploads, copies].map((prefix) => {
    const name = prefix === uploads ? "uploads" : "copies";
    return ["listed", "kept", "destroyed", "undestroyed"].map((key) =>
      row[`${name}_${key}`]
    );
  });

Deno.test("a caller without the cleanup secret reads no state", async () => {
  for (
    const headers of [
      {},
      { "x-cleanup-secret": "" },
      { "x-cleanup-secret": "cleanup-secrex" },
      { "x-import-secret": secret },
      { Authorization: "Bearer admin-session-token" },
      { Authorization: `Bearer ${secret}` },
    ] as HeadersInit[]
  ) {
    const world = new World();
    assertEquals(await world.run({ dry_run: false }, headers), {
      status: 401,
      body: { code: "UNAUTHORIZED" },
    });
    assertEquals([world.stores, world.listings], [0, 0]);
  }
  const world = new World();
  const response = await createHandler(world.dependencies)(
    new Request("https://example.test/", {
      headers: { "x-cleanup-secret": secret },
    }),
  );
  assertEquals(response.status, 405);
  assertEquals(world.stores, 0);
});

Deno.test("only an explicit false destroys, anything malformed is refused", async () => {
  for (const body of ["", {}, { dry_run: true }]) {
    const world = new World();
    world.images[uploads] = [image("content_submissions/a")];
    const result = await world.run(body);
    assertEquals([result.status, result.body.dry_run], [200, true]);
    assertEquals(world.attempted, []);
  }
  for (
    const body of [
      "{",
      "[]",
      "null",
      { dry_run: "false" },
      { dry_run: 0 },
      { mode: "cron" },
      { sample: null },
      { sample: { created_at: old } },
      {
        sample: { created_at: old, public_id_sha256: "content_submissions/a" },
      },
    ]
  ) {
    const world = new World();
    assertEquals(await world.run(body), {
      status: 400,
      body: { code: "VALIDATION_ERROR" },
    });
    assertEquals([world.stores, world.listings], [0, 0]);
  }
});

Deno.test("old orphans of both prefixes are destroyed, recent and referenced images kept", async () => {
  const world = new World();
  world.images[uploads] = [
    image("content_submissions/recent", recent),
    image("content_submissions/orphan"),
    image("content_submissions/shared"),
    image("content_submissions/gone"),
  ];
  world.images[copies] = [
    image("submissions/recent", recent),
    image("submissions/orphan"),
    image("submissions/promoted"),
  ];
  world.referenced = new Set([
    "content_submissions/shared",
    "submissions/promoted",
  ]);
  world.outcomes.set("content_submissions/gone", "not_found");

  const { status, body } = await world.run();
  assertEquals(status, 200);
  assertEquals(world.attempted.toSorted(), [
    "content_submissions/gone",
    "content_submissions/orphan",
    "submissions/orphan",
  ]);
  const [run] = world.runs;
  assertEquals(counts(run), [[4, 2, 2, 0], [3, 2, 1, 0]]);
  assertEquals(
    [run.dry_run, run.complete, run.listing_capacity],
    [false, true, 25_000],
  );
  assert(typeof run.ended_at === "string");
  assertEquals(counts(body), counts(run));
  // Counts and timings only: no image name or URL reaches the log.
  assertEquals(world.logs, [body]);
  assertEquals(
    Object.values(body).filter((value) => typeof value === "string"),
    ["manual"],
  );
});

Deno.test("a dry run reports its candidates and destroys nothing", async () => {
  const world = new World();
  world.images[uploads] = [image("content_submissions/orphan")];
  world.images[copies] = [image("submissions/orphan"), image("submissions/b")];
  world.referenced.add("submissions/b");
  const { body } = await world.run({ dry_run: true });
  assertEquals(world.attempted, []);
  assertEquals(counts(world.runs[0]), [[1, 0, 0, 1], [2, 1, 0, 1]]);
  assertEquals([world.runs[0].dry_run, body.complete], [true, true]);
});

Deno.test("a failed reference check destroys nothing of its batch", async () => {
  const world = new World();
  world.images[uploads] = Array.from(
    { length: 1_200 },
    (_, index) => image(`content_submissions/${index}`),
  );
  world.failedChecks.add(1);
  await world.run();
  assertEquals(world.checks.map((batch) => batch.length), [500, 500, 200]);
  assertEquals(world.attempted.length, 700);
  const unchecked = new Set(world.checks[1]);
  assertEquals(world.attempted.filter((id) => unchecked.has(id)), []);
  assertEquals(counts(world.runs[0]), [[1_200, 500, 700, 0], [0, 0, 0, 0]]);
  assertEquals(world.runs[0].complete, false);
  assertEquals(world.failures, ["reference_check"]);
});

Deno.test("a name that was not in the batch is never destroyed", async () => {
  const world = new World();
  world.images[uploads] = [image("content_submissions/a")];
  world.store.findUnreferenced = () =>
    Promise.resolve(["content_submissions/other", "random"]);
  await world.run();
  assertEquals(world.attempted, []);
  assertEquals(counts(world.runs[0])[0], [1, 1, 0, 0]);
});

Deno.test("a listing that fails or reaches a limit leaves the run incomplete", async () => {
  const listing = (configure: (world: World) => void) => {
    const world = new World();
    world.pageSize = 2;
    for (const prefix of [uploads, copies]) {
      world.images[prefix] = Array.from(
        { length: 6 },
        (_, index) => image(`${prefix}${index}`),
      );
    }
    configure(world);
    return world;
  };

  const whole = listing(() => {});
  const { body } = await whole.run();
  assertEquals(
    [body.complete, body.uploads_pages, body.copies_pages],
    [true, 3, 3],
  );
  assertEquals(counts(body), [[6, 0, 6, 0], [6, 0, 6, 0]]);

  // What was listed is still checked and destroyed.
  const failing = listing((world) => world.listingFailsAfterPages = 1);
  assertEquals((await failing.run()).body.complete, false);
  assertEquals(counts(failing.runs[0]), [[2, 0, 2, 0], [2, 0, 2, 0]]);

  // A first prefix at its limit, with images that are all kept, never hides the
  // second one, in this run or in the next ones.
  const capped = listing((world) => {
    world.images[uploads] = Array.from(
      { length: 198 },
      (_, index) => image(`${uploads}${index}`, recent),
    );
  });
  const cappedRun = (await capped.run()).body;
  assertEquals(
    [cappedRun.complete, cappedRun.uploads_pages, cappedRun.copies_pages],
    [false, 50, 3],
  );
  assertEquals(counts(cappedRun), [[100, 100, 0, 0], [6, 0, 6, 0]]);
  const again = (await capped.run()).body;
  assertEquals(again.complete, false);
  assertEquals(counts(again), [[100, 100, 0, 0], [0, 0, 0, 0]]);

  // A slow first prefix leaves time for the second, and half of the budget is
  // kept for the checks and the destroys. The start uses the time of the first.
  const slow = listing((world) => {
    world.pageMs = 20_000;
    world.startMs = 5_000;
  });
  const slowRun = (await slow.run()).body;
  assertEquals(
    [slowRun.complete, slowRun.uploads_ms, slowRun.copies_ms],
    [false, 40_000, 20_000],
  );
  assertEquals(counts(slowRun), [[4, 0, 4, 0], [2, 0, 2, 0]]);
});

Deno.test("a run records whether the cron or a person sent it", async () => {
  const world = new World();
  await world.run({ dry_run: true });
  const { body } = await world.run({ dry_run: false, mode: "scheduled" });
  assertEquals(world.runs.map(({ mode }) => mode), ["manual", "scheduled"]);
  assertEquals(body.mode, "scheduled");
});

Deno.test("a sample is found among the candidates by hash, and never named", async () => {
  const name = "content_submissions/sample";
  const hash = [
    ...new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(name)),
    ),
  ].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const sample = { created_at: old, public_id_sha256: hash };
  const result = async (configure: (world: World) => void) => {
    const world = new World();
    world.images[uploads] = [image("content_submissions/a"), image(name)];
    configure(world);
    const { body } = await world.run({ dry_run: true, sample });
    const logged = JSON.stringify(world.logs);
    assertEquals([logged.includes(name), logged.includes(hash)], [
      false,
      false,
    ]);
    return body.sample;
  };

  assertEquals(await result(() => {}), "candidate");
  assertEquals(
    await result((world) => world.referenced.add(name)),
    "not_candidate",
  );
  assertEquals(
    await result((world) => world.failedChecks.add(0)),
    "not_candidate",
  );
  // The same name, uploaded again after the sample was chosen.
  assertEquals(
    await result((world) => world.images[uploads] = [image(name, recent)]),
    "not_listed",
  );
  assertEquals(
    await result((world) => world.listingFailsAfterPages = 0),
    "not_listed",
  );
  assertEquals(Object.hasOwn((await new World().run()).body, "sample"), false);
});

Deno.test("a destructive run destroys nothing unless its sample is a candidate of a complete scan", async (t) => {
  const name = `${uploads}sample`;
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", new TextEncoder().encode(name)),
  );
  const sample = {
    created_at: old,
    public_id_sha256: digest.toHex(),
  };
  const others = Array.from(
    { length: 600 },
    (_, index) => image(`${uploads}${index}`),
  );
  const cases: [
    string,
    (world: World) => void,
    { sample: string; complete: boolean; candidates: number },
  ][] = [
    ["absent", (world) => {
      world.images[uploads] = others;
    }, { sample: "not_listed", complete: true, candidates: 601 }],
    ["uploaded again with another date", (world) => {
      world.images[uploads][0] = image(name, "2026-12-02T00:00:00Z");
    }, { sample: "not_listed", complete: true, candidates: 601 }],
    ["referenced", (world) => {
      world.referenced.add(name);
    }, { sample: "not_candidate", complete: true, candidates: 601 }],
    // In both, the sample is a candidate of a batch that was checked.
    ["check of another batch failed", (world) => {
      world.failedChecks.add(1);
    }, { sample: "candidate", complete: false, candidates: 500 }],
    ["partial listing", (world) => {
      world.listingFailsAfterPages = 1;
    }, { sample: "candidate", complete: false, candidates: 501 }],
  ];
  for (const [title, configure, expected] of cases) {
    await t.step(title, async () => {
      const world = new World();
      world.images[uploads] = [image(name), ...others];
      world.images[copies] = [image(`${copies}orphan`)];
      configure(world);
      const { status, body } = await world.run({ dry_run: false, sample });
      assertEquals(world.attempted, []);
      const [run] = world.runs;
      assertEquals(
        [status, body.sample, body.complete, body.blocked],
        [200, expected.sample, expected.complete, true],
      );
      assertEquals([run.complete, run.blocked], [expected.complete, true]);
      assertEquals(counts(run), counts(body));
      const [[, , gone, left], [, , copiesGone, copiesLeft]] = counts(
        run,
      ) as number[][];
      assertEquals([gone, copiesGone], [0, 0]);
      assertEquals(left + copiesLeft, expected.candidates);
      const logged = JSON.stringify([world.logs, world.failures, body]);
      assert(!logged.includes(name) && !logged.includes(digest.toHex()));
    });
  }

  await t.step("a valid sample lets every candidate go", async () => {
    const world = new World();
    world.images[uploads] = [image(name), ...others];
    world.images[copies] = [image(`${copies}orphan`)];
    const { body } = await world.run({ dry_run: false, sample });
    assertEquals([body.sample, body.blocked], ["candidate", false]);
    assertEquals(world.attempted.length, 602);
    assertEquals(counts(world.runs[0]), [[601, 0, 601, 0], [1, 0, 1, 0]]);
  });

  await t.step("without a sample a run is never blocked", async () => {
    const world = new World();
    world.images[uploads] = others;
    world.failedChecks.add(1);
    const { body } = await world.run({ dry_run: false, mode: "scheduled" });
    assertEquals([body.complete, body.blocked], [false, false]);
    assertEquals(world.attempted.length, 500);
    // Nothing was going to be destroyed, so nothing is blocked either.
    const dry = await new World().run({ dry_run: true, sample });
    assertEquals([dry.body.sample, dry.body.blocked], ["not_listed", false]);
  });
});

Deno.test("a run measures its start and each prefix on their own", async () => {
  const world = new World();
  world.startMs = 700.4;
  world.pageMs = 300;
  world.images[uploads] = Array.from(
    { length: 1_000 },
    (_, index) => image(`${uploads}${index}`),
  );
  const { body } = await world.run({ dry_run: true });
  assertEquals(
    [
      body.start_ms,
      body.uploads_pages,
      body.uploads_ms,
      body.copies_pages,
      body.copies_ms,
      body.duration_ms,
    ],
    [701, 2, 600, 1, 300, 1_601],
  );
});

Deno.test("a late destroy can remove a photo uploaded again, never its copy, and both apps recover", async () => {
  const name = `content_submissions/${"a".repeat(64)}`;
  const uploadUrl =
    `https://res.cloudinary.com/demo/image/upload/v1/${name}.jpg`;
  const receipt = {
    url: uploadUrl,
    width: 640,
    height: 480,
    mime_type: "image/webp",
    duration_seconds: null,
  };
  const world = new World();
  world.images[uploads] = [image(name)];
  let associated: string[] = [];
  let made = 0;
  const copyAsset = (): Promise<CopiedSubmissionAsset> => {
    if (!world.images[uploads].some(({ publicId }) => publicId === name)) {
      return Promise.reject(new CloudinaryAssetUnavailableError());
    }
    const publicId = `submissions/${++made}`;
    world.images[copies].push(image(publicId, recent));
    return Promise.resolve({
      ...receipt,
      url: publicId,
      mime_type: "image/webp",
      duration_seconds: null,
      copy_created_at: recent,
    });
  };
  const associate = (copy: { url: string }) => {
    associated = [...associated, copy.url];
    world.referenced.add(copy.url);
  };
  const user = { id: "user", app_metadata: { admin: true } } as unknown as User;
  const send = async (
    handler: (request: Request) => Promise<Response>,
    body: unknown,
  ) => {
    const response = await handler(
      new Request("https://example.test/", {
        method: "POST",
        headers: { Authorization: "Bearer token" },
        body: JSON.stringify(body),
      }),
    );
    return [response.status, (await response.json()).code];
  };
  const submit = () =>
    send(
      createSubmitHandler({
        authenticate: () => Promise.resolve(user),
        cloudName: "demo",
        copyAsset,
        createStore: () => ({
          findReplay: () => Promise.resolve(null),
          reserveCopies: () =>
            Promise.resolve({ outcome: "reserved", reservationId: 1 }),
          releaseCopies: () => Promise.resolve(),
          submit: ({ submission }) => {
            submission.assets.forEach(associate);
            return Promise.resolve({ outcome: "created", submissionId: 7 });
          },
        }),
        logFailure: () => {},
      }),
      {
        client_submission_id: "00000000-0000-4000-8000-000000000001",
        city: "Campobasso",
        name: "Teatro",
        assets: [receipt],
      },
    );
  const addInAdmin = () =>
    send(
      createAdminHandler({
        authenticate: () => Promise.resolve(user),
        cloudName: "demo",
        copyAsset,
        createStore: () => ({
          findStagedAssociation: () => Promise.resolve(null),
          associateStagedAsset: (_id: number, _receipt: unknown, copy: {
            url: string;
          }) => {
            associate(copy);
            return Promise.resolve({
              outcome: "created",
              asset: { ...copy, id: associated.length },
            });
          },
        } as unknown as AdminSubmissionStore),
        nowIso: () => recent,
      }),
      { operation: "associateStagedAsset", submission_id: 7, asset: receipt },
    );

  // Two runs find the old upload. The answers of both destroys are lost, and
  // the provider applies them only later.
  world.outcomes.set(name, "unknown");
  await Promise.all([world.run(), world.run()]);
  assertEquals(world.attempted, [name, name]);

  for (const app of [submit, addInAdmin]) {
    const before = associated.length;
    // Each late destroy finds the upload that the app has just repeated, long
    // before the 48 hours of grace of the new image.
    for (let late = 0; late < 2; late++) {
      world.images[uploads] = [image(name, recent)];
      world.remove(name);
      assertEquals(await app(), [409, "ASSET_UNAVAILABLE"]);
      assertEquals(associated.length, before);
    }
    world.images[uploads] = [image(name, recent)];
    const [status] = await app();
    assert(status === 200 || status === 201);
    assertEquals(associated.length, before + 1);
  }

  // Later destroys of the upload, and later runs, leave the copies alone.
  world.remove(name);
  world.images[copies] = world.images[copies].map((copy) => ({
    ...copy,
    createdAt: old,
  }));
  await world.run();
  assertEquals(
    world.images[copies].map(({ publicId }) => publicId),
    associated,
  );
});

Deno.test("failed, unknown and unattempted destroys are left to later runs that reach every image", async () => {
  const world = new World();
  const failing = Array.from(
    { length: 60 },
    (_, index) => `content_submissions/failing-${index}`,
  );
  world.images[uploads] = [
    ...failing.map((id) => image(id)),
    image("content_submissions/z"),
  ];
  world.images[copies] = [image("submissions/z")];
  failing.forEach((id, index) =>
    world.outcomes.set(id, index % 2 ? "failed" : "unknown")
  );
  // The budget admits about 30 of the 62 candidates.
  world.destroyMs = 4_000;
  // Deterministic stand-in for Math.random.
  let seed = 7;
  world.random = () => (seed = (seed * 16_807) % 2_147_483_647) / 2_147_483_647;

  await world.run();
  const first = world.runs[0];
  assert(world.attempted.length >= 30 && world.attempted.length < 50);
  assertEquals(world.maxRunning, 10);
  assertEquals(first.complete, true);
  for (const [listed, kept, destroyed, undestroyed] of counts(first)) {
    assertEquals(
      listed,
      (kept as number) + (destroyed as number) + (undestroyed as number),
    );
  }

  for (let run = 0; run < 10; run++) await world.run();
  assert(world.attempted.includes("content_submissions/z"));
  assert(world.attempted.includes("submissions/z"));
  assertEquals(counts(world.runs.at(-1)!), [[60, 0, 0, 60], [0, 0, 0, 0]]);
});

Deno.test("checks that would start after the budget are skipped and reported", async () => {
  const world = new World();
  world.images[uploads] = Array.from(
    { length: 1_000 },
    (_, index) => image(`content_submissions/${index}`),
  );
  const check = world.store.findUnreferenced;
  world.store.findUnreferenced = (batch) => {
    world.clock += 120_000;
    return check(batch);
  };
  await world.run();
  assertEquals(world.checks.length, 1);
  assertEquals(world.attempted, []);
  assertEquals(counts(world.runs[0])[0], [1_000, 500, 0, 500]);
  assertEquals(world.runs[0].complete, false);
});

Deno.test("a run that cannot be recorded starts nothing, or stays without an end", async () => {
  const unstarted = new World();
  unstarted.startFails = true;
  unstarted.images[uploads] = [image("content_submissions/a")];
  assertEquals(await unstarted.run(), {
    status: 500,
    body: { code: "INTERNAL_ERROR" },
  });
  assertEquals([unstarted.listings, unstarted.attempted.length], [0, 0]);

  const unfinished = new World();
  unfinished.finishFails = true;
  assertEquals((await unfinished.run()).status, 500);
  assertEquals(unfinished.runs[0].ended_at, undefined);
  assertEquals(unfinished.runs[0].complete, undefined);
  assertEquals(unfinished.logs, []);
  assertEquals(unfinished.failures, ["run"]);
});
