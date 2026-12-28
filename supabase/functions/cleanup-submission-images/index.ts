/**
 * Destroys the Cloudinary images of submissions that no row references.
 *
 * Needs no locks or claims to keep every associated photo: since the second
 * migration no new row can reference an upload, and a copy, whose name is never
 * reused, gets its first reference within one hour of its creation or never.
 *
 * An upload name is reused, because it is the hash of the file. Cloudinary
 * destroys by name, so a late destroy can also remove the same photo uploaded
 * again a moment before, whatever its age. That costs a new upload, not an
 * associated photo: the association answers `ASSET_UNAVAILABLE`.
 *
 * Anything uncertain is left to the next run, which lists everything again.
 *
 * Called by an operator-managed cron with a dedicated secret.
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createClient,
  type SupabaseClient,
} from "npm:@supabase/supabase-js@2.112.3";

import {
  attemptCloudinaryDestroy,
  type CloudinaryDestroyOutcome,
  type CloudinaryListedImage,
  listCloudinaryImages,
} from "../_shared/cloudinary.ts";
import type { Database } from "../_shared/database.types.ts";
import { safeEqual } from "../_shared/safe_equal.ts";

const PREFIXES = ["content_submissions/", "submissions/"] as const;
/** Listing pages, and reference checks, hold 500 images. */
const BATCH_SIZE = 500;
/**
 * For each prefix, so that a full one cannot hide the other. Both together are
 * 100 of the 500 Admin API calls per hour of the free plan.
 */
const MAX_LISTING_PAGES = 50;
/**
 * No new work starts after this. One more Cloudinary timeout of 20 seconds
 * still ends inside the 150 seconds that the platform allows on Free plans.
 */
const TIME_BUDGET_MS = 120_000;
const MAX_CONCURRENT_DESTROYS = 10;

type Mode = "manual" | "scheduled";

/** One listed image, named by a hash that is safe to send and to log. */
type Sample = { createdAt: string; publicIdSha256: string };

type CleanupRequest = { dryRun: boolean; mode: Mode; sample?: Sample };

type RunUpdate =
  Database["public"]["Tables"]["submission_image_cleanup_runs"]["Update"];

export interface CleanupStore {
  /** Returns the ID of the new run. */
  startRun(params: {
    dryRun: boolean;
    mode: Mode;
    listingCapacity: number;
  }): Promise<number>;
  /** Names past their grace period that no row references. */
  findUnreferenced(images: CloudinaryListedImage[]): Promise<string[]>;
  finishRun(id: number, values: RunUpdate): Promise<void>;
}

export type HandlerDependencies = {
  secret: string;
  /** Not called before the caller is authorized. */
  createStore: () => CleanupStore;
  listImages: (params: {
    prefix: string;
    maxPages: number;
    mayContinue: () => boolean;
  }) => ReturnType<typeof listCloudinaryImages>;
  destroyImage: (publicId: string) => Promise<CloudinaryDestroyOutcome>;
  /** Monotonic milliseconds. */
  now: () => number;
  random: () => number;
  logSummary: (summary: Record<string, unknown>) => void;
  logFailure: (operation: string) => void;
};

function jsonResponse(body: unknown, status = 200): Response {
  return Response.json(body, { status });
}

function parseSample(value: unknown): Sample | null {
  if (typeof value !== "object" || value === null) return null;
  const { created_at: createdAt, public_id_sha256: publicIdSha256 } =
    value as Record<string, unknown>;
  return typeof createdAt === "string" && createdAt !== "" &&
      typeof publicIdSha256 === "string" &&
      /^[0-9a-f]{64}$/.test(publicIdSha256)
    ? { createdAt, publicIdSha256 }
    : null;
}

/** Destroys only when the caller says so: anything omitted is a dry run. */
async function parseRequest(request: Request): Promise<CleanupRequest | null> {
  try {
    const text = await request.text();
    const body: unknown = text.trim() ? JSON.parse(text) : {};
    if (typeof body !== "object" || body === null || Array.isArray(body)) {
      return null;
    }
    const { dry_run: dryRun = true, mode = "manual", sample } = body as Record<
      string,
      unknown
    >;
    if (
      typeof dryRun !== "boolean" || (mode !== "manual" && mode !== "scheduled")
    ) return null;
    if (sample === undefined) return { dryRun, mode };
    const parsed = parseSample(sample);
    return parsed && { dryRun, mode, sample: parsed };
  } catch {
    return null;
  }
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

/** What this run decided about one image, without naming it. */
async function findSample(
  { createdAt, publicIdSha256 }: Sample,
  images: CloudinaryListedImage[],
  candidates: Set<string>,
): Promise<"candidate" | "not_candidate" | "not_listed"> {
  for (const image of images) {
    if (
      image.createdAt === createdAt &&
      await sha256(image.publicId) === publicIdSha256
    ) return candidates.has(image.publicId) ? "candidate" : "not_candidate";
  }
  return "not_listed";
}

async function runCleanup(
  { dryRun, mode, sample }: CleanupRequest,
  dependencies: HandlerDependencies,
): Promise<Record<string, unknown>> {
  const { now, logFailure } = dependencies;
  const startedAt = now();
  const withinBudget = (share = 1) =>
    now() - startedAt < TIME_BUDGET_MS * share;
  const elapsed = () => Math.ceil(now() - startedAt);

  const store = dependencies.createStore();
  const runId = await store.startRun({
    dryRun,
    mode,
    listingCapacity: MAX_LISTING_PAGES * BATCH_SIZE,
  });
  const startMs = elapsed();

  let complete = true;
  const pages: number[] = [];
  // Both deadlines count from the start of the run, so the capacity of a prefix
  // depends on what came before it: the runbook needs each time on its own.
  const listedAt = [startMs];
  const listed: CloudinaryListedImage[][] = [];
  for (const [index, prefix] of PREFIXES.entries()) {
    const listing = await dependencies.listImages({
      prefix,
      maxPages: MAX_LISTING_PAGES,
      // Half of the budget, and a part of it for each prefix.
      mayContinue: () => withinBudget(0.5 * (index + 1) / PREFIXES.length),
    });
    pages.push(listing.pages);
    listedAt.push(elapsed());
    complete &&= listing.complete;
    listed.push(listing.images);
  }

  const candidates = PREFIXES.map(() => 0);
  const destroyed = PREFIXES.map(() => 0);
  const queue: { publicId: string; prefix: number; order: number }[] = [];
  const images = listed.flatMap((found, prefix) =>
    found.map((image) => ({ ...image, prefix }))
  );
  const batches: { order: number; batch: typeof images }[] = [];
  for (let start = 0; start < images.length; start += BATCH_SIZE) {
    batches.push({
      order: dependencies.random(),
      batch: images.slice(start, start + BATCH_SIZE),
    });
  }
  // Random like the destroys below, so slow checks do not always skip the same.
  batches.sort((left, right) => left.order - right.order);
  for (const { batch } of batches) {
    if (!withinBudget()) {
      complete = false;
      break;
    }
    let unreferenced: Set<string>;
    try {
      unreferenced = new Set(
        await store.findUnreferenced(
          batch.map(({ publicId, createdAt }) => ({ publicId, createdAt })),
        ),
      );
    } catch {
      // Without an answer every image of the batch may be referenced.
      logFailure("reference_check");
      complete = false;
      continue;
    }
    for (const { publicId, prefix } of batch) {
      if (!unreferenced.has(publicId)) continue;
      candidates[prefix]++;
      queue.push({ publicId, prefix, order: dependencies.random() });
    }
  }

  const sampleOutcome = sample && await findSample(
    sample,
    images,
    new Set(queue.map(({ publicId }) => publicId)),
  );
  // The sample is what will prove this destruction. Without it, or with images
  // that nobody looked at, the operator did not authorize any destroy.
  const blocked = !dryRun && sampleOutcome !== undefined &&
    !(complete && sampleOutcome === "candidate");

  if (!dryRun && !blocked) {
    // Random, so destroys that keep failing cannot always use up the budget
    // before the same other images, nor one prefix before the other.
    queue.sort((left, right) => left.order - right.order);
    let next = 0;
    await Promise.all(
      Array.from({ length: MAX_CONCURRENT_DESTROYS }, async () => {
        while (next < queue.length && withinBudget()) {
          const { publicId, prefix } = queue[next++];
          const outcome = await dependencies.destroyImage(publicId);
          if (outcome === "ok" || outcome === "not_found") destroyed[prefix]++;
        }
      }),
    );
  }

  const counts = {
    uploads_listed: listed[0].length,
    uploads_kept: listed[0].length - candidates[0],
    uploads_destroyed: destroyed[0],
    uploads_undestroyed: candidates[0] - destroyed[0],
    copies_listed: listed[1].length,
    copies_kept: listed[1].length - candidates[1],
    copies_destroyed: destroyed[1],
    copies_undestroyed: candidates[1] - destroyed[1],
  };
  await store.finishRun(runId, {
    ...counts,
    complete,
    blocked,
    ended_at: new Date().toISOString(),
  });
  return {
    run_id: runId,
    dry_run: dryRun,
    mode,
    complete,
    blocked,
    start_ms: startMs,
    uploads_pages: pages[0],
    uploads_ms: listedAt[1] - listedAt[0],
    copies_pages: pages[1],
    copies_ms: listedAt[2] - listedAt[1],
    duration_ms: elapsed(),
    ...counts,
    ...(sampleOutcome && { sample: sampleOutcome }),
  };
}

export function createHandler(
  dependencies: HandlerDependencies,
): (request: Request) => Promise<Response> {
  return async (request) => {
    if (request.method !== "POST") {
      return jsonResponse({ code: "METHOD_NOT_ALLOWED" }, 405);
    }
    const secret = request.headers.get("x-cleanup-secret") ?? "";
    if (!safeEqual(secret, dependencies.secret)) {
      return jsonResponse({ code: "UNAUTHORIZED" }, 401);
    }
    const parsed = await parseRequest(request);
    if (parsed === null) return jsonResponse({ code: "VALIDATION_ERROR" }, 400);

    try {
      const summary = await runCleanup(parsed, dependencies);
      dependencies.logSummary(summary);
      return jsonResponse(summary);
    } catch {
      // The run row stays without an end, so the status check reports it.
      dependencies.logFailure("run");
      return jsonResponse({ code: "INTERNAL_ERROR" }, 500);
    }
  };
}

export function createCleanupStore(
  client: SupabaseClient<Database>,
): CleanupStore {
  return {
    async startRun({ dryRun, mode, listingCapacity }) {
      const { data, error } = await client
        .from("submission_image_cleanup_runs")
        .insert({ dry_run: dryRun, mode, listing_capacity: listingCapacity })
        .select("id")
        .single();
      if (error) throw error;
      return data.id;
    },
    async findUnreferenced(images) {
      const { data, error } = await client.rpc(
        "unreferenced_submission_images",
        {
          p_images: images.map(({ publicId, createdAt }) => ({
            public_id: publicId,
            created_at: createdAt,
          })),
        },
      ).abortSignal(AbortSignal.timeout(20_000));
      if (error) throw error;
      return data.map((row) => row.public_id);
    },
    async finishRun(id, values) {
      const { error } = await client
        .from("submission_image_cleanup_runs")
        .update(values)
        .eq("id", id);
      if (error) throw error;
    },
  };
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

export function createProductionDependencies(): HandlerDependencies {
  const config = {
    cloudName: requiredEnv("CLOUDINARY_CLOUD_NAME"),
    apiKey: requiredEnv("CLOUDINARY_API_KEY"),
    apiSecret: requiredEnv("CLOUDINARY_API_SECRET"),
  };
  const supabaseUrl = requiredEnv("SUPABASE_URL");
  const serviceRoleKey = requiredEnv("SUPABASE_SERVICE_ROLE_KEY");
  return {
    secret: requiredEnv("CLEANUP_SUBMISSION_IMAGES_CRON_SECRET"),
    createStore: () =>
      createCleanupStore(createClient<Database>(supabaseUrl, serviceRoleKey, {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
          detectSessionInUrl: false,
        },
      })),
    listImages: (params) => listCloudinaryImages({ ...params, config }),
    destroyImage: (publicId) => attemptCloudinaryDestroy({ publicId, config }),
    now: () => performance.now(),
    random: Math.random,
    logSummary: (summary) =>
      console.log("cleanup-submission-images", JSON.stringify(summary)),
    logFailure: (operation) =>
      console.error("cleanup-submission-images failed", operation),
  };
}

if (import.meta.main) {
  Deno.serve(createHandler(createProductionDependencies()));
}
