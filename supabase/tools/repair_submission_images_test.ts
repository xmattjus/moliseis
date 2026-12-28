import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { crc32 } from "node:zlib";

import { exifTool } from "./audit_image_metadata.ts";
import {
  canvasWebp,
  shortenedCompactProfile,
  webpWith,
  xmpPacket,
} from "./audit_image_metadata_fixtures.ts";
import {
  accept,
  check,
  contest,
  dryRun,
  type Entry,
  execute,
  loadManifest,
  main,
  parseExport,
  plan,
  save,
  saveManifest,
  type Selection,
  settle,
  Stop,
  withWorkspace,
} from "./repair_submission_images.ts";
import {
  cloud,
  type Fault,
  hashOf,
  lateText,
  openEntries,
  project,
  Services,
  token,
} from "./repair_submission_images_fixtures.ts";

const MUTATIONS = [
  "prepare",
  "upload",
  "admin associateStagedAsset",
  "admin deleteAsset",
];
const dirty = (label: string) => ({ label, tags: lateText });
const clean = (label: string) => ({ label });

function exportOf(
  services: Services,
  options: { total?: number; age?: number } = {},
): string {
  const rows = services.rows.filter(({ submission }) =>
    services.statuses.get(submission) === "pending"
  );
  const at = Math.floor(Date.now() / 1000) - (options.age ?? 0);
  return [
    "submission_id,asset_id,associations,exported_at,url",
    ...rows.map((row) =>
      `${row.submission},${row.id},${
        options.total ?? rows.length
      },${at},"${row.url}"`
    ),
  ].join("\n") + "\n";
}

type Bench = {
  services: Services;
  workspace: string;
  plan: (text?: string) => ReturnType<typeof plan>;
  run: (options?: Partial<Selection>) => ReturnType<typeof execute>;
  dryRun: () => ReturnType<typeof dryRun>;
  settle: (
    submission: number,
    asset: number,
    how: { replacement?: number; removed?: string; withoutOriginal?: string },
  ) => ReturnType<typeof settle>;
  save: (
    submission: number,
    asset: number,
    file?: string,
  ) => ReturnType<typeof save>;
  /** With the list of the pairs as they are now, unless another is given. */
  accept: (count: number, list?: string) => ReturnType<typeof accept>;
  contest: (submission: number, asset: number) => ReturnType<typeof contest>;
  check: () => ReturnType<typeof check>;
  entries: () => Promise<Entry[]>;
};

async function bench(test: (bench: Bench) => Promise<void>): Promise<void> {
  const workspace = await Deno.makeTempDir({ prefix: "moliseis-repair-" });
  const services = new Services();
  const { dependencies } = services;
  try {
    await test({
      services,
      workspace,
      plan: async (text = exportOf(services)) => {
        const exportFile = `${workspace}/export.csv`;
        await Deno.writeTextFile(exportFile, text);
        return await plan(dependencies, workspace, {
          project,
          cloud,
          exportFile,
        });
      },
      run: (options = {}) =>
        execute(dependencies, workspace, { project, limit: 10, ...options }),
      dryRun: () => dryRun(dependencies, workspace, { project, limit: 10 }),
      settle: (submission, asset, how) =>
        settle(dependencies, workspace, { project, submission, asset, ...how }),
      save: (submission, asset, file) =>
        save(dependencies, workspace, { project, submission, asset, file }),
      accept: async (count, list) => {
        const compared = `${workspace}/open-entries.tsv`;
        const { entries } = await loadManifest(workspace);
        await Deno.writeTextFile(compared, list ?? openEntries(entries));
        return await accept(workspace, { project, count, compared });
      },
      contest: (submission, asset) =>
        contest(workspace, { project, submission, asset }),
      check: () => check(dependencies, workspace, { project }),
      entries: async () => (await loadManifest(workspace)).entries,
    });
  } finally {
    await Deno.remove(workspace, { recursive: true });
  }
}

async function stopCode(action: () => Promise<unknown>): Promise<string> {
  return (await assertRejects(action, Stop)).code;
}

const mutations = (services: Services) =>
  services.calls.filter((name) => MUTATIONS.includes(name));

/** Names the first request with this name once. */
function once(services: Services, name: string, fault: Fault): void {
  let used = false;
  services.fault = (call) => {
    if (used || call.name !== name) return undefined;
    used = true;
    return fault;
  };
}

// Planning -------------------------------------------------------------------

Deno.test("the plan maps every blocking photo to its pending associations", () =>
  bench(async ({ services, plan, entries }) => {
    const shared = services.addImage(dirty("shared"));
    const good = services.addImage(clean("good"));
    services.addSubmission(1, [shared, good]);
    services.addSubmission(2, [good, shared]);
    services.addSubmission(3, [
      good,
      "https://example.org/hotlink.jpg",
      "https://res.cloudinary.com/other/image/upload/v1/elsewhere.png",
      `https://res.cloudinary.com/${cloud}/image/upload/v1/two.dots.png`,
      `https://res.cloudinary.com/${cloud}/image/upload/v1/gone.png`,
    ]);
    services.addSubmission(4, [shared], "accepted");
    services.addSubmission(5, [shared], "rejected");

    const summary = await plan();
    assertEquals(summary.population, { associations: 9, urls: 6 });
    assertEquals(summary.audit.by_status, {
      clean: 1,
      out_of_scope: 1,
      unavailable: 2,
      unverified: 2,
    });
    assertEquals(summary.to_repair, {
      associations: 5,
      urls: 4,
      submissions: 3,
      submissions_at_limit: 1,
      submissions_with_new_order: 1,
    });
    assertEquals(summary.blocked, {
      unsupported_reference: 2,
      original_unavailable: 1,
    });
    assertEquals(
      (await entries()).map((entry) => [entry.submission_id, entry.url]).slice(
        0,
        2,
      ),
      [[1, shared], [2, shared]],
    );
    assertEquals(mutations(services), []);
  }));

Deno.test("an incomplete, stale or unreadable export is refused", () => {
  const services = new Services();
  services.addSubmission(1, ["https://a.test/x,1.png", "https://a.test/y.png"]);
  const now = Date.now() / 1000;
  const text = exportOf(services);
  assertEquals(parseExport(text, now).map(({ url }) => url), [
    "https://a.test/x,1.png",
    "https://a.test/y.png",
  ]);
  const code = (value: string) => {
    try {
      parseExport(value, now);
    } catch (error) {
      return (error as Stop).code;
    }
  };
  const lines = text.trimEnd().split("\n");
  assertEquals(code(lines.slice(0, -1).join("\n")), "export_incomplete");
  assertEquals(code(lines[0]), "export_incomplete");
  assertEquals(
    code([lines[0], lines[1], lines[1]].join("\n")),
    "export_incomplete",
  );
  assertEquals(code(exportOf(services, { total: 3 })), "export_incomplete");
  assertEquals(code(exportOf(services, { age: 4000 })), "export_stale");
  assertEquals(code(exportOf(services, { age: -4000 })), "export_stale");
  assertEquals(code("url\nhttps://a.test/x.png"), "export_not_recognized");
  assertEquals(code(text + "1,2,2"), "export_not_recognized");
});

Deno.test("an audit that could not finish makes no plan", () =>
  bench(async ({ services, plan, entries }) => {
    services.addSubmission(1, [services.addImage(dirty("a"))]);
    once(services, "download", new Response(null, { status: 503 }));
    assertEquals(await stopCode(() => plan()), "audit_incomplete");
    assertEquals(await stopCode(entries), "manifest_missing");
    await plan();
    assertEquals(await stopCode(() => plan()), "manifest_exists");
  }));

// Dry run --------------------------------------------------------------------

Deno.test("without --execute nothing changes, remotely or in the manifest", () =>
  bench(async ({ services, workspace, plan, dryRun }) => {
    const urls = [];
    for (const label of "abcde") {
      urls.push(services.addImage(dirty(label)));
    }
    services.addSubmission(1, urls);
    services.addSubmission(2, urls.slice(0, 1));
    services.addSubmission(3, urls.slice(0, 1));
    await plan();
    services.statuses.set(3, "rejected");
    const before = structuredClone(services.rows);
    const manifest = await Deno.readTextFile(`${workspace}/manifest.json`);
    const result = await dryRun();
    assertEquals(result.dry_run, true);
    assertEquals(result.actions, {
      delete_then_add: 5,
      add_then_delete: 1,
      submission_not_pending: 1,
    });
    assertEquals(mutations(services), []);
    assertEquals(services.rows, before);
    assertEquals(services.stored.size, 5);
    assertEquals(
      await Deno.readTextFile(`${workspace}/manifest.json`),
      manifest,
    );
  }));

Deno.test("the dry run announces the real order of the changes", async () => {
  const order = (services: Services, from: number) => {
    const calls = services.calls.slice(from);
    const deleted = calls.indexOf("admin deleteAsset");
    const added = calls.lastIndexOf("admin associateStagedAsset");
    return deleted < 0
      ? "add"
      : deleted < added
      ? "delete_then_add"
      : added < 0
      ? "delete"
      : "add_then_delete";
  };
  for (const scenario of scenarios) {
    await bench(async ({ services, plan, run, dryRun }) => {
      await scenario.prepare(services);
      await plan();
      const { actions } = await dryRun();
      const from = services.calls.length;
      assertEquals((await run()).completed, 1);
      assertEquals(actions, { [order(services, from)]: 1 }, scenario.name);
      assertEquals(
        scenario.deletesFirst,
        "delete_then_add" in actions,
        scenario.name,
      );
    });
  }
  // A repair that already started, at each point where it can stop.
  const stops: [number, string, Fault, number, string, string][] = [
    [0, "upload", "lost_response", 1, "add_then_delete", "add_then_delete"],
    [
      0,
      "admin associateStagedAsset",
      "lost_response",
      1,
      "add_then_delete",
      "add_then_delete",
    ],
    [1, "upload", "lost_request", 1, "delete_then_add", "delete_then_add"],
    [
      1,
      "admin deleteAsset",
      "lost_request",
      1,
      "delete_then_add",
      "delete_then_add",
    ],
    [1, "admin deleteAsset", "lost_response", 1, "add_missing_photo", "add"],
    [
      1,
      "admin associateStagedAsset",
      "lost_response",
      2,
      "add_missing_photo",
      "add",
    ],
    [0, "download", "lost_request", 2, "verify_then_delete", "delete"],
    [0, "admin deleteAsset", "lost_response", 1, "confirm", ""],
  ];
  for (const [index, name, fault, nth, action, expected] of stops) {
    await bench(async ({ services, plan, run, dryRun }) => {
      await scenarios[index].prepare(services);
      await plan();
      let count = 0;
      services.fault = (call) =>
        call.name === name && ++count === nth ? fault : undefined;
      assertEquals((await run()).stopped === null, false);
      services.fault = () => undefined;
      assertEquals((await dryRun()).actions, { [action]: 1 }, name);
      const from = services.calls.length;
      assertEquals((await run()).completed, 1);
      if (expected) assertEquals(order(services, from), expected, name);
      else {
        assert(!services.calls.slice(from).some((n) => MUTATIONS.includes(n)));
      }
    });
  }
  // Four photos, and a lost answer. At five, only the server knows whether the
  // fifth is the copy.
  await bench(async ({ services, plan, run, dryRun }) => {
    services.addSubmission(1, [
      services.addImage(dirty("target")),
      ...[1, 2, 3].map((n) => services.addImage(clean(`${n}`))),
    ]);
    await plan();
    once(services, "admin associateStagedAsset", "lost_response");
    await run();
    assertEquals((await dryRun()).actions, { undetermined: 1 });
    assertEquals((await run()).completed, 1);
    assertEquals(services.labels(1), ["1", "2", "3", "target"]);
  });
});

Deno.test("the command line needs the target and refuses what it does not know", () =>
  bench(async ({ services, workspace, plan }) => {
    services.addSubmission(1, [services.addImage(dirty("a"))]);
    await plan();
    const call = (...args: string[]) =>
      stopCode(() => main(["run", workspace, ...args], services.dependencies));
    assertEquals(await call("--execute"), "usage");
    assertEquals(await call("--project", "https://x.test"), "usage");
    assertEquals(await call("--project", project, "--exceute"), "usage");
    assertEquals(await call("--project", project, "--limit", "0"), "usage");
    assertEquals(
      await call("--project", project, "--limit", "26"),
      "limit_not_allowed",
    );
    assertEquals(
      await call("--project", "z".repeat(20), "--execute"),
      "project_mismatch",
    );
    assertEquals(mutations(services), []);
    const result = await main(
      ["run", workspace, "--project", project],
      services.dependencies,
    );
    assertEquals((result as { dry_run: boolean }).dry_run, true);
    assertEquals(mutations(services), []);
  }));

// Replacement and recovery ---------------------------------------------------

type Scenario = {
  name: string;
  prepare: (services: Services) => void;
  /** The photos of submission 1 at the end, in their order. */
  labels: string[];
  /** Whether the original may be deleted before the new photo exists. */
  deletesFirst: boolean;
};
const scenarios: Scenario[] = [{
  name: "below the limit",
  prepare: (services) => {
    services.addSubmission(1, [
      services.addImage(dirty("target")),
      services.addImage(clean("other")),
    ]);
  },
  labels: ["other", "target"],
  deletesFirst: false,
}, {
  name: "at the limit",
  prepare: (services) => {
    const urls = [];
    for (const label of ["1", "2", "target", "4", "5"]) {
      const image = label === "target" ? dirty(label) : clean(label);
      urls.push(services.addImage(image));
    }
    services.addSubmission(1, urls);
  },
  labels: ["1", "2", "4", "5", "target"],
  deletesFirst: true,
}, {
  // An upload under the same name would only be answered with the original.
  name: "of an original stored under the name of its own bytes",
  prepare: async (services) => {
    const image = dirty("target");
    services.addSubmission(1, [
      services.addImage(image, await services.uploadName(image)),
    ]);
  },
  labels: ["target"],
  deletesFirst: false,
}];

for (const scenario of scenarios) {
  Deno.test(`replacement ${scenario.name}`, () =>
    bench(async (bench) => {
      const { services, workspace } = bench;
      await scenario.prepare(services);
      await bench.plan();
      const [planned] = await bench.entries();
      const original = services.stored.get(
        planned.url.replace(/^.*\/v1\//, "").replace(".png", ""),
      )!.bytes;
      const result = await bench.run();
      assertEquals(result, {
        dry_run: false,
        project,
        selected: 1,
        completed: 1,
        stopped: null,
        entries: 1,
        unresolved: 0,
        to_compare: 1,
        by_state: { done: 1 },
        problems: {},
      });
      assertEquals(services.labels(1), scenario.labels);
      const [entry] = await bench.entries();
      const replacement = services.photos(1).at(-1)!;
      assertEquals(entry.replacement?.id, replacement.id);
      assert(replacement.url.includes("/submissions/"));
      assertEquals(services.imageAt(replacement.url).tags, undefined);
      const changes = services.calls.filter((name) =>
        name === "admin associateStagedAsset" || name === "admin deleteAsset"
      );
      assertEquals(
        changes.indexOf("admin deleteAsset") <
          changes.lastIndexOf("admin associateStagedAsset"),
        scenario.deletesFirst,
      );
      // The original stays recoverable on this machine, for its owner only.
      const saved = `${workspace}/${entry.original!.file}`;
      assertEquals(
        await hashOf(await Deno.readFile(saved)),
        await hashOf(original),
      );
      for (
        const path of [saved, `${workspace}/manifest.json`]
      ) assertEquals((await Deno.stat(path)).mode! & 0o777, 0o600);
      // Clean and of the right size is not yet the right picture.
      assertEquals((await bench.check()).accepted, false);
      assertEquals(await stopCode(() => bench.accept(2)), "count_mismatch");
      await bench.accept(1);
      assertEquals((await bench.check()).accepted, true);

      // Nothing is left to do, and nothing is repeated.
      const calls = mutations(services).length;
      assertEquals((await bench.run()).selected, 0);
      assertEquals(mutations(services).length, calls);
    }));

  Deno.test(`every interruption of a replacement ${scenario.name} is recovered`, async () => {
    let requests = Infinity;
    for (const lost of ["lost_request", "lost_response"] as const) {
      for (let index = 0; index < requests; index++) {
        await bench(async (bench) => {
          const { services, workspace } = bench;
          await scenario.prepare(services);
          await bench.plan();
          const first = services.calls.length;
          const count = services.photos(1).length;
          services.fault = (call) =>
            call.index === first + index ? lost : undefined;
          const name = `${lost} ${index}`;
          const interrupted = await bench.run();
          if (services.calls.length - first <= index) {
            assertEquals(interrupted.unresolved, 0);
            requests = index;
            return;
          }
          // The photo is on the submission, or its repair is open and the
          // original can be recovered from this machine.
          const [open] = await bench.entries();
          const present = services.labels(1).filter((label) =>
            label === "target"
          ).length;
          assert(open.state !== "done", name);
          if (present === 0) {
            assert(scenario.deletesFirst, name);
            assertEquals(open.state, "replacing", name);
            assertEquals(
              await hashOf(
                await Deno.readFile(`${workspace}/${open.original!.file}`),
              ),
              open.original!.sha256,
            );
          }
          assertEquals((await bench.check()).accepted, false, name);

          services.fault = () => undefined;
          // Only a definite refusal waits for the operator.
          const resumed = await bench.run({ retry: open.problem !== null });
          assertEquals([resumed.stopped, resumed.unresolved], [null, 0], name);
          assertEquals(services.labels(1), scenario.labels, name);
          assertEquals(services.photos(1).length, count, name);
          await bench.accept(1);
          assertEquals((await bench.check()).accepted, true, name);
        });
      }
      assert(requests > 8 && requests < 30);
      requests = Infinity;
    }
  });
}

Deno.test("a clean photo under an upload name is replaced too", () =>
  bench(async ({ services, plan, run, entries }) => {
    const image = clean("target");
    services.addSubmission(1, [
      services.addImage(image, await services.uploadName(image)),
      services.addImage(clean("import")),
    ]);
    assertEquals((await plan()).to_repair.associations, 1);
    assertEquals((await run()).completed, 1);
    assertEquals(services.labels(1), ["import", "target"]);
    assert(services.photos(1)[1].url.includes("/submissions/"));
    assert((await entries())[0].original);
  }));

Deno.test("the same photo of several submissions gets one copy in each", () =>
  bench(async ({ services, plan, run, accept, check }) => {
    const shared = services.addImage(dirty("shared"));
    services.addSubmission(1, [shared]);
    services.addSubmission(2, [shared]);
    await plan();
    assertEquals((await run()).completed, 2);
    const [first] = services.photos(1);
    const [second] = services.photos(2);
    assertEquals([services.photos(1).length, services.photos(2).length], [
      1,
      1,
    ]);
    assert(first.url !== second.url);
    await accept(2);
    assertEquals((await check()).accepted, true);
  }));

Deno.test("a photo twice in a submission stays there twice", () =>
  bench(async ({ services, plan, run, accept, check }) => {
    const twice = services.addImage(dirty("twice"));
    services.addSubmission(1, [twice, twice]);
    await plan();
    assertEquals((await run()).completed, 2);
    const [first, second] = services.photos(1);
    assert(first.url !== second.url);
    assertEquals(services.labels(1), ["twice", "twice"]);
    await accept(2);
    assertEquals((await check()).accepted, true);
  }));

Deno.test("an answer with another photo is not proof of a duplicate", async () => {
  // The photo that the server answers with: known, or of another repair.
  for (const known of [true, false]) {
    await bench(async (bench) => {
      const { services, plan, run, settle, check } = bench;
      const [b, a] = services.addSubmission(1, [
        services.addImage(known ? clean("B") : dirty("B")),
        services.addImage(dirty("A")),
      ]);
      await plan();
      let other = b;
      if (!known) {
        await run({ limit: 1 });
        other = services.photos(1).at(-1)!.id;
        await bench.accept(1);
      }
      once(
        services,
        "admin associateStagedAsset",
        Response.json({
          asset: services.photos(1).find(({ id }) => id === other),
        }),
      );
      assertEquals((await run()).stopped, "photo_not_new");
      assertEquals(services.labels(1).sort(), ["A", "B"]);
      // It waits for a person, and nothing closes it with that photo.
      assertEquals((await run()).selected, 0);
      const removed = "owner 2026-12-28: left out";
      assertEquals(
        await stopCode(() => settle(1, a, { removed })),
        "original_still_present",
      );
      const before = structuredClone(services.rows);
      services.rows = services.rows.filter(({ id }) => id !== a);
      assertEquals(
        await stopCode(() => settle(1, a, { replacement: other })),
        "photo_not_new",
      );
      assertEquals((await check()).accepted, false);

      // Either the photo is replaced after all, or it is left out on purpose
      // and the final check says so.
      if (known) {
        services.rows = before;
        assertEquals((await run({ retry: true })).completed, 1);
        assertEquals(services.labels(1), ["B", "A"]);
      } else {
        assertEquals((await settle(1, a, { removed })).by_state, {
          accepted: 1,
          removed: 1,
        });
        assertEquals((await bench.entries())[1].removal, removed);
        const final = await check();
        assertEquals([final.accepted, final.by_state.removed], [true, 1]);
        assertEquals(final.originals.saved, 2);
      }
    });
  }
});

Deno.test("a photo that was already there is never taken for the new one", () =>
  bench(async ({ services, workspace, plan, run, settle }) => {
    const url = services.addImage(dirty("target"));
    const [id] = services.addSubmission(1, [url]);
    await plan();
    await run();
    // The workspace is lost, and the original is there with its copy.
    await Deno.remove(`${workspace}/manifest.json`);
    const [copy] = services.photos(1);
    services.rows.unshift({ ...copy, id, url, receipt: null });
    await plan();
    assertEquals((await run()).stopped, "photo_not_new");
    assertEquals(services.photos(1).length, 2);
    services.rows.shift();
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: copy.id })),
      "photo_not_new",
    );
  }));

Deno.test("an upload shared with the apps is never taken for the original", () =>
  bench(async ({ services, plan, run }) => {
    const image = dirty("target");
    // Anyone who is logged in can declare a digest and upload something else.
    services.addImage(
      { label: "another picture", mime: "image/webp" },
      await services.uploadName(image),
    );
    services.addSubmission(1, [services.addImage(image)]);
    // And another photo can be on the submission with that digest as receipt.
    const [target] = services.addSubmission(2, [
      services.addImage(image),
      services.addImage(clean("B")),
    ]);
    services.photos(2)[1].receipt = {
      url: services.addImage(clean("B"), await services.uploadName(image))
        .replace(".png", ".webp"),
    };
    await plan();
    assertEquals((await run()).completed, 2);
    assertEquals(services.labels(1), ["target"]);
    assertEquals(services.labels(2), ["B", "target"]);
    assert(services.photos(2).every(({ id }) => id !== target));
  }));

Deno.test("a refused upload or copy leaves the original where it is", async () => {
  const refusals: [string, (services: Services) => void][] = [
    ["upload_refused", (services) =>
      once(
        services,
        "upload",
        Response.json({ error: { message: "SENTINEL" } }, { status: 400 }),
      )],
    ["asset_copy_unavailable", (services) => {
      services.copyFails = "unavailable";
    }],
    ["asset_unavailable", (services) => {
      services.copyFails = "gone";
    }],
    ["size_changed", (services) => {
      services.strip = ({ label }) => ({ label, size: [320, 240] });
    }],
  ];
  for (const [code, fail] of refusals) {
    await bench(async ({ services, plan, run, entries }) => {
      const [id] = services.addSubmission(1, [
        services.addImage(dirty("target")),
      ]);
      await plan();
      fail(services);
      assertEquals((await run()).stopped, code);
      assertEquals(services.photos(1).map((row) => row.id), [id]);
      assert(!services.calls.includes("admin deleteAsset"));
      // The upload that disappeared was made again once, not for ever.
      assertEquals(
        services.calls.filter((name) => name === "upload").length,
        code === "asset_unavailable" ? 2 : 1,
      );
      assertEquals((await entries())[0].problem, code);
      services.copyFails = undefined;
      assertEquals((await run()).selected, 0);
      if (code !== "size_changed") {
        assertEquals((await run({ retry: true })).completed, 1);
        assertEquals(services.labels(1), ["target"]);
      }
    });
  }
});

Deno.test("an open repair whose upload is a JPEG ends with a WebP copy", () =>
  bench(async ({ services, workspace, plan, run, entries }) => {
    services.addSubmission(1, [services.addImage({
      ...dirty("target"),
      mime: "image/jpeg",
      growsInWebp: true,
    })]);
    await plan();
    services.copyFails = "unavailable";
    assertEquals((await run()).stopped, "asset_copy_unavailable");
    const [open] = await entries();
    assertEquals([open.state, open.problem], [
      "uploaded",
      "asset_copy_unavailable",
    ]);
    assertEquals(open.receipt!.mime_type, "image/jpeg");
    const manifest = await Deno.readTextFile(`${workspace}/manifest.json`);

    services.copyFails = undefined;
    assertEquals((await run()).selected, 0);
    assertEquals(
      await Deno.readTextFile(`${workspace}/manifest.json`),
      manifest,
    );
    services.calls = [];
    assertEquals((await run({ retry: true })).completed, 1);
    // The same upload was copied: nothing is uploaded again.
    assert(!services.calls.includes("upload"));
    assertEquals((await entries())[0].receipt, open.receipt);
    assertEquals(services.labels(1), ["target"]);
    assertEquals(
      services.imageAt(services.photos(1)[0].url).mime,
      "image/webp",
    );
  }));

Deno.test("a rotated photo is compared with the size it is shown at", () =>
  bench(async ({ services, plan, run, entries }) => {
    const image = {
      label: "rotated",
      mime: "image/jpeg",
      size: [640, 480] as [number, number],
      tags: { "IFD0:Orientation": 6 },
    };
    // The old upload under its own name was stored with its tag.
    services.addSubmission(1, [
      services.addImage(image, await services.uploadName(image)),
      services.addImage({ ...image, label: "imported" }),
    ]);
    await plan();
    assertEquals((await run()).completed, 2);
    const [{ original }] = await entries();
    assertEquals([original!.width, original!.height, original!.look_at], [
      480,
      640,
      ["orientation"],
    ]);
  }).then(() =>
    bench(async ({ services, plan, run }) => {
      services.addSubmission(1, [services.addImage({
        label: "rotated",
        size: [640, 480],
        tags: { "IFD0:Orientation": 6 },
      })]);
      await plan();
      const right = services.strip;
      services.strip = ({ label, size }) => ({ label, size });
      assertEquals((await run()).stopped, "size_changed");
      assertEquals(services.photos(1).length, 1);
      // The upload is right, and only the copy is not.
      services.stored.forEach((_, name) => {
        if (name.startsWith("content_submissions/")) {
          services.stored.delete(name);
        }
      });
      let images = 0;
      services.strip = (image) =>
        ++images === 1 ? right(image) : { label: image.label };
      assertEquals((await run({ retry: true })).stopped, "size_changed");
      assertEquals(services.photos(1).length, 2);
      assert(!services.calls.includes("admin deleteAsset"));
    })
  ));

Deno.test("at the limit a photo that cannot be copied is not deleted", () =>
  bench(async ({ services, plan, run }) => {
    await scenarios[1].prepare(services);
    await plan();
    services.copyFails = "unavailable";
    assertEquals((await run()).stopped, "asset_copy_unavailable");
    assertEquals(services.photos(1).length, 5);
    assert(!services.calls.includes("admin deleteAsset"));
  }));

Deno.test("a copy that is not clean never removes the original", async () => {
  const kept: Record<string, unknown>[] = [
    { "IFD0:Artist": "SENTINEL" },
    { "IPTC:SpecialInstructions": "SENTINEL" },
    { "ExifTool:Warning": "[minor] anything" },
  ];
  for (const tags of kept) {
    await bench(async ({ services, plan, run, check }) => {
      const [id] = services.addSubmission(1, [
        services.addImage(dirty("target")),
      ]);
      await plan();
      services.strip = ({ label }) => ({ label, tags });
      for (const _ of [1, 2]) {
        assertEquals((await run()).stopped, "replacement_not_clean");
        assertEquals(services.photos(1).length, 2);
        assertEquals(services.photos(1)[0].id, id);
      }
      assert(!services.calls.includes("admin deleteAsset"));
      assertEquals((await check()).accepted, false);
    });
  }
});

Deno.test("an expired session stops the batch, and a new token resumes it", () =>
  bench(async ({ services, plan, run }) => {
    const url = services.addImage(dirty("target"));
    services.addSubmission(1, [url]);
    services.addSubmission(2, [url]);
    await plan();
    // It expires after the first association.
    services.before = ({ name }) => {
      if (name === "admin associateStagedAsset") {
        services.before = () => {
          services.validToken = "renewed";
          services.before = () => {};
        };
      }
    };
    const stopped = await run();
    assertEquals([stopped.completed, stopped.stopped], [
      0,
      "authentication_refused",
    ]);
    // Nothing is wrong with the photo itself.
    assertEquals(stopped.problems, {});
    services.currentToken = undefined;
    assertEquals((await run()).stopped, "credentials_missing");
    services.currentToken = "renewed";
    assertEquals((await run()).completed, 2);
    assertEquals([services.labels(1), services.labels(2)], [["target"], [
      "target",
    ]]);
  }));

// Concurrency ----------------------------------------------------------------

Deno.test("a submission that changed since the plan is not touched", async () => {
  const changes: [string, (services: Services) => void][] = [
    ["submission_not_pending", (s) => s.statuses.set(1, "accepted")],
    ["submission_missing", (s) => s.statuses.delete(1)],
    ["original_missing", (s) => s.rows.shift()],
    ["original_changed", (s) => s.rows[0].url += "?changed"],
  ];
  for (const [code, change] of changes) {
    await bench(async ({ services, plan, run, check }) => {
      const url = services.addImage(dirty("target"));
      services.addSubmission(1, [url, services.addImage(clean("other"))]);
      await plan();
      change(services);
      const before = structuredClone(services.rows);
      assertEquals((await run()).stopped, code);
      assertEquals(services.rows, before);
      assertEquals(mutations(services), []);
      assertEquals((await check()).accepted, false);
    });
  }
});

Deno.test("a rejected submission needs no repair", () =>
  bench(async ({ services, plan, run, check }) => {
    services.addSubmission(1, [services.addImage(dirty("target"))]);
    await plan();
    services.statuses.set(1, "rejected");
    assertEquals((await run()).by_state, { rejected: 1 });
    assertEquals(mutations(services), []);
    assertEquals((await check()).accepted, true);
    services.statuses.set(1, "pending");
    assertEquals((await check()).inconsistent, 1);
  }));

Deno.test("a submission that is gone is never counted as repaired", () =>
  bench(async ({ services, plan, run, accept, contest, settle, check }) => {
    const [id] = services.addSubmission(1, [services.addImage(dirty("A"))]);
    await plan();
    await run();
    await accept(1);
    services.statuses.delete(1);
    assertEquals((await check()).inconsistent, 1);
    await contest(1, id);
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: 1 })),
      "submission_missing",
    );
    await settle(1, id, { removed: "owner: deleted" });
    const final = await check();
    assertEquals([final.accepted, final.by_state], [true, { removed: 1 }]);
  }));

Deno.test("another session cannot make the batch lose or duplicate a photo", async () => {
  // The new photo is deleted right before the original would be.
  await bench(async ({ services, plan, run }) => {
    const [id] = services.addSubmission(1, [
      services.addImage(dirty("target")),
    ]);
    await plan();
    let downloads = 0;
    services.before = ({ name }) => {
      if (name === "download" && ++downloads === 2) {
        services.rows = services.rows.filter((row) => row.id === id);
      }
    };
    assertEquals((await run()).stopped, "replacement_missing");
    assertEquals(services.photos(1).map((row) => row.id), [id]);
  });
  // The new photo is deleted together with the original.
  await bench(async ({ services, plan, run, check, entries }) => {
    services.addSubmission(1, [services.addImage(dirty("target"))]);
    await plan();
    services.before = ({ name }) => {
      if (name === "admin deleteAsset") {
        services.rows.pop();
      }
    };
    assertEquals((await run()).stopped, "replacement_missing");
    assertEquals((await check()).accepted, false);
    assertEquals((await entries())[0].state, "verified");
  });
  // The place left by the original is taken before the copy arrives.
  await bench(async ({ services, plan, run, entries }) => {
    await scenarios[1].prepare(services);
    const extra = services.addImage(clean("extra"));
    await plan();
    let associations = 0;
    services.before = ({ name }) => {
      if (name === "admin associateStagedAsset" && ++associations === 2) {
        services.addSubmission(1, [extra]);
      }
    };
    assertEquals((await run()).stopped, "place_taken");
    assertEquals((await entries())[0].state, "replacing");
    // It goes first, whatever else is selected, until the place is free.
    assertEquals((await run({ submission: 99 })).stopped, "place_taken");
    services.rows.pop();
    assertEquals((await run()).completed, 1);
    assertEquals(services.labels(1), ["1", "2", "4", "5", "target"]);
  });
  // The submission is accepted while its photo is missing.
  await bench(async ({ services, plan, run, settle, entries }) => {
    await scenarios[2].prepare(services);
    await plan();
    services.before = ({ name }) => {
      if (
        name === "admin associateStagedAsset"
      ) services.statuses.set(1, "accepted");
    };
    assertEquals((await run()).stopped, "submission_not_pending");
    const [{ asset_id }] = await entries();
    assertEquals(
      await stopCode(() => settle(1, asset_id, { removed: "owner" })),
      "submission_accepted",
    );
  });
});

Deno.test("one command at a time uses a workspace", () =>
  bench(async ({ workspace }) => {
    let second = "";
    await withWorkspace(workspace, async () => {
      second = await stopCode(() =>
        withWorkspace(workspace, () => Promise.resolve())
      );
    });
    assertEquals(second, "workspace_in_use");
    await withWorkspace(workspace, () => Promise.resolve());
    await Deno.chmod(workspace, 0o755);
    assertEquals(
      await stopCode(() => withWorkspace(workspace, () => Promise.resolve())),
      "workspace_not_private",
    );
  }));

// Manifest and final reconciliation ------------------------------------------

Deno.test("a missing, damaged, edited or incompatible manifest stops everything", () =>
  bench(async ({ services, workspace, plan, run, check }) => {
    services.addSubmission(1, [services.addImage(dirty("target"))]);
    assertEquals(await stopCode(() => run()), "manifest_missing");
    await plan();
    const path = `${workspace}/manifest.json`;
    const text = await Deno.readTextFile(path);
    const damaged: [string, string][] = [
      ["manifest_corrupt", text.slice(0, -20)],
      ["manifest_corrupt", text.replace('"planned"', '"done"')],
      ["manifest_corrupt", '{"version":2}'],
      ["manifest_incompatible", text.replace('"version": 2', '"version": 1')],
      ["manifest_incompatible", "null"],
    ];
    for (const [code, value] of damaged) {
      await Deno.writeTextFile(path, value);
      assertEquals(await stopCode(() => run()), code);
      assertEquals(await stopCode(() => check()), code);
    }
    assertEquals(mutations(services), []);
  }));

Deno.test("an old copy of the manifest repeats no change", () =>
  bench(async ({ services, workspace, plan, run }) => {
    services.addSubmission(1, [services.addImage(dirty("target"))]);
    await plan();
    const path = `${workspace}/manifest.json`;
    const old = await Deno.readTextFile(path);
    await run();
    const rows = structuredClone(services.rows);
    const changes = mutations(services).length;
    await Deno.writeTextFile(path, old);
    assertEquals((await run()).stopped, "original_missing");
    assertEquals(services.rows, rows);
    assertEquals(mutations(services).length, changes);
  }));

Deno.test("a damaged saved original blocks the deletion", () =>
  bench(async ({ services, workspace, plan, run, entries }) => {
    await scenarios[1].prepare(services);
    await plan();
    services.before = async ({ name }) => {
      if (name !== "admin associateStagedAsset") return;
      const [{ original }] = await entries();
      await Deno.writeTextFile(`${workspace}/${original!.file}`, "damaged");
    };
    assertEquals((await run()).stopped, "saved_original_damaged");
    assertEquals(services.photos(1).length, 5);
    assert(!services.calls.includes("admin deleteAsset"));
  }));

Deno.test("the final check trusts the server, not the manifest", () =>
  bench(async ({ services, plan, run, accept, check, entries }) => {
    const url = services.addImage(dirty("target"));
    services.addSubmission(1, [url]);
    services.addSubmission(2, [url]);
    await plan();
    await run({ limit: 1 });
    const partial = await check();
    assertEquals([partial.accepted, partial.unresolved], [false, 1]);
    await run();
    await accept(2);
    assertEquals((await check()).accepted, true);
    // The submission lost its photo afterwards: the audit would not notice.
    const removed = services.rows.pop()!;
    assertEquals(await check(), {
      accepted: false,
      inconsistent: 1,
      originals: { saved: 2, without_original: 0, missing: 0 },
      entries: 2,
      unresolved: 0,
      to_compare: 0,
      by_state: { accepted: 2 },
      problems: {},
    });
    services.rows.push(removed);
    const [{ asset_id }] = await entries();
    services.rows.push({ ...removed, submission: 1, id: asset_id, url });
    assertEquals((await check()).inconsistent, 1);
  }));

Deno.test("a manual repair is settled only when the server confirms it", () =>
  bench(async (bench) => {
    const { services, workspace, plan, run, settle, check } = bench;
    const odd = `https://res.cloudinary.com/${cloud}/image/upload/v1/a.b.png`;
    const [id] = services.addSubmission(1, [odd]);
    await plan();
    assertEquals((await run({ retry: true })).stopped, "unsupported_reference");
    assertEquals(
      await stopCode(() => settle(1, 7, { removed: "owner" })),
      "entry_not_found",
    );
    services.rows = [];
    const [copy] = services.addSubmission(1, [services.addCopy("manual")]);
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: copy })),
      "original_not_saved",
    );
    assertEquals(
      await stopCode(() => bench.save(1, id)),
      "original_unavailable",
    );
    const file = `${workspace}/by-hand.png`;
    await Deno.writeTextFile(
      file,
      JSON.stringify({ label: "x", mime: "text/html" }),
    );
    assertEquals(
      await stopCode(() => bench.save(1, id, file)),
      "original_not_an_image",
    );
    await Deno.writeTextFile(file, JSON.stringify(dirty("manual")));
    await bench.save(1, id, file);
    await Deno.writeTextFile(file, JSON.stringify(dirty("other")));
    assertEquals(
      await stopCode(() => bench.save(1, id, file)),
      "original_differs",
    );
    services.rows = [];
    assertEquals(
      await stopCode(() => settle(1, id, {})),
      "replacement_or_removed_required",
    );
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: 9, removed: "x" })),
      "replacement_or_removed_required",
    );
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: 9 })),
      "replacement_missing",
    );
    const [raw, good] = services.addSubmission(1, [
      services.addImage(dirty("raw")),
      services.addCopy("manual"),
    ]);
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: raw })),
      "replacement_not_a_copy",
    );
    await settle(1, id, { replacement: good });
    // The copy is ready for the comparison, which nothing replaces.
    assertEquals((await check()).accepted, false);
    assertEquals(
      JSON.parse(
        await Deno.readTextFile(`${workspace}/copies/1-${id}.webp`),
      ).label,
      "manual",
    );
    await bench.accept(1);
    assertEquals((await check()).accepted, true);
    services.rows = [];
    assertEquals((await check()).accepted, false);
  }));

// Comparison by a person ------------------------------------------------------

for (const name of ["below the limit", "at the limit"]) {
  Deno.test(`a clean copy of the wrong picture is contested and corrected ${name}`, () =>
    bench(async (bench) => {
      const { services, workspace, plan, run, settle, check } = bench;
      services.addSubmission(2, [services.addImage(dirty("fine"))]);
      const [a] = services.addSubmission(1, [
        services.addImage(dirty("A")),
        ...(name === "at the limit"
          ? [1, 2, 3, 4].map((n) => services.addImage(clean(`${n}`)))
          : []),
      ]);
      await plan();
      services.strip = ({ label }) => ({ label: label === "A" ? "B" : label });
      assertEquals((await run()).completed, 2);
      const wrong = services.photos(1).at(-1)!;
      assertEquals(services.imageAt(wrong.url).label, "B");

      // Accepted by mistake, then refused: only that repair is open again.
      await bench.accept(2);
      assertEquals((await check()).accepted, true);
      assertEquals((await bench.contest(1, a)).by_state, {
        accepted: 1,
        contested: 1,
      });
      assertEquals(
        await stopCode(() => bench.contest(1, a)),
        "entry_not_closed",
      );
      assertEquals(await stopCode(() => bench.accept(1)), "count_mismatch");
      assertEquals((await check()).accepted, false);
      // The batch does not touch it, whatever it is told.
      const changes = mutations(services).length;
      assertEquals((await run({ retry: true, submission: 1 })).selected, 0);
      assertEquals(mutations(services).length, changes);

      // Neither the refused copy nor its presence can close it.
      assertEquals(
        await stopCode(() => settle(1, a, { replacement: wrong.id })),
        "earlier_copy_still_present",
      );
      const [right] = services.addSubmission(1, [services.addCopy("A")]);
      for (const how of [{ replacement: right }, { removed: "owner" }]) {
        assertEquals(
          await stopCode(() => settle(1, a, how)),
          "earlier_copy_still_present",
        );
      }
      services.rows = services.rows.filter(({ id }) => id !== wrong.id);
      assertEquals(
        await stopCode(() => settle(1, a, { replacement: wrong.id })),
        "replacement_missing",
      );

      // Interrupted at each request, it stays open and the original is there.
      for (const request of ["admin getById", "download"]) {
        for (const lost of ["lost_request", "lost_response"] as const) {
          once(services, request, lost);
          await stopCode(() => settle(1, a, { replacement: right }));
          const entry = (await bench.entries()).find(({ asset_id }) =>
            asset_id === a
          )!;
          assertEquals(entry.state, "contested");
          assertEquals(
            await hashOf(
              await Deno.readFile(`${workspace}/${entry.original!.file}`),
            ),
            entry.original!.sha256,
          );
          assertEquals((await check()).accepted, false);
        }
      }
      await settle(1, a, { replacement: right });
      assertEquals(
        await stopCode(() => settle(1, a, { replacement: right })),
        "entry_not_open",
      );
      assertEquals((await check()).accepted, false);
      await bench.accept(1);
      assertEquals((await check()).accepted, true);
      assertEquals(services.labels(2), ["fine"]);
      assertEquals(services.labels(1).at(-1), "A");
      assertEquals((await run({ retry: true })).selected, 0);
      assertEquals(mutations(services).length, changes);
    }));
}

Deno.test("a copy that a person adds never hides the one of the tool", () =>
  bench(async ({ services, plan, run, settle }) => {
    const [a] = services.addSubmission(1, [services.addImage(dirty("A"))]);
    await plan();
    services.strip = ({ label }) => ({ label, tags: { "IFD0:Artist": "x" } });
    assertEquals((await run()).stopped, "replacement_not_clean");
    services.rows = services.rows.filter(({ id }) => id !== a);
    const [manual] = services.addSubmission(1, [services.addCopy("A")]);
    assertEquals(
      await stopCode(() => settle(1, a, { replacement: manual })),
      "earlier_copy_still_present",
    );
  }));

// Originals ------------------------------------------------------------------

Deno.test("no manual repair is closed without its original", () =>
  bench(async (bench) => {
    const { services, workspace, plan, run, settle, check } = bench;
    // The server takes no TIFF. The tool keeps it before it says so.
    const [a, b] = services.addSubmission(1, [
      services.addImage({ ...dirty("A"), mime: "image/tiff" }),
      services.addImage(dirty("B")),
    ]);
    await plan();
    const tiff = services.rows[0].url.replace(/^.*\/v1\/|\.png$/g, "");
    assertEquals((await run({ limit: 1 })).stopped, "unsupported_format");
    const [entry] = await bench.entries();
    assertEquals(entry.original!.file, `originals/1-${a}.bin`);
    const path = `${workspace}/${entry.original!.file}`;

    services.rows = [];
    const [copyA, copyB] = services.addSubmission(1, [
      services.addCopy("A"),
      services.addCopy("B"),
    ]);
    // Lost or damaged on this machine: it comes back from its stored original.
    await Deno.writeTextFile(path, "damaged");
    assertEquals(
      await stopCode(() => settle(1, a, { replacement: copyA })),
      "saved_original_damaged",
    );
    await bench.save(1, a);
    await settle(1, a, { replacement: copyA });
    // Nobody had saved this one. Its old association is gone, not its file.
    for (const how of [{ replacement: copyB }, { removed: "owner" }]) {
      assertEquals(
        await stopCode(() => settle(1, b, how)),
        "original_not_saved",
      );
    }
    await bench.save(1, b);
    assertEquals(
      await stopCode(() =>
        settle(1, b, { replacement: copyB, withoutOriginal: "owner" })
      ),
      "original_is_saved",
    );
    await settle(1, b, { replacement: copyB });

    await Deno.remove(path);
    assertEquals(
      await stopCode(() => bench.accept(2)),
      "saved_original_damaged",
    );
    assertEquals((await bench.entries())[1].state, "done");
    await bench.save(1, a);
    await bench.accept(2);
    assertEquals((await check()).accepted, true);
    await Deno.remove(path);
    const final = await check();
    assertEquals([final.accepted, final.inconsistent, final.originals], [
      false,
      0,
      { saved: 1, without_original: 0, missing: 1 },
    ]);
    // A stored original that is gone too needs the owner, not silence.
    services.stored.delete(tiff);
    await bench.save(1, b);
    assertEquals(
      await stopCode(() => bench.save(1, a)),
      "original_unavailable",
    );
    await bench.contest(1, a);
    services.rows = services.rows.filter(({ id }) => id !== copyA);
    const [again] = services.addSubmission(1, [services.addCopy("A")]);
    // His decision is about the publication: nobody can compare this copy.
    const decision = "owner 2026-12-28: may be published";
    assertEquals(
      await stopCode(() =>
        settle(1, a, { replacement: again, withoutOriginal: decision })
      ),
      "original_needed_to_compare",
    );
    assertEquals((await bench.entries())[0].state, "contested");
    // An earlier version of the tool closed it, and could accept it.
    for (const state of ["done", "accepted"] as const) {
      const manifest = await loadManifest(workspace);
      Object.assign(manifest.entries[0], {
        state,
        without_original: decision,
        replacement: {
          id: again,
          url: services.rows.find(({ id }) => id === again)!.url,
        },
      });
      await saveManifest(workspace, manifest);
      if (state === "done") {
        assertEquals(
          await stopCode(() => bench.accept(1)),
          "saved_original_damaged",
        );
      }
      const refused = await check();
      assertEquals([refused.accepted, refused.originals], [
        false,
        { saved: 1, without_original: 0, missing: 1 },
      ]);
    }
    // The earlier decision does not replace the file for another copy either.
    await bench.contest(1, a);
    services.rows = services.rows.filter(({ id }) => id !== again);
    const [last] = services.addSubmission(1, [services.addCopy("A")]);
    assertEquals(
      await stopCode(() => settle(1, a, { replacement: last })),
      "saved_original_damaged",
    );
    services.rows = services.rows.filter(({ id }) => id !== last);
    await settle(1, a, { removed: "owner", withoutOriginal: decision });
    const excepted = await check();
    assertEquals([excepted.accepted, excepted.originals], [
      true,
      { saved: 1, without_original: 1, missing: 0 },
    ]);
  }));

// Private data ---------------------------------------------------------------

Deno.test("requests go to the known hosts only, and a redirect is not followed", () =>
  bench(async ({ services, plan, run }) => {
    services.addSubmission(1, [
      services.addImage(dirty("target")),
      "https://169.254.169.254/latest/meta-data",
      "http://user@res.cloudinary.com.example.org/test/image/upload/v1/x.png",
    ]);
    await plan();
    await run();
    assertEquals(
      new Set(services.urls.map((url) => new URL(url).host)),
      new Set([
        "res.cloudinary.com",
        "api.cloudinary.com",
        `${project}.supabase.co`,
      ]),
    );
  }).then(() =>
    bench(async ({ services, plan, run }) => {
      services.addSubmission(1, [services.addImage(dirty("target"))]);
      await plan();
      once(
        services,
        "download",
        new Response(null, {
          status: 302,
          headers: { Location: "https://example.org/" },
        }),
      );
      assertEquals((await run()).stopped, "download_failed");
      assertEquals(mutations(services), []);
    })
  ));

Deno.test("no output or file holds the token, and no output a private value", () =>
  bench(async ({ services, workspace, plan, run, check }) => {
    services.addSubmission(987654, [
      services.addImage(dirty("target")),
      services.addImage(dirty("SENTINEL")),
    ]);
    const output = [await plan()] as unknown[];
    once(services, "admin deleteAsset", "lost_response");
    output.push(await run(), await run(), await check(), services.logs);
    const text = JSON.stringify(output);
    for (const secret of [token, "SENTINEL", "987654", "http", "1001"]) {
      assert(!text.includes(secret), secret);
    }
    for await (const file of Deno.readDir(workspace)) {
      if (!file.isFile) continue;
      const content = await Deno.readTextFile(`${workspace}/${file.name}`);
      assert(!content.includes(token));
      assert(!content.includes("SENTINEL"));
    }
  }));

// Real inspection ------------------------------------------------------------

const ignore = Deno.permissions.querySync({ name: "run", command: "exiftool" })
  .state !== "granted";

/** A PNG with its text after the pixels, as found in production. */
async function pngWithLateText(): Promise<Uint8Array> {
  const png = await Deno.readFile(
    new URL("./fixtures/image_metadata/png_meta.png", import.meta.url),
  );
  const chunk = new TextEncoder().encode(
    "tEXtSpecialInstructions\0SENTINEL usage conditions",
  );
  const extra = new Uint8Array(chunk.length + 8);
  const view = new DataView(extra.buffer);
  view.setUint32(0, chunk.length - 4);
  extra.set(chunk, 4);
  view.setUint32(chunk.length + 4, crc32(chunk));
  const end = png.length - 12; // IEND
  return new Uint8Array([
    ...png.slice(0, end),
    ...extra,
    ...png.slice(end),
  ]);
}

Deno.test({
  name: "ExifTool gives the format and the size that a repair compares",
  ignore,
  fn: async () => {
    const record = await exifTool(await pngWithLateText());
    assertEquals(record["File:MIMEType"], "image/png");
    assertEquals(record["Composite:ImageSize"], "640 480");
    assert(String(record["ExifTool:Warning"]).includes("after PNG IDAT"));
    assertEquals(
      record["PNG:SpecialInstructions"],
      "SENTINEL usage conditions",
    );
  },
});

// The copy refused for the text of its ICC profile ----------------------------

const iccTexts = {
  "ICC_Profile:ProfileCopyright": "Google Inc. 2016",
  "ICC_Profile:ProfileDescription": "sRGB",
};

/** The photos accepted and to compare when a batch stopped on such a copy. */
const incidents = [
  { accepted: 1, done: 1 }, // the profile of Chromium
  { accepted: 53, done: 7 }, // the compact profile with the shortened size
  { accepted: 121, done: 4 }, // the XMP packet with the code of an AI picture
];

/**
 * A manifest with the format of the first release of the tool, written by hand:
 * 277 photos, of which these are accepted or to compare, the next one has its
 * stored copy refused as not clean, with both photos, and the others wait.
 */
async function refusedCopy(
  services: Services,
  workspace: string,
  { accepted, done }: { accepted: number; done: number },
) {
  const refused = accepted + done + 1;
  const copyOf = (submission: number) => ({
    id: 5000 + submission,
    url: services.addCopy(`copy ${submission}`),
  });
  const row = (submission: number, id: number, url: string) => ({
    id,
    submission,
    url,
    width: 640,
    height: 480,
    receipt: null,
  });
  const entries: Entry[] = [];
  for (let submission = 1; submission <= 277; submission++) {
    const asset_id = 100 + submission;
    const url = services.addImage(dirty(`photo ${submission}`));
    const entry: Entry = {
      submission_id: submission,
      asset_id,
      url,
      state: "planned",
      problem: null,
      known_ids: [asset_id],
    };
    services.statuses.set(submission, "pending");
    if (submission <= refused) {
      const bytes = services.stored.get(
        url.replace(/^.*\/v\d+\//, "").replace(".png", ""),
      )!.bytes;
      const file = `originals/${submission}-${asset_id}.png`;
      await Deno.mkdir(`${workspace}/originals`, { recursive: true });
      await Deno.writeFile(`${workspace}/${file}`, bytes);
      Object.assign(entry, {
        state: submission <= accepted
          ? "accepted"
          : submission < refused
          ? "done"
          : "associated",
        problem: submission === refused ? "replacement_not_clean" : null,
        original: {
          file,
          sha256: await hashOf(bytes),
          width: 640,
          height: 480,
          look_at: [],
        },
        receipt: {
          url: `https://res.cloudinary.com/${cloud}/image/upload/v1/` +
            `content_submissions/${await hashOf(bytes)}.webp`,
          width: 640,
          height: 480,
          mime_type: "image/webp",
          duration_seconds: null,
        },
        replacement: copyOf(submission),
      });
    }
    // The original is the first photo, so the cover.
    if (submission >= refused) {
      services.rows.push(row(submission, asset_id, url));
    }
    if (entry.replacement) {
      const { id, url } = entry.replacement;
      services.rows.push(row(submission, id, url));
    }
    entries.push(entry);
  }
  const body = {
    project,
    cloud,
    planned_at: "2026-12-28T08:00:00.000Z",
    entries,
  };
  await Deno.writeTextFile(
    `${workspace}/manifest.json`,
    JSON.stringify({
      version: 2,
      sha256: await hashOf(new TextEncoder().encode(JSON.stringify(body))),
      body,
    }),
  );
  return entries[refused - 1];
}

const retryOfRefused = (
  workspace: string,
  submission: number,
  ...options: string[]
) => [
  "run",
  workspace,
  "--project",
  project,
  "--submission",
  `${submission}`,
  "--limit",
  "1",
  "--retry",
  ...options,
];

for (const incident of incidents) {
  const { accepted, done } = incident;
  const planned = 277 - accepted - done - 1;
  Deno.test(`a refused copy is verified again, not made again, after ${accepted + done}`, () =>
    bench(async ({ services, workspace, entries, check }) => {
      const submission = accepted + done + 1;
      const refused = await refusedCopy(services, workspace, incident);
      const copy = services.stored.get(
        refused.replacement!.url.replace(/^.*\/v\d+\//, "").replace(
          ".webp",
          "",
        ),
      )!;
      const sanitized = copy.bytes;
      const withTags = (tags: Record<string, unknown>) =>
        new TextEncoder().encode(
          JSON.stringify({
            label: `copy ${submission}`,
            mime: "image/webp",
            tags,
          }),
        );
      const path = `${workspace}/manifest.json`;
      const manifest = await Deno.readTextFile(path);
      const before = await entries();
      const rows = structuredClone(services.rows);

      const dry = await main(
        retryOfRefused(workspace, submission),
        services.dependencies,
      );
      assertEquals(dry, {
        dry_run: true,
        project,
        selected: 1,
        actions: { verify_then_delete: 1 },
        entries: 277,
        unresolved: planned + 1,
        to_compare: done,
        by_state: { accepted, done, associated: 1, planned },
        problems: { replacement_not_clean: 1 },
      });
      // It comes first also when another submission is named, without --retry.
      const other = ["run", workspace, "--project", project, "--limit", "1"];
      assertEquals(
        await main([...other, "--submission", "277"], services.dependencies),
        dry,
      );
      assertEquals(services.calls, ["admin getById", "admin getById"]);
      assertEquals(await Deno.readTextFile(path), manifest);
      assertEquals(services.rows, rows);

      // The texts of a profile that nobody verified, and a failed download.
      for (
        const [prepare, stopped] of [
          [() => copy.bytes = withTags(iccTexts), "replacement_not_clean"],
          [
            () => once(services, "download", "lost_response"),
            "replacement_not_inspected",
          ],
        ] as const
      ) {
        prepare();
        services.calls = [];
        const result = await main(
          retryOfRefused(workspace, submission, "--execute"),
          services.dependencies,
        ) as Record<string, unknown>;
        assertEquals([result.completed, result.stopped], [0, stopped]);
        assertEquals(services.calls, ["admin getById", "download"]);
        assertEquals(services.rows, rows);
        assertEquals(await entries(), before);
        services.fault = () => undefined;
      }

      copy.bytes = sanitized;
      services.calls = [];
      const result = await main(
        retryOfRefused(workspace, submission, "--execute"),
        services.dependencies,
      );
      assertEquals(result, {
        dry_run: false,
        project,
        selected: 1,
        completed: 1,
        stopped: null,
        entries: 277,
        unresolved: planned,
        to_compare: done + 1,
        by_state: { accepted, done: done + 1, planned },
        problems: {},
      });
      // The copy is checked before the deletion, and nothing is uploaded or added.
      assertEquals(services.calls, [
        "admin getById",
        "download",
        "admin getById",
        "admin deleteAsset",
        "admin getById",
      ]);
      // Still pending, and the copy is now the only photo, so the cover.
      assertEquals(services.statuses.get(submission), "pending");
      assertEquals(services.photos(submission).map(({ id }) => id), [
        5000 + submission,
      ]);
      assertEquals(
        await Deno.readFile(
          `${workspace}/copies/${submission}-${100 + submission}.webp`,
        ),
        sanitized,
      );
      assertEquals(
        await entries(),
        before.with(submission - 1, {
          ...before[submission - 1],
          state: "done",
          problem: null,
        }),
      );
      const checked = await check();
      assertEquals([checked.accepted, checked.inconsistent], [false, 0]);
      assertEquals(checked.originals, {
        saved: submission,
        without_original: 0,
        missing: 0,
      });
    }));
}

for (const state of ["associated", "verified"] as const) {
  Deno.test(`the original stays on the server while its saved file is lost or damaged, from ${state}`, () =>
    bench(async ({ services, workspace, entries, save }) => {
      const submission = 126;
      const { asset_id, original } = await refusedCopy(services, workspace, {
        accepted: 121,
        done: 4,
      });
      if (state === "verified") {
        const manifest = await loadManifest(workspace);
        Object.assign(manifest.entries[submission - 1], {
          state,
          problem: null,
        });
        await saveManifest(workspace, manifest);
      }
      const before = await entries();
      const rows = structuredClone(services.rows);
      const file = `${workspace}/${original!.file}`;
      const retry = () =>
        main(
          retryOfRefused(workspace, submission, "--execute"),
          services.dependencies,
        ) as Promise<Record<string, unknown>>;

      for (
        const damage of [
          () => Deno.remove(file),
          () => Deno.writeTextFile(file, "damaged"),
        ]
      ) {
        await damage();
        const result = await retry();
        assertEquals([result.completed, result.stopped], [
          0,
          "saved_original_damaged",
        ]);
        assertEquals(mutations(services), []);
        assertEquals(services.rows, rows);
        // The copy was checked, and no other entry moved.
        assertEquals(
          await entries(),
          before.with(submission - 1, {
            ...before[submission - 1],
            state: "verified",
            problem: "saved_original_damaged",
          }),
        );
      }

      // The server still has it, so it can be saved again.
      await save(submission, asset_id);
      assertEquals((await entries())[submission - 1].original, original);

      // A lost answer to the deletion needs no file: nothing is left to lose.
      once(services, "admin deleteAsset", "lost_response");
      assertEquals((await retry()).stopped, "outcome_unknown");
      await Deno.remove(file);
      services.calls = [];
      assertEquals((await retry()).completed, 1);
      assertEquals(mutations(services), []);
      assertEquals((await entries())[submission - 1].state, "done");
      assertEquals(services.photos(submission).map(({ id }) => id), [
        5000 + submission,
      ]);
    }));
}

Deno.test("a planned photo that is clean now stops the batch and changes nothing", () =>
  bench(async ({ services, plan, run }) => {
    const url = services.addImage({ label: "a", tags: iccTexts });
    services.addSubmission(1, [url]);
    services.addSubmission(2, [services.addImage(dirty("b"))]);
    await plan();
    services.stored.get(url.replace(/^.*\/v\d+\//, "").replace(".png", ""))!
      .bytes = new TextEncoder().encode(JSON.stringify(clean("a")));
    assertEquals((await run()).stopped, "original_already_clean");
    assertEquals(mutations(services), []);
    // The others go on without it.
    const next = await run();
    assertEquals([next.completed, next.stopped], [1, null]);
    assertEquals(services.photos(1).map((photo) => photo.url), [url]);
  }));

Deno.test({
  name:
    "real ExifTool: a refused copy passes with its verified profile or packet",
  ignore,
  fn: async () => {
    const copies = [
      canvasWebp,
      webpWith([shortenedCompactProfile]),
      webpWith([], [["XMP ", xmpPacket()]]),
    ];
    for (const [index, bytes] of copies.entries()) {
      await bench(async ({ services, workspace, entries }) => {
        const refused = await refusedCopy(
          services,
          workspace,
          incidents[index],
        );
        const { submission_id: submission, replacement } = refused;
        // The synthetic canvas is 64x48, as this original.
        const manifest = await loadManifest(workspace);
        Object.assign(manifest.entries[submission - 1].original!, {
          width: 64,
          height: 48,
        });
        await saveManifest(workspace, manifest);
        services.stored.get(
          replacement!.url.replace(/^.*\/v\d+\//, "").replace(".webp", ""),
        )!.bytes = bytes as Uint8Array<ArrayBuffer>;
        const result = await main(
          retryOfRefused(workspace, submission, "--execute"),
          { ...services.dependencies, inspect: exifTool },
        ) as Record<string, unknown>;
        assertEquals([result.completed, result.stopped], [1, null]);
        assertEquals((await entries())[submission - 1].state, "done");
        assertEquals(services.photos(submission).map(({ id }) => id), [
          5000 + submission,
        ]);
        assertEquals(mutations(services), ["admin deleteAsset"]);
      });
    }
  },
});

Deno.test("only the pairs that a person compared are accepted, not as many others", () =>
  bench(async ({ services, plan, run, accept, contest, settle, entries }) => {
    const [a, b] = services.addSubmission(1, [
      services.addImage({ label: "A", tags: { "EXIF:Artist": "x" } }),
      services.addImage({ label: "B", tags: { "EXIF:Artist": "x" } }),
    ]);
    await plan();
    await run();
    const seen = openEntries(await entries());

    // After the comparison one copy is replaced: the number stays the same.
    await contest(1, a);
    const old = (await entries())[0].replacement!.id;
    services.rows = services.rows.filter(({ id }) => id !== old);
    const [other] = services.addSubmission(1, [services.addCopy("A")]);
    await settle(1, a, { replacement: other });
    assertEquals(await stopCode(() => accept(2, seen)), "pairs_mismatch");
    const lines = seen.split("\n");
    for (
      const list of ["", lines[0], [lines[0], lines[0]].join("\n")]
    ) {
      assertEquals(await stopCode(() => accept(2, list)), "pairs_mismatch");
    }
    assertEquals(
      (await entries()).map(({ asset_id, state }) => [asset_id, state]),
      [[a, "done"], [b, "done"]],
    );
    await accept(2);
    assertEquals((await entries()).map(({ state }) => state), [
      "accepted",
      "accepted",
    ]);
  }));
