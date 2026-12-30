import {
  CloudinaryAssetUnavailableError,
  type CloudinaryConfig,
  CloudinaryCopyUnavailableError,
  CloudinaryUploadError,
  copyCloudinaryUpload,
  parseCloudinaryUploadSource,
} from "./cloudinary.ts";

/** The asset persisted for an app upload: its server copy, never the upload. */
export type CopiedSubmissionAsset = {
  url: string;
  width: number;
  height: number;
  mime_type: "image/webp";
  duration_seconds: null;
  copy_created_at: string;
};

export async function copySubmissionAsset(
  uploadUrl: string,
  config: CloudinaryConfig,
): Promise<CopiedSubmissionAsset> {
  const source = parseCloudinaryUploadSource(uploadUrl, config.cloudName);
  if (!source) throw new Error("Asset url is not an app upload");
  const copy = await copyCloudinaryUpload({ source, config });
  return {
    url: copy.url,
    width: copy.width,
    height: copy.height,
    mime_type: copy.mimeType,
    duration_seconds: null,
    copy_created_at: copy.createdAt,
  };
}

function failureReason(error: unknown): string {
  const sourceMissing = error instanceof CloudinaryAssetUnavailableError;
  if (!sourceMissing && !(error instanceof CloudinaryCopyUnavailableError)) {
    return "unexpected";
  }
  const reason = error.cause instanceof CloudinaryUploadError
    ? error.cause.reason
    : "unexpected";
  if (sourceMissing) return `${reason}+source_missing`;
  return error.sourceLookupFailed ? `${reason}+source_lookup_failed` : reason;
}

/**
 * Only a proven absence is `ASSET_UNAVAILABLE`, and it wins over any other
 * reason, because a retry cannot help; any doubt stays retryable.
 * `reasons` is for the log only: one bounded category for each error.
 */
export function assetCopyFailure(
  errors: readonly unknown[],
): { code: string; message: string; status: number; reasons: string } {
  const reasons = errors.map(failureReason).join(",");
  return errors.some((error) =>
      error instanceof CloudinaryAssetUnavailableError
    )
    ? {
      code: "ASSET_UNAVAILABLE",
      message: "An uploaded image is no longer available",
      status: 409,
      reasons,
    }
    : {
      code: "ASSET_COPY_UNAVAILABLE",
      message: "Unable to store an uploaded image, try again",
      status: 503,
      reasons,
    };
}
