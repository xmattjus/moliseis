/**
 * Destroys the Cloudinary images of submissions that no row references.
 *
 * Safe without locks or claims: since the second migration no new row can
 * reference an upload, and a copy gets its first reference within one hour of
 * its creation or never. So a candidate stays unreferenced forever, and a late
 * or repeated destroy can only reach that same dead image. Anything uncertain
 * is left to the next run, which starts again from a full listing.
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
/** 100 of the 500 Admin API calls per hour of the free plan. */
const MAX_LISTING_PAGES = 100;
/**
 * No new work starts after this. One more Cloudinary timeout of 20 seconds
 * still ends inside the 150 seconds that the platform allows on Free plans.
 */
const TIME_BUDGET_MS = 120_000;
const MAX_CONCURRENT_DESTROYS = 10;

type RunUpdate =
  Database["public"]["Tables"]["submission_image_cleanup_runs"]["Update"];

export interface CleanupStore {
  /** Returns the ID of the new run. */
  startRun(params: {
    dryRun: boolean;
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

/** Destroys only when the caller says so: anything omitted is a dry run. */
async function parseDryRun(request: Request): Promise<boolean | null> {
  try {
    const text = await request.text();
    const body: unknown = text.trim() ? JSON.parse(text) : {};
    if (typeof body !== "object" || body === null || Array.isArray(body)) {
      return null;
    }
    const { dry_run: dryRun = true } = body as Record<string, unknown>;
    return typeof dryRun === "boolean" ? dryRun : null;
  } catch {
    return null;
  }
}

async function runCleanup(
  dryRun: boolean,
  dependencies: HandlerDependencies,
): Promise<Record<string, unknown>> {
  const { now, logFailure } = dependencies;
  const startedAt = now();
  const withinBudget = (share = 1) =>
    now() - startedAt < TIME_BUDGET_MS * share;

  const store = dependencies.createStore();
  const runId = await store.startRun({
    dryRun,
    listingCapacity: MAX_LISTING_PAGES * BATCH_SIZE,
  });

  let complete = true;
  let pages = 0;
  const listed: CloudinaryListedImage[][] = [];
  for (const prefix of PREFIXES) {
    const listing = await dependencies.listImages({
      prefix,
      maxPages: MAX_LISTING_PAGES - pages,
      mayContinue: () => withinBudget(0.5),
    });
    pages += listing.pages;
    complete &&= listing.complete;
    listed.push(listing.images);
  }
  const listingMs = Math.round(now() - startedAt);

  const candidates = PREFIXES.map(() => 0);
  const destroyed = PREFIXES.map(() => 0);
  const queue: { publicId: string; prefix: number; order: number }[] = [];
  const images = listed.flatMap((found, prefix) =>
    found.map((image) => ({ ...image, prefix }))
  );
  for (let start = 0; start < images.length; start += BATCH_SIZE) {
    if (!withinBudget()) {
      complete = false;
      break;
    }
    const batch = images.slice(start, start + BATCH_SIZE);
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

  if (!dryRun) {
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
    ended_at: new Date().toISOString(),
  });
  return {
    run_id: runId,
    dry_run: dryRun,
    complete,
    listing_pages: pages,
    listing_ms: listingMs,
    duration_ms: Math.round(now() - startedAt),
    ...counts,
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
    const dryRun = await parseDryRun(request);
    if (dryRun === null) return jsonResponse({ code: "VALIDATION_ERROR" }, 400);

    try {
      const summary = await runCleanup(dryRun, dependencies);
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
    async startRun({ dryRun, listingCapacity }) {
      const { data, error } = await client
        .from("submission_image_cleanup_runs")
        .insert({ dry_run: dryRun, listing_capacity: listingCapacity })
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
