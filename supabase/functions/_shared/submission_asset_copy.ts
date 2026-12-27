import {
  CloudinaryAssetUnavailableError,
  type CloudinaryConfig,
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

/** Only a proven absence is `ASSET_UNAVAILABLE`; any doubt stays retryable. */
export function assetCopyFailure(
  errors: readonly unknown[],
): { code: string; message: string; status: number } {
  return errors.some((error) =>
      error instanceof CloudinaryAssetUnavailableError
    )
    ? {
      code: "ASSET_UNAVAILABLE",
      message: "An uploaded image is no longer available",
      status: 409,
    }
    : {
      code: "ASSET_COPY_UNAVAILABLE",
      message: "Unable to store an uploaded image, try again",
      status: 503,
    };
}
