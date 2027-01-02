import type { SupabaseClient } from "npm:@supabase/supabase-js@2.112.3";

import type { Database, Json } from "../_shared/database.types.ts";
import type { CopiedSubmissionAsset } from "../_shared/submission_asset_copy.ts";
import type {
  FinalSubmissionStatusWire,
  PromotionTargetWire,
  ValidatedAdminSubmissionInput,
} from "./admin_submission_validation.ts";
import type { ValidatedSubmissionAsset } from "../submit-content/submission_validation.ts";

type ContentSubmissionRow =
  Database["public"]["Tables"]["content_submissions"]["Row"];
type SubmissionAssetRow =
  Database["public"]["Tables"]["submissions_assets"]["Row"];

export type SubmissionRecord = Pick<
  ContentSubmissionRow,
  | "id"
  | "city"
  | "name"
  | "description"
  | "description_delta"
  | "start_date"
  | "end_date"
  | "all_day"
  | "category"
  | "status"
  | "created_at"
  | "modified_at"
  | "latitude"
  | "longitude"
  | "promoted_place_id"
  | "promoted_event_id"
  | "external_event_record_id"
>;

export type SubmissionAssetRecord = Pick<
  SubmissionAssetRow,
  "id" | "url" | "width" | "height"
>;

export type AdminSubmissionCreateValues = ValidatedAdminSubmissionInput & {
  user_id: string;
  client_submission_id: string;
};

export type AdminSubmissionDetail = {
  submission: SubmissionRecord;
  assets: SubmissionAssetRecord[];
};
export type CreateStoreResult = {
  outcome: "created" | "replayed";
  detail: AdminSubmissionDetail;
};
export type AssociateStagedAssetStoreResult =
  | AddAssetStoreResult
  | { outcome: "replayed"; asset: SubmissionAssetRecord }
  | { outcome: "metadata_conflict" };
export type FindStagedAssociationStoreResult = Extract<
  AssociateStagedAssetStoreResult,
  { outcome: "replayed" | "metadata_conflict" }
>;

export type ChangeStatusStoreResult =
  | "updated"
  | "not_found"
  | "not_pending";

export type UpdateStoreResult =
  | { outcome: "updated"; submission: SubmissionRecord }
  | { outcome: "not_found" }
  | { outcome: "not_pending" }
  | { outcome: "start_date_required" }
  | { outcome: "submission_changed" };

export type AddAssetStoreResult =
  | { outcome: "created"; asset: SubmissionAssetRecord }
  | { outcome: "not_found" }
  | { outcome: "not_pending" }
  | { outcome: "limit_reached" };

export type DeleteAssetStoreResult =
  | "deleted"
  | "not_found"
  | "not_pending"
  | "asset_not_found";

export type PromoteStoreResult =
  | { outcome: "created"; target: PromotionTargetWire; entityId: number }
  | {
    outcome: "already_promoted";
    target: PromotionTargetWire;
    entityId: number;
  }
  | { outcome: "not_found" }
  | { outcome: "not_pending" }
  | { outcome: "invalid_name" }
  | { outcome: "coordinates_required" }
  | { outcome: "invalid_coordinates" }
  | { outcome: "city_not_found" }
  | { outcome: "place_has_event_dates" }
  | { outcome: "start_date_required" }
  | { outcome: "invalid_date_range" }
  | { outcome: "invalid_asset" }
  | { outcome: "asset_not_sanitized" }
  | { outcome: "category_required" }
  | { outcome: "assets_changed" };

export interface AdminSubmissionStore {
  list(): Promise<SubmissionRecord[]>;
  getById(id: number): Promise<AdminSubmissionDetail | null>;
  create(values: AdminSubmissionCreateValues): Promise<CreateStoreResult>;
  update(
    id: number,
    input: ValidatedAdminSubmissionInput,
    expectedModifiedAt: string,
  ): Promise<UpdateStoreResult>;
  changeStatus(params: {
    id: number;
    status: FinalSubmissionStatusWire;
    handledBy: string;
    modifiedAt: string;
  }): Promise<ChangeStatusStoreResult>;
  promote(params: {
    id: number;
    target: PromotionTargetWire;
    handledBy: string;
    /** The reviewed photos, or undefined when the app does not send them. */
    assetIds?: number[];
  }): Promise<PromoteStoreResult>;
  addAsset(
    submissionId: number,
    copy: CopiedSubmissionAsset,
  ): Promise<AddAssetStoreResult>;
  /** Null when the receipt has no association yet. Writes nothing. */
  findStagedAssociation(
    submissionId: number,
    receipt: ValidatedSubmissionAsset,
  ): Promise<FindStagedAssociationStoreResult | null>;
  associateStagedAsset(
    submissionId: number,
    receipt: ValidatedSubmissionAsset,
    copy: CopiedSubmissionAsset,
  ): Promise<AssociateStagedAssetStoreResult>;
  deleteAsset(
    submissionId: number,
    assetId: number,
  ): Promise<DeleteAssetStoreResult>;
}

export class AdminSubmissionStoreError extends Error {
  constructor(override readonly cause: unknown) {
    super("Admin submission store operation failed");
    this.name = "AdminSubmissionStoreError";
  }
}

export const SUBMISSION_SELECT =
  "id,city,name,description,description_delta,start_date,end_date,all_day,category,status,created_at,modified_at,latitude,longitude,promoted_place_id,promoted_event_id,external_event_record_id";
export const ASSET_SELECT = "id,url,width,height";

function throwOnError(error: unknown): void {
  if (error) throw new AdminSubmissionStoreError(error);
}

function parseAssociationResult(
  data: unknown,
): AssociateStagedAssetStoreResult {
  if (
    !Array.isArray(data) || data.length !== 1 || data[0] === null ||
    typeof data[0] !== "object"
  ) {
    throw new AdminSubmissionStoreError(
      new Error("Association returned no singleton outcome"),
    );
  }
  const { outcome, id, url, width, height } = data[0] as Record<
    string,
    unknown
  >;
  switch (outcome) {
    case "not_found":
    case "not_pending":
    case "limit_reached":
    case "metadata_conflict":
      if (id !== null || url !== null || width !== null || height !== null) {
        throw new AdminSubmissionStoreError(
          new Error("Association failure carried a payload"),
        );
      }
      return { outcome };
    case "created":
    case "replayed":
      if (
        !isPositiveSafeInteger(id) || typeof url !== "string" || url === "" ||
        !isPositiveSafeInteger(width) || !isPositiveSafeInteger(height)
      ) {
        throw new AdminSubmissionStoreError(
          new Error("Association returned incomplete row"),
        );
      }
      return { outcome, asset: { id, url, width, height } };
    default:
      throw new AdminSubmissionStoreError(
        new Error("Association returned unknown outcome"),
      );
  }
}

function isPositiveSafeInteger(value: unknown): value is number {
  return Number.isSafeInteger(value) && (value as number) > 0;
}

export function createAdminSubmissionStore(
  client: SupabaseClient<Database>,
): AdminSubmissionStore {
  return {
    async list(): Promise<SubmissionRecord[]> {
      const { data, error } = await client
        .from("content_submissions")
        .select(SUBMISSION_SELECT)
        .order("created_at", { ascending: false })
        .order("id", { ascending: false });
      throwOnError(error);
      return data ?? [];
    },

    async getById(id): Promise<AdminSubmissionDetail | null> {
      const { data: submission, error: submissionError } = await client
        .from("content_submissions")
        .select(SUBMISSION_SELECT)
        .eq("id", id)
        .maybeSingle();
      throwOnError(submissionError);
      if (!submission) return null;

      const { data: assets, error: assetsError } = await client
        .from("submissions_assets")
        .select(ASSET_SELECT)
        .eq("content_submission_id", id)
        .order("id", { ascending: true });
      throwOnError(assetsError);
      return { submission, assets: assets ?? [] };
    },

    async create(values): Promise<CreateStoreResult> {
      const { user_id, client_submission_id, ...input } = values;
      const { data, error } = await client.rpc("admin_create_submission", {
        p_user_id: user_id,
        p_client_submission_id: client_submission_id,
        p_input: input as Json,
      });
      throwOnError(error);
      const result = data?.[0];
      if (
        data?.length !== 1 || !result ||
        !["created", "replayed"].includes(result.outcome) ||
        !Number.isSafeInteger(result.submission_id) || result.submission_id <= 0
      ) {
        throw new AdminSubmissionStoreError(
          new Error("Create returned malformed replay outcome"),
        );
      }
      const detail = await this.getById(result.submission_id);
      if (!detail) {
        throw new AdminSubmissionStoreError(
          new Error("Created submission is unavailable"),
        );
      }
      return { outcome: result.outcome as "created" | "replayed", detail };
    },

    async update(
      id,
      input,
      expectedModifiedAt,
    ): Promise<UpdateStoreResult> {
      // Pending-only predicate: the guarded UPDATE itself is the race
      // protection against a concurrent promotion. Under READ COMMITTED it
      // blocks on the promoted row's lock, re-evaluates the status predicate
      // after the promote transaction commits, and matches zero rows, so an
      // accepted source can never diverge from its published entity.
      let update = client
        .from("content_submissions")
        .update({
          category: input.category,
          city: input.city,
          name: input.name,
          description: input.description,
          description_delta: input.description_delta,
          start_date: input.start_date,
          end_date: input.end_date,
          all_day: input.all_day,
          latitude: input.latitude,
          longitude: input.longitude,
        })
        .eq("id", id)
        .eq("status", "pending")
        .eq("modified_at", expectedModifiedAt);
      // An imported submission is always an Event and keeps its start date.
      if (input.start_date === null) {
        update = update.is("external_event_record_id", null);
      }
      const { data, error } = await update
        .select(SUBMISSION_SELECT)
        .maybeSingle();
      throwOnError(error);
      if (data) return { outcome: "updated", submission: data };

      // Classification only: distinguish missing/finalized rows from imported
      // pending rows whose Event discriminator blocked this write.
      const { data: existing, error: existingError } = await client
        .from("content_submissions")
        .select("id,status,external_event_record_id")
        .eq("id", id)
        .maybeSingle();
      throwOnError(existingError);
      if (!existing) return { outcome: "not_found" };
      if (
        existing.status === "pending" &&
        existing.external_event_record_id !== null && input.start_date === null
      ) return { outcome: "start_date_required" };
      return {
        outcome: existing.status === "pending"
          ? "submission_changed"
          : "not_pending",
      };
    },

    async changeStatus(
      { id, status, handledBy, modifiedAt },
    ): Promise<ChangeStatusStoreResult> {
      const { data, error } = await client
        .from("content_submissions")
        .update({ status, handled_by: handledBy, modified_at: modifiedAt })
        .eq("id", id)
        .eq("status", "pending")
        .select("id")
        .maybeSingle();
      throwOnError(error);
      if (data) return "updated";

      const { data: existing, error: existingError } = await client
        .from("content_submissions")
        .select("id")
        .eq("id", id)
        .maybeSingle();
      throwOnError(existingError);
      return existing ? "not_pending" : "not_found";
    },

    async promote(
      { id, target, handledBy, assetIds },
    ): Promise<PromoteStoreResult> {
      const { data, error } = await client.rpc(
        "promote_reviewed_content_submission",
        {
          p_submission_id: id,
          p_target: target,
          p_handled_by: handledBy,
          p_asset_ids: assetIds,
        },
      );
      throwOnError(error);

      // Generated database types declare entity_id/target_type non-null even
      // though domain-failure rows contain SQL NULLs. Runtime validation never
      // trusts that declaration. The RPC is a set-returning function whose
      // every code path returns exactly one row, so anything else is a
      // contract violation and fails closed instead of being interpreted.
      if (!Array.isArray(data) || data.length !== 1) {
        throw new AdminSubmissionStoreError(
          new Error(
            `Promotion returned ${
              data === null ? "null" : String(data.length)
            } outcome rows`,
          ),
        );
      }
      const row = data[0] as unknown;
      if (row === null || typeof row !== "object" || Array.isArray(row)) {
        throw new AdminSubmissionStoreError(
          new Error("Promotion returned a non-object outcome row"),
        );
      }
      const rowObject = row as Record<string, unknown>;
      const outcome = typeof rowObject.outcome === "string"
        ? rowObject.outcome
        : null;
      const targetType = rowObject.target_type;
      const entityId = rowObject.entity_id;

      switch (outcome) {
        case "created":
        case "already_promoted": {
          if (targetType !== "place" && targetType !== "event") {
            throw new AdminSubmissionStoreError(
              new Error(`Promotion returned an invalid target type`),
            );
          }
          if (
            typeof entityId !== "number" ||
            !Number.isSafeInteger(entityId) ||
            entityId <= 0
          ) {
            throw new AdminSubmissionStoreError(
              new Error("Promotion returned an invalid entity ID"),
            );
          }
          // A created result must match the requested target; any mismatch is
          // impossible legitimate data and fails closed. An already_promoted
          // result keeps the ACTUAL returned target so the handler can
          // distinguish same-target retries from conflicts.
          if (outcome === "created" && targetType !== target) {
            throw new AdminSubmissionStoreError(
              new Error(
                "Promotion created a target that differs from the request",
              ),
            );
          }
          return { outcome, target: targetType, entityId };
        }
        case "not_found":
        case "not_pending":
        case "invalid_name":
        case "coordinates_required":
        case "invalid_coordinates":
        case "city_not_found":
        case "place_has_event_dates":
        case "start_date_required":
        case "invalid_date_range":
        case "invalid_asset":
        case "asset_not_sanitized":
        case "category_required":
        case "assets_changed":
          // Domain failures carry no payload; populated payload fields on a
          // failure row are malformed data and fail closed.
          if (targetType !== null || entityId !== null) {
            throw new AdminSubmissionStoreError(
              new Error(
                `Promotion outcome ${outcome} unexpectedly carried a payload`,
              ),
            );
          }
          return { outcome };
        default:
          throw new AdminSubmissionStoreError(
            new Error("Promotion returned an unknown outcome"),
          );
      }
    },

    async addAsset(submissionId, copy): Promise<AddAssetStoreResult> {
      const { data, error } = await client.rpc("add_submission_assets", {
        p_submission_id: submissionId,
        p_assets: [copy] as Json,
      });
      throwOnError(error);
      const result = data?.[0];
      if (!result) {
        throw new AdminSubmissionStoreError(
          new Error("Asset insertion returned no outcome"),
        );
      }

      switch (result.outcome) {
        case "not_found":
          return { outcome: "not_found" };
        case "not_pending":
          return { outcome: "not_pending" };
        case "limit_reached":
          return { outcome: "limit_reached" };
        case "created":
          if (
            result.id === null ||
            result.url === null ||
            result.width === null ||
            result.height === null
          ) {
            throw new AdminSubmissionStoreError(
              new Error("Asset insertion returned incomplete row"),
            );
          }
          return {
            outcome: "created",
            asset: {
              id: result.id,
              url: result.url,
              width: result.width,
              height: result.height,
            },
          };
        default:
          throw new AdminSubmissionStoreError(
            new Error("Asset insertion returned an unknown outcome"),
          );
      }
    },

    async findStagedAssociation(
      submissionId,
      receipt,
    ): Promise<FindStagedAssociationStoreResult | null> {
      const { data, error } = await client.rpc("find_admin_submission_asset", {
        p_submission_id: submissionId,
        p_receipt: receipt as Json,
      });
      throwOnError(error);
      if (Array.isArray(data) && data.length === 0) return null;
      const result = parseAssociationResult(data);
      if (
        result.outcome !== "replayed" && result.outcome !== "metadata_conflict"
      ) {
        throw new AdminSubmissionStoreError(
          new Error("Association lookup returned an unexpected outcome"),
        );
      }
      return result;
    },

    async associateStagedAsset(
      submissionId,
      receipt,
      copy,
    ): Promise<AssociateStagedAssetStoreResult> {
      const { data, error } = await client.rpc(
        "add_admin_submission_asset_once",
        {
          p_submission_id: submissionId,
          p_asset: { ...copy, source_receipt: receipt } as Json,
        },
      );
      throwOnError(error);
      const result = parseAssociationResult(data);
      if (
        result.outcome === "created" &&
        (result.asset.url !== copy.url || result.asset.width !== copy.width ||
          result.asset.height !== copy.height)
      ) {
        throw new AdminSubmissionStoreError(
          new Error("Association created a row that differs from its copy"),
        );
      }
      return result;
    },

    async deleteAsset(submissionId, assetId): Promise<DeleteAssetStoreResult> {
      const { data, error } = await client.rpc("delete_submission_asset", {
        p_submission_id: submissionId,
        p_asset_id: assetId,
      });
      throwOnError(error);
      switch (data) {
        case "deleted":
        case "not_found":
        case "not_pending":
        case "asset_not_found":
          return data;
        default:
          throw new AdminSubmissionStoreError(
            new Error("Asset deletion returned an unknown outcome"),
          );
      }
    },
  };
}
