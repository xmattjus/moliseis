/**
 * Sole authenticated write path for community content submissions.
 *
 * Request parsing is complete before the privileged store is constructed. The
 * store's `submit_content` RPC owns quota, idempotency, content, and asset
 * writes. Uploaded images are copied before it, once a read-only lookup has
 * ruled out a replay and an exhausted quota, and the copies are reserved: the
 * quota counts created submissions only, not the work of the failed ones.
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createClient,
  type SupabaseClient,
  type User,
} from "npm:@supabase/supabase-js@2.112.3";
import { corsHeaders } from "npm:@supabase/supabase-js@2.112.3/cors";

import type { Database } from "../_shared/database.types.ts";
import {
  assetCopyFailure,
  type CopiedSubmissionAsset,
  copySubmissionAsset,
} from "../_shared/submission_asset_copy.ts";
import {
  parseContentSubmission,
  readJsonBodyWithLimit,
  RequestBodyTooLargeError,
} from "./submission_validation.ts";
import {
  createSubmissionStore,
  type SubmissionStore,
  type SubmissionStoreResult,
} from "./submission_store.ts";

const JSON_HEADERS = { ...corsHeaders, "Content-Type": "application/json" };

type FailureOutcome =
  | "persistence_failed"
  | "invalid_outcome"
  | "asset_copy_failed"
  | "copy_limit_reached"
  | "copy_release_failed";

type FailureLog = (
  operation: "submit_content",
  outcome: FailureOutcome,
  ...reasons: string[]
) => void;

export type HandlerDependencies = {
  authenticate: (authorizationHeader: string) => Promise<User | null>;
  cloudName: string;
  copyAsset: (uploadUrl: string) => Promise<CopiedSubmissionAsset>;
  createStore: () => SubmissionStore;
  logFailure: FailureLog;
};

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function errorResponse(code: string, message: string, status = 400): Response {
  return jsonResponse({ code, message }, status);
}

export function validationErrorResponse(message: string): Response {
  return errorResponse("VALIDATION_ERROR", message, 400);
}

function logFailure(
  dependencies: HandlerDependencies,
  outcome: FailureOutcome,
  ...reasons: string[]
): void {
  try {
    dependencies.logFailure("submit_content", outcome, ...reasons);
  } catch {
    // Logging must not change the stable failure response.
  }
}

function persistenceFailure(
  dependencies: HandlerDependencies,
  outcome: "persistence_failed" | "invalid_outcome",
): Response {
  logFailure(dependencies, outcome);
  return errorResponse(
    "INTERNAL_ERROR",
    "Unable to save submission",
    500,
  );
}

function responseForResult(
  result: SubmissionStoreResult,
  dependencies: HandlerDependencies,
): Response {
  switch (result.outcome) {
    case "created":
      return jsonResponse(
        { submission_id: result.submissionId, replayed: false },
        201,
      );
    case "replayed":
      return jsonResponse(
        { submission_id: result.submissionId, replayed: true },
        200,
      );
    case "rate_limited":
      return errorResponse(
        "RATE_LIMIT_EXCEEDED",
        "Maximum 5 submissions per 24 hours exceeded",
        429,
      );
    default:
      return persistenceFailure(dependencies, "invalid_outcome");
  }
}

export function createHandler(
  dependencies: HandlerDependencies,
): (request: Request) => Promise<Response> {
  return async (request) => {
    if (request.method === "OPTIONS") {
      return Response.json({ ok: true }, { headers: corsHeaders });
    }
    if (request.method !== "POST") {
      return errorResponse(
        "METHOD_NOT_ALLOWED",
        `${request.method} is not allowed`,
        405,
      );
    }

    const bearerMatch = /^Bearer ([^\s,]+)$/.exec(
      request.headers.get("Authorization") ?? "",
    );
    if (!bearerMatch) {
      return errorResponse("UNAUTHORIZED", "Missing bearer token", 401);
    }

    let user: User | null;
    try {
      user = await dependencies.authenticate(bearerMatch[0]);
    } catch {
      return errorResponse("UNAUTHORIZED", "Invalid user token", 401);
    }
    if (!user) {
      return errorResponse("UNAUTHORIZED", "Invalid user token", 401);
    }

    let rawBody: unknown;
    try {
      rawBody = await readJsonBodyWithLimit(request);
    } catch (error) {
      if (error instanceof RequestBodyTooLargeError) {
        return validationErrorResponse("Request body too large");
      }
      return validationErrorResponse("Request body must be valid JSON");
    }
    const parsedSubmission = parseContentSubmission(
      rawBody,
      dependencies.cloudName,
    );
    if (!parsedSubmission.ok) {
      return validationErrorResponse(parsedSubmission.message);
    }

    const submission = parsedSubmission.value;
    try {
      const store = dependencies.createStore();
      let reservationId: number | undefined;
      if (submission.assets.length > 0) {
        const known = await store.findReplay({
          userId: user.id,
          clientSubmissionId: submission.client_submission_id,
        });
        if (known) return responseForResult(known, dependencies);

        const reservation = await store.reserveCopies({
          userId: user.id,
          images: submission.assets.length,
        });
        if (reservation.outcome !== "reserved") {
          logFailure(dependencies, "copy_limit_reached", reservation.outcome);
          return reservation.outcome === "user_limit"
            ? errorResponse(
              "RATE_LIMIT_EXCEEDED",
              "Too many image attempts, try again in one hour",
              429,
            )
            : errorResponse(
              "ASSET_COPY_UNAVAILABLE",
              "Unable to store an uploaded image, try again later",
              503,
            );
        }
        reservationId = reservation.reservationId;
      }

      const copies = await Promise.allSettled(
        submission.assets.map((asset) => dependencies.copyAsset(asset.url)),
      );
      const failures = copies.filter((copy) => copy.status === "rejected");
      if (failures.length > 0) {
        const { code, message, status, reasons } = assetCopyFailure(
          failures.map((failure) => failure.reason),
        );
        logFailure(dependencies, "asset_copy_failed", reasons);
        return errorResponse(code, message, status);
      }

      const result = await store.submit({
        userId: user.id,
        submission: {
          ...submission,
          assets: copies.flatMap((copy) =>
            copy.status === "fulfilled" ? [copy.value] : []
          ),
        },
      });
      if (reservationId !== undefined && result.outcome === "created") {
        try {
          await store.releaseCopies(reservationId);
        } catch {
          // The submission is committed; the reservation expires by itself.
          logFailure(dependencies, "copy_release_failed");
        }
      }
      return responseForResult(result, dependencies);
    } catch {
      return persistenceFailure(dependencies, "persistence_failed");
    }
  };
}

export function createProductionDependencies(): HandlerDependencies {
  const supabaseUrl = requiredEnv("SUPABASE_URL");
  const anonKey = requiredEnv("SUPABASE_ANON_KEY");
  const serviceRoleKey = requiredEnv("SUPABASE_SERVICE_ROLE_KEY");
  const cloudName = requiredEnv("CLOUDINARY_CLOUD_NAME");
  const cloudinary = {
    cloudName,
    apiKey: requiredEnv("CLOUDINARY_API_KEY"),
    apiSecret: requiredEnv("CLOUDINARY_API_SECRET"),
  };
  return {
    cloudName,
    copyAsset: (uploadUrl) => copySubmissionAsset(uploadUrl, cloudinary),
    authenticate: async (authorizationHeader) => {
      const userClient: SupabaseClient<Database> = createClient<Database>(
        supabaseUrl,
        anonKey,
        {
          global: { headers: { Authorization: authorizationHeader } },
          auth: { autoRefreshToken: false, persistSession: false },
        },
      );
      const { data, error } = await userClient.auth.getUser();
      return error ? null : data.user;
    },
    createStore: () => {
      const privilegedClient = createClient<Database>(
        supabaseUrl,
        serviceRoleKey,
        {
          auth: {
            persistSession: false,
            autoRefreshToken: false,
            detectSessionInUrl: false,
          },
        },
      );
      return createSubmissionStore(privilegedClient);
    },
    logFailure: (...details) => console.error(...details),
  };
}

if (import.meta.main) {
  Deno.serve(createHandler(createProductionDependencies()));
}
