import type { SupabaseClient } from "npm:@supabase/supabase-js@2.112.3";

import type { Database, Json } from "../_shared/database.types.ts";
import type { CopiedSubmissionAsset } from "../_shared/submission_asset_copy.ts";
import {
  deltaAsJson,
  type ValidatedContentSubmission,
} from "./submission_validation.ts";

export type SubmissionStoreResult =
  | { outcome: "created"; submissionId: number }
  | { outcome: "replayed"; submissionId: number }
  | { outcome: "rate_limited" };

export type PersistedContentSubmission =
  & Omit<ValidatedContentSubmission, "assets">
  & { assets: CopiedSubmissionAsset[] };

export type CopyReservation =
  | { outcome: "reserved"; reservationId: number }
  | { outcome: "user_limit" | "global_limit" };

export interface SubmissionStore {
  /**
   * Answers without writing when the submission is already committed or the
   * quota is used up; null means that `submit` decides.
   */
  findReplay(params: {
    userId: string;
    clientSubmissionId: string;
  }): Promise<SubmissionStoreResult | null>;
  /**
   * Counts copies against the hourly limits before they are made. What is not
   * released, because no submission was created, counts for one hour.
   */
  reserveCopies(params: {
    userId: string;
    images: number;
  }): Promise<CopyReservation>;
  releaseCopies(reservationId: number): Promise<void>;
  submit(params: {
    userId: string;
    submission: PersistedContentSubmission;
  }): Promise<SubmissionStoreResult>;
}

export class SubmissionStoreError extends Error {
  constructor(override readonly cause: unknown) {
    super("Content submission store operation failed");
    this.name = "SubmissionStoreError";
  }
}

type SubmitContentArgs =
  Database["public"]["Functions"]["submit_content"]["Args"];

function parseResult(data: unknown): SubmissionStoreResult {
  if (!Array.isArray(data) || data.length !== 1) {
    throw new SubmissionStoreError(
      new Error("Submit content returned an invalid outcome row count"),
    );
  }

  const row = data[0];
  if (row === null || typeof row !== "object" || Array.isArray(row)) {
    throw new SubmissionStoreError(
      new Error("Submit content returned a non-object outcome row"),
    );
  }

  const { outcome, submission_id } = row as Record<string, unknown>;
  switch (outcome) {
    case "created":
    case "replayed":
      if (
        typeof submission_id !== "number" ||
        !Number.isSafeInteger(submission_id) ||
        submission_id <= 0
      ) {
        throw new SubmissionStoreError(
          new Error("Submit content returned an invalid submission ID"),
        );
      }
      return { outcome, submissionId: submission_id };
    case "rate_limited":
      if (submission_id !== null) {
        throw new SubmissionStoreError(
          new Error("Rate-limited submit content returned a submission ID"),
        );
      }
      return { outcome };
    default:
      throw new SubmissionStoreError(
        new Error("Submit content returned an unknown outcome"),
      );
  }
}

export function createSubmissionStore(
  client: SupabaseClient<Database>,
): SubmissionStore {
  return {
    async findReplay({ userId, clientSubmissionId }) {
      const { data, error } = await client.rpc(
        "find_content_submission_replay",
        { p_user_id: userId, p_client_submission_id: clientSubmissionId },
      );
      if (error) throw new SubmissionStoreError(error);
      if (Array.isArray(data) && data.length === 0) return null;
      const result = parseResult(data);
      if (result.outcome === "created") {
        throw new SubmissionStoreError(
          new Error("Submission replay lookup returned a created outcome"),
        );
      }
      return result;
    },
    async reserveCopies({ userId, images }) {
      const { data, error } = await client.rpc("reserve_submission_copies", {
        p_user_id: userId,
        p_images: images,
      });
      if (error) throw new SubmissionStoreError(error);
      const row = Array.isArray(data) && data.length === 1 ? data[0] : null;
      if (
        row?.outcome === "reserved" && Number.isSafeInteger(row.reservation_id)
      ) return { outcome: row.outcome, reservationId: row.reservation_id };
      if (row?.outcome === "user_limit" || row?.outcome === "global_limit") {
        return { outcome: row.outcome };
      }
      throw new SubmissionStoreError(
        new Error("Copy reservation returned an invalid outcome"),
      );
    },
    async releaseCopies(reservationId) {
      const { error } = await client.from("submission_copy_reservations")
        .delete().eq("id", reservationId);
      if (error) throw new SubmissionStoreError(error);
    },
    async submit({ userId, submission }): Promise<SubmissionStoreResult> {
      // `supabase gen types` currently renders nullable SQL function inputs as
      // non-null. The values remain deliberately null at runtime so the RPC,
      // rather than this transport boundary, owns its null-category mapping.
      const args = {
        p_user_id: userId,
        p_client_submission_id: submission.client_submission_id,
        p_city: submission.city,
        p_name: submission.name,
        p_description: submission.description,
        p_description_delta: deltaAsJson(submission.description_delta),
        p_latitude: submission.latitude,
        p_longitude: submission.longitude,
        p_address: submission.address,
        p_start_date: submission.start_date,
        p_end_date: submission.end_date,
        p_all_day: submission.all_day,
        p_category: submission.category,
        p_assets: submission.assets as Json,
      } as unknown as SubmitContentArgs;
      const { data, error } = await client.rpc("submit_content", args);
      if (error) throw new SubmissionStoreError(error);
      return parseResult(data);
    },
  };
}
