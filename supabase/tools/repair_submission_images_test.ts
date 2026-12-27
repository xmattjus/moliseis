import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import { crc32 } from "node:zlib";

import { exifTool } from "./audit_image_metadata.ts";
import {
  check,
  dryRun,
  type Entry,
  execute,
  loadManifest,
  main,
  parseExport,
  plan,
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
    how: { replacement?: number; removed?: boolean },
  ) => ReturnType<typeof settle>;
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
  // The replay of the server would return the original itself.
  name: "of an original stored under the name of its own bytes",
  prepare: async (services) => {
    const image = dirty("target");
    services.addSubmission(1, [
      services.addImage(image, await services.uploadName(image)),
    ]);
  },
  labels: ["target"],
  deletesFirst: true,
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
          assertEquals((await bench.check()).accepted, true, name);
        });
      }
      assert(requests > 8 && requests < 30);
      requests = Infinity;
    }
  });
}

Deno.test("the same photo of several submissions gets one copy in each", () =>
  bench(async ({ services, plan, run, check }) => {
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
    // One upload is enough for both.
    assertEquals(services.calls.filter((name) => name === "upload").length, 1);
    assertEquals((await check()).accepted, true);
  }));

Deno.test("a photo twice in a submission is never replaced by the same copy", () =>
  bench(async ({ services, plan, run, settle, check, entries }) => {
    const twice = services.addImage(dirty("twice"));
    const [, second] = services.addSubmission(1, [twice, twice]);
    await plan();
    const result = await run();
    assertEquals([result.completed, result.stopped], [
      1,
      "replay_of_another_photo",
    ]);
    assert(services.photos(1).some(({ id }) => id === second));
    // It waits for a person, and does not stop the other repairs.
    assertEquals((await run()).selected, 0);
    assertEquals(
      await stopCode(() => settle(1, second, { removed: true })),
      "original_still_present",
    );
    services.rows = services.rows.filter(({ id }) => id !== second);
    const copy = (await entries())[0].replacement!.id;
    assertEquals(
      await stopCode(() => settle(1, second, { replacement: copy })),
      "replay_of_another_photo",
    );
    await settle(1, second, { removed: true });
    assertEquals((await check()).accepted, true);
  }));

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
    assertEquals((await run()).stopped, "replay_of_another_photo");
    assertEquals(services.photos(1).length, 2);
    services.rows.shift();
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: copy.id })),
      "replay_of_another_photo",
    );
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
      services.strip = ({ label, size }) => ({ label, size });
      assertEquals((await run()).stopped, "size_changed");
      assertEquals(services.photos(1).length, 2);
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
    assertEquals((await run()).by_state, { settled: 1 });
    assertEquals(mutations(services), []);
    assertEquals((await check()).accepted, true);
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
      await stopCode(() => settle(1, asset_id, { removed: true })),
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
      ["manifest_corrupt", '{"version":1}'],
      ["manifest_incompatible", text.replace('"version": 1', '"version": 2')],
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
  bench(async ({ services, plan, run, check, entries }) => {
    const url = services.addImage(dirty("target"));
    services.addSubmission(1, [url]);
    services.addSubmission(2, [url]);
    await plan();
    await run({ limit: 1 });
    const partial = await check();
    assertEquals([partial.accepted, partial.unresolved], [false, 1]);
    await run();
    assertEquals((await check()).accepted, true);
    // The submission lost its photo afterwards: the audit would not notice.
    const removed = services.rows.pop()!;
    assertEquals(await check(), {
      accepted: false,
      inconsistent: 1,
      entries: 2,
      unresolved: 0,
      by_state: { done: 2 },
      problems: {},
    });
    services.rows.push(removed);
    const [{ asset_id }] = await entries();
    services.rows.push({ ...removed, submission: 1, id: asset_id, url });
    assertEquals((await check()).inconsistent, 1);
  }));

Deno.test("a manual repair is settled only when the server confirms it", () =>
  bench(async ({ services, plan, run, settle, check }) => {
    const odd = `https://res.cloudinary.com/${cloud}/image/upload/v1/a.b.png`;
    const [id] = services.addSubmission(1, [odd]);
    await plan();
    assertEquals((await run({ retry: true })).stopped, "unsupported_reference");
    assertEquals(
      await stopCode(() => settle(1, 7, { removed: true })),
      "entry_not_open",
    );
    services.rows = [];
    assertEquals(
      await stopCode(() => settle(1, id, {})),
      "replacement_or_removed_required",
    );
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: 9 })),
      "replacement_missing",
    );
    const [raw] = services.addSubmission(1, [
      services.addImage(dirty("raw")),
    ]);
    assertEquals(
      await stopCode(() => settle(1, id, { replacement: raw })),
      "replacement_not_a_copy",
    );
    const name = `submissions/${crypto.randomUUID()}`;
    const image = { label: "manual", mime: "image/webp" };
    const [copy] = services.addSubmission(1, [
      (services.addImage(image, name)).replace(".png", ".webp"),
    ]);
    await settle(1, id, { replacement: copy });
    assertEquals((await check()).accepted, true);
    services.rows = [];
    assertEquals((await check()).accepted, false);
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
