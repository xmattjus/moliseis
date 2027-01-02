import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createClient,
  type SupabaseClient,
  type User,
} from "npm:@supabase/supabase-js@2.112.3";
import { corsHeaders } from "npm:@supabase/supabase-js@2.112.3/cors";

import { parseCloudinaryUploadSource } from "../_shared/cloudinary.ts";
import type { Database, Json } from "../_shared/database.types.ts";
import {
  assetCopyFailure,
  type CopiedSubmissionAsset,
  copySubmissionAsset,
} from "../_shared/submission_asset_copy.ts";
import {
  readJsonBodyWithLimit,
  RequestBodyTooLargeError,
} from "../submit-content/submission_validation.ts";
import {
  type AdminSubmissionStore,
  AdminSubmissionStoreError,
  type AssociateStagedAssetStoreResult,
  createAdminSubmissionStore,
  type PromoteStoreResult,
  type SubmissionAssetRecord,
  type SubmissionRecord,
} from "./admin_submission_store.ts";
import {
  type ContentCategoryWire,
  type FinalSubmissionStatusWire,
  parseAdminContentSubmissionsRequest,
  type PromotionTargetWire,
} from "./admin_submission_validation.ts";

type AdminSubmissionAssetWire = {
  id: number;
  url: string;
  width: number;
  height: number;
};

type AdminSubmissionWire = {
  id: number;
  city: string;
  name: string;
  description: string | null;
  description_delta: Json | null;
  all_day: boolean;
  start_date: string | null;
  end_date: string | null;
  category: ContentCategoryWire;
  status: "pending" | "accepted" | "rejected";
  created_at: string;
  modified_at: string;
  latitude: number | null;
  longitude: number | null;
  promoted_place_id: number | null;
  promoted_event_id: number | null;
  external_event_record_id: number | null;
  assets: AdminSubmissionAssetWire[];
};

export type HandlerDependencies = {
  authenticate: (authorizationHeader: string) => Promise<User | null>;
  cloudName: string;
  copyAsset: (uploadUrl: string) => Promise<CopiedSubmissionAsset>;
  createStore: () => AdminSubmissionStore;
  nowIso: () => string;
};

type NamedOrLegacyKeyInput = {
  namedKeysJson: string | null | undefined;
  legacyKey: string | null | undefined;
  keyName: "default";
};

const JSON_HEADERS = {
  ...corsHeaders,
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Content-Type": "application/json; charset=utf-8",
};

function jsonResponse(
  body: unknown,
  status = 200,
  extraHeaders: HeadersInit = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...JSON_HEADERS, ...extraHeaders },
  });
}

function errorResponse(
  code: string,
  message: string,
  status: number,
  extraHeaders: HeadersInit = {},
): Response {
  return jsonResponse({ code, message }, status, extraHeaders);
}

function toAssetWire(asset: SubmissionAssetRecord): AdminSubmissionAssetWire {
  return {
    id: asset.id,
    url: asset.url,
    width: asset.width,
    height: asset.height,
  };
}

function promotionResponse(
  result: PromoteStoreResult,
  requestedTarget: PromotionTargetWire,
): Response {
  switch (result.outcome) {
    case "created":
      // Store-level fail-closed validation guarantees a created target equals
      // the requested one.
      return jsonResponse({
        promotion: {
          target_type: result.target,
          entity_id: result.entityId,
        },
      });
    case "already_promoted":
      // Same-target retry is idempotent success; a different target means the
      // submission was published as the other kind and is a conflict.
      if (result.target !== requestedTarget) {
        return errorResponse(
          "PROMOTION_TARGET_CONFLICT",
          "The submission was already promoted with another target.",
          409,
        );
      }
      return jsonResponse({
        promotion: {
          target_type: result.target,
          entity_id: result.entityId,
        },
      });
    case "not_found":
      return errorResponse("NOT_FOUND", "Submission not found.", 404);
    case "not_pending":
      return errorResponse(
        "INVALID_STATUS_TRANSITION",
        "Only pending submissions can be promoted.",
        409,
      );
    case "invalid_name":
      return errorResponse(
        "PROMOTION_INVALID_NAME",
        "The submission name is not publishable.",
        422,
      );
    case "coordinates_required":
      return errorResponse(
        "PROMOTION_COORDINATES_REQUIRED",
        "The submission requires coordinates to be published.",
        422,
      );
    case "invalid_coordinates":
      return errorResponse(
        "PROMOTION_INVALID_COORDINATES",
        "The submission coordinates are out of range.",
        422,
      );
    case "city_not_found":
      return errorResponse(
        "PROMOTION_CITY_NOT_FOUND",
        "The submission city does not match an available locality.",
        422,
      );
    case "place_has_event_dates":
      return errorResponse(
        "PROMOTION_PLACE_HAS_EVENT_DATES",
        "A submission with event dates cannot be published as a place.",
        422,
      );
    case "start_date_required":
      return errorResponse(
        "PROMOTION_START_DATE_REQUIRED",
        "An event publication requires a start date.",
        422,
      );
    case "invalid_date_range":
      return errorResponse(
        "PROMOTION_INVALID_DATE_RANGE",
        "The event end date must not precede its start date.",
        422,
      );
    case "invalid_asset":
      return errorResponse(
        "PROMOTION_INVALID_ASSET",
        "A submission asset violates publication requirements.",
        422,
      );
    case "asset_not_sanitized":
      return errorResponse(
        "PROMOTION_ASSET_NOT_SANITIZED",
        "A submission image may still contain personal metadata.",
        422,
      );
    case "category_required":
      return errorResponse(
        "PROMOTION_CATEGORY_REQUIRED",
        "The submission requires a category before publication.",
        422,
      );
    case "assets_changed":
      return errorResponse(
        "PROMOTION_ASSETS_CHANGED",
        "The submission photos are not the reviewed ones.",
        409,
      );
  }
}

function toSubmissionWire(
  submission: SubmissionRecord,
  assets: SubmissionAssetRecord[] = [],
): AdminSubmissionWire {
  return {
    id: submission.id,
    city: submission.city,
    name: submission.name,
    description: submission.description,
    description_delta: submission.description_delta,
    all_day: submission.all_day,
    start_date: submission.start_date,
    end_date: submission.end_date,
    category: submission.category,
    status: submission.status,
    created_at: submission.created_at,
    modified_at: submission.modified_at,
    latitude: submission.latitude,
    longitude: submission.longitude,
    promoted_place_id: submission.promoted_place_id,
    promoted_event_id: submission.promoted_event_id,
    external_event_record_id: submission.external_event_record_id,
    assets: assets.map(toAssetWire),
  };
}

export function requireTrimmedValue(
  value: string | null | undefined,
  name: string,
): string {
  const trimmedValue = value?.trim();
  if (!trimmedValue) {
    throw new Error(`Missing required configuration value: ${name}`);
  }
  return trimmedValue;
}

export function resolveNamedOrLegacyKey({
  namedKeysJson,
  legacyKey,
  keyName,
}: NamedOrLegacyKeyInput): string {
  const trimmedNamedKeys = namedKeysJson?.trim();
  if (!trimmedNamedKeys) return requireTrimmedValue(legacyKey, "legacy key");

  let parsed: unknown;
  try {
    parsed = JSON.parse(trimmedNamedKeys);
  } catch {
    throw new Error("Named key map must be valid JSON");
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    throw new Error("Named key map must be a JSON object");
  }
  const value = (parsed as Record<string, unknown>)[keyName];
  if (typeof value !== "string" || !value.trim()) {
    throw new Error(`Named key map requires a non-empty ${keyName} key`);
  }
  return value.trim();
}

export function createHandler(
  dependencies: HandlerDependencies,
): (request: Request) => Promise<Response> {
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") return jsonResponse({ ok: true });
    if (request.method !== "POST") {
      return errorResponse(
        "METHOD_NOT_ALLOWED",
        "Only POST requests are allowed.",
        405,
        { Allow: "POST, OPTIONS" },
      );
    }

    try {
      const bearerMatch = /^Bearer ([^\s,]+)$/.exec(
        request.headers.get("Authorization") ?? "",
      );
      if (!bearerMatch) {
        return errorResponse(
          "UNAUTHORIZED",
          "Authentication is required.",
          401,
        );
      }
      const authorizationHeader = bearerMatch[0];
      const user = await dependencies.authenticate(authorizationHeader);
      if (!user) {
        return errorResponse(
          "UNAUTHORIZED",
          "Authentication is required.",
          401,
        );
      }
      if (user.is_anonymous === true) {
        return errorResponse(
          "ADMIN_REQUIRED",
          "Administrator access is required.",
          403,
        );
      }
      if (user.app_metadata?.admin !== true) {
        return errorResponse(
          "ADMIN_REQUIRED",
          "Administrator access is required.",
          403,
        );
      }

      let rawBody: unknown;
      try {
        rawBody = await readJsonBodyWithLimit(request);
      } catch (error) {
        if (error instanceof RequestBodyTooLargeError) {
          return errorResponse(
            "REQUEST_TOO_LARGE",
            "Request body exceeds 131072 bytes.",
            413,
          );
        }
        return errorResponse(
          "INVALID_JSON",
          "Request body must be valid JSON.",
          400,
        );
      }
      const parsed = parseAdminContentSubmissionsRequest(rawBody);
      if (!parsed.ok) {
        return errorResponse("VALIDATION_ERROR", parsed.message, 400);
      }

      if (
        (parsed.value.operation === "addAsset" ||
          parsed.value.operation === "associateStagedAsset") &&
        !parseCloudinaryUploadSource(
          parsed.value.asset.url,
          dependencies.cloudName,
        )
      ) {
        return errorResponse(
          "VALIDATION_ERROR",
          "asset url is not valid",
          400,
        );
      }

      const store = dependencies.createStore();
      switch (parsed.value.operation) {
        case "list": {
          const submissions = await store.list();
          return jsonResponse({
            submissions: submissions.map((submission) =>
              toSubmissionWire(submission)
            ),
          });
        }
        case "getById": {
          const result = await store.getById(parsed.value.submission_id);
          if (!result) {
            return errorResponse("NOT_FOUND", "Submission not found.", 404);
          }
          return jsonResponse({
            submission: toSubmissionWire(result.submission, result.assets),
          });
        }
        case "create": {
          const result = await store.create({
            ...parsed.value.input,
            user_id: user.id,
            client_submission_id: parsed.value.client_submission_id,
          });
          return jsonResponse({
            outcome: result.outcome,
            submission: toSubmissionWire(
              result.detail.submission,
              result.detail.assets,
            ),
          });
        }
        case "update": {
          const result = await store.update(
            parsed.value.submission_id,
            parsed.value.input,
            parsed.value.expected_modified_at,
          );
          if (result.outcome === "not_found") {
            return errorResponse("NOT_FOUND", "Submission not found.", 404);
          }
          if (result.outcome === "not_pending") {
            return errorResponse(
              "INVALID_STATUS_TRANSITION",
              "Only pending submissions can be changed.",
              409,
            );
          }
          if (result.outcome === "submission_changed") {
            return errorResponse(
              "SUBMISSION_CHANGED",
              "Submission changed since its exact field version was loaded.",
              409,
            );
          }
          if (result.outcome === "start_date_required") {
            return errorResponse(
              "START_DATE_REQUIRED",
              "Imported submissions require an Event start date.",
              422,
            );
          }
          return jsonResponse({
            submission: toSubmissionWire(result.submission),
          });
        }
        case "changeStatus": {
          const result = await store.changeStatus({
            id: parsed.value.submission_id,
            status: parsed.value.status,
            handledBy: user.id,
            modifiedAt: dependencies.nowIso(),
          });
          if (result === "not_found") {
            return errorResponse("NOT_FOUND", "Submission not found.", 404);
          }
          if (result === "not_pending") {
            return errorResponse(
              "INVALID_STATUS_TRANSITION",
              "Only pending submissions can be moderated.",
              409,
            );
          }
          return jsonResponse({ ok: true, status: parsed.value.status });
        }
        case "promote": {
          const result = await store.promote({
            id: parsed.value.submission_id,
            target: parsed.value.target,
            // The authenticated administrator is always the handler; a
            // client-supplied handled_by is never trusted.
            handledBy: user.id,
            assetIds: parsed.value.asset_ids,
          });
          return promotionResponse(result, parsed.value.target);
        }
        case "addAsset":
        case "associateStagedAsset": {
          const { operation, submission_id, asset } = parsed.value;
          const staged = operation === "associateStagedAsset";
          let result: AssociateStagedAssetStoreResult | null = staged
            ? await store.findStagedAssociation(submission_id, asset)
            : null;
          if (!result) {
            let copy: CopiedSubmissionAsset;
            try {
              copy = await dependencies.copyAsset(asset.url);
            } catch (error) {
              const { code, message, status, reasons } = assetCopyFailure([
                error,
              ]);
              console.error(
                "admin-content-submissions copy failed",
                code,
                reasons,
              );
              return errorResponse(code, message, status);
            }
            result = staged
              ? await store.associateStagedAsset(submission_id, asset, copy)
              : await store.addAsset(submission_id, copy);
          }
          if (result.outcome === "not_found") {
            return errorResponse("NOT_FOUND", "Submission not found.", 404);
          }
          if (result.outcome === "not_pending") {
            return errorResponse(
              "INVALID_STATUS_TRANSITION",
              "Only pending submissions can be changed.",
              409,
            );
          }
          if (result.outcome === "limit_reached") {
            return errorResponse(
              "ASSET_LIMIT_REACHED",
              "A submission can have at most five assets.",
              409,
            );
          }
          if (result.outcome === "metadata_conflict") {
            return errorResponse(
              "ASSET_METADATA_CONFLICT",
              "The uploaded URL already has different metadata.",
              409,
            );
          }
          return jsonResponse({
            ...(staged ? { outcome: result.outcome } : {}),
            asset: toAssetWire(result.asset),
          });
        }
        case "deleteAsset": {
          const result = await store.deleteAsset(
            parsed.value.submission_id,
            parsed.value.asset_id,
          );
          if (result === "not_found") {
            return errorResponse("NOT_FOUND", "Submission not found.", 404);
          }
          if (result === "asset_not_found") {
            return errorResponse("ASSET_NOT_FOUND", "Asset not found.", 404);
          }
          if (result === "not_pending") {
            return errorResponse(
              "INVALID_STATUS_TRANSITION",
              "Only pending submissions can be changed.",
              409,
            );
          }
          return jsonResponse({ ok: true });
        }
      }
    } catch (error) {
      console.error("admin-content-submissions request failed", error);
      if (error instanceof AdminSubmissionStoreError) {
        return errorResponse(
          "DATABASE_ERROR",
          "The submission database operation failed.",
          500,
        );
      }
      return errorResponse("INTERNAL_ERROR", "Unexpected server error.", 500);
    }
  };
}

export function createProductionDependencies(): HandlerDependencies {
  const supabaseUrl = requireTrimmedValue(
    Deno.env.get("SUPABASE_URL"),
    "SUPABASE_URL",
  );
  const publishableKey = resolveNamedOrLegacyKey({
    namedKeysJson: Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"),
    legacyKey: Deno.env.get("SUPABASE_ANON_KEY"),
    keyName: "default",
  });
  const privilegedKey = resolveNamedOrLegacyKey({
    namedKeysJson: Deno.env.get("SUPABASE_SECRET_KEYS"),
    legacyKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
    keyName: "default",
  });

  const cloudinary = {
    cloudName: requireTrimmedValue(
      Deno.env.get("CLOUDINARY_CLOUD_NAME"),
      "CLOUDINARY_CLOUD_NAME",
    ),
    apiKey: requireTrimmedValue(
      Deno.env.get("CLOUDINARY_API_KEY"),
      "CLOUDINARY_API_KEY",
    ),
    apiSecret: requireTrimmedValue(
      Deno.env.get("CLOUDINARY_API_SECRET"),
      "CLOUDINARY_API_SECRET",
    ),
  };

  return {
    cloudName: cloudinary.cloudName,
    copyAsset: (uploadUrl) => copySubmissionAsset(uploadUrl, cloudinary),
    authenticate: async (authorizationHeader) => {
      const userClient: SupabaseClient<Database> = createClient<Database>(
        supabaseUrl,
        publishableKey,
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
        privilegedKey,
        {
          auth: {
            persistSession: false,
            autoRefreshToken: false,
            detectSessionInUrl: false,
          },
        },
      );
      return createAdminSubmissionStore(privilegedClient);
    },
    nowIso: () => new Date().toISOString(),
  };
}

if (import.meta.main) {
  Deno.serve(createHandler(createProductionDependencies()));
}
