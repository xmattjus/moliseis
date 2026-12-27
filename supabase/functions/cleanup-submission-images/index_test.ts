import { assert, assertEquals } from "jsr:@std/assert@1";

import type {
  CloudinaryDestroyOutcome,
  CloudinaryListedImage,
} from "../_shared/cloudinary.ts";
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
  /** Cost of one page and of one destroy, on the test clock. */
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
    startRun: ({ dryRun, listingCapacity }) => {
      if (this.startFails) return Promise.reject(new Error("database"));
      this.runs.push({ dry_run: dryRun, listing_capacity: listingCapacity });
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
      if (outcome === "ok") {
        for (const prefix of [uploads, copies]) {
          this.images[prefix] = this.images[prefix].filter((item) =>
            item.publicId !== publicId
          );
        }
      }
      return outcome;
    },
    now: () => this.clock,
    random: () => this.random(),
    logSummary: (summary) => this.logs.push(summary),
    logFailure: (operation) => this.failures.push(operation),
  };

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
    const body of ["{", "[]", "null", { dry_run: "false" }, { dry_run: 0 }]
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
    [false, true, 50_000],
  );
  assert(typeof run.ended_at === "string");
  assertEquals(counts(body), counts(run));
  // Counts and timings only: no image name or URL reaches the log.
  assertEquals(world.logs, [body]);
  assertEquals(
    Object.values(body).filter((value) => typeof value === "string"),
    [],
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
  assertEquals([body.complete, body.listing_pages], [true, 6]);
  assertEquals(counts(body), [[6, 0, 6, 0], [6, 0, 6, 0]]);

  // What was listed is still checked and destroyed.
  const failing = listing((world) => world.listingFailsAfterPages = 1);
  assertEquals((await failing.run()).body.complete, false);
  assertEquals(counts(failing.runs[0]), [[2, 0, 2, 0], [2, 0, 2, 0]]);

  // Both prefixes share the 100 pages.
  const capped = listing((world) => {
    world.images[uploads] = Array.from(
      { length: 198 },
      (_, index) => image(`${uploads}${index}`),
    );
  });
  const cappedRun = (await capped.run()).body;
  assertEquals([cappedRun.complete, cappedRun.listing_pages], [false, 100]);
  assertEquals(counts(cappedRun), [[198, 0, 198, 0], [2, 0, 2, 0]]);

  // Half of the time budget is kept for the checks and the destroys.
  const slow = listing((world) => world.pageMs = 20_000);
  const slowRun = (await slow.run()).body;
  assertEquals([slowRun.complete, slowRun.listing_ms], [false, 60_000]);
  assertEquals(counts(slowRun), [[6, 0, 6, 0], [0, 0, 0, 0]]);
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
