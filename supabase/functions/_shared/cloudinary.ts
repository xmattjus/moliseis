export type CloudinaryConfig = {
  cloudName: string;
  apiKey: string;
  apiSecret: string;
};

export type CloudinaryUploadResult = {
  url: string;
  width: number;
  height: number;
  mimeType: string | null;
  publicId: string;
};

export type CloudinaryClientUploadIntent = {
  contentSha256: string;
  maxWidth: number | null;
  maxHeight: number | null;
  tags: readonly string[];
  context: ReadonlyMap<string, string>;
};

export type CloudinaryDuplicateAsset = {
  secureUrl: string;
  width: number;
  height: number;
  mimeType: string | null;
  durationSeconds: null;
};

export class CloudinaryLookupError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CloudinaryLookupError";
  }
}

/** A Cloudinary Admin API authentication failure must never authorize fallback. */
export class CloudinaryLookupAuthenticationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CloudinaryLookupAuthenticationError";
  }
}

/**
 * The uploaded image is authoritatively gone: only a new upload can help,
 * whatever else made the copy fail. That first failure is the cause.
 */
export class CloudinaryAssetUnavailableError extends Error {
  constructor(override readonly cause?: unknown) {
    super("The uploaded image no longer exists");
    this.name = "CloudinaryAssetUnavailableError";
  }
}

/** `reason` is a bounded category, safe to log: never provider text or a URL. */
export class CloudinaryUploadError extends Error {
  constructor(readonly reason: string, message: string, cause?: unknown) {
    super(message, { cause });
    this.name = "CloudinaryUploadError";
  }
}

/** The copy failed, and nothing proves that the uploaded image is gone. */
export class CloudinaryCopyUnavailableError extends Error {
  constructor(
    override readonly cause: unknown,
    readonly sourceLookupFailed = false,
  ) {
    super("The uploaded image could not be copied");
    this.name = "CloudinaryCopyUnavailableError";
  }
}

export type FetchLike = (
  input: string | URL | Request,
  init?: RequestInit,
) => Promise<Response>;

const CLOUDINARY_TIMEOUT_MS = 20_000;
const LISTING_PAGE_SIZE = 500;

// Verified on the real account: fl_force_strip alone keeps PNG text chunks,
// f_webp without awebp stores an animated GIF as it is, metadata included, and
// only these source formats were proven clean (submission-image-hygiene).
const STRIP_METADATA = "fl_force_strip.awebp,f_webp";
// Without an explicit quality Cloudinary stores a JPEG, stripped but not WebP,
// when the WebP would be larger. The `format` parameter does not prevent it.
const STRIP_AND_STORE_WEBP = `${STRIP_METADATA},q_80`;
const VERIFIED_FORMATS = "jpg,png,webp,heic,gif";

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

async function sha1Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-1",
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

export async function cloudinarySignature(
  params: Record<string, string | number>,
  apiSecret: string,
): Promise<string> {
  const canonical = Object.entries(params)
    .filter(([, value]) => value !== "")
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([key, value]) => `${key}=${value}`)
    .join("&");

  return await sha1Hex(`${canonical}${apiSecret}`);
}

function queryComponentEncode(value: string): string {
  const bytes = new TextEncoder().encode(value);
  let encoded = "";

  for (const byte of bytes) {
    const isAlphaNumeric = (byte >= 0x30 && byte <= 0x39) ||
      (byte >= 0x41 && byte <= 0x5a) ||
      (byte >= 0x61 && byte <= 0x7a);
    const isUnreserved = isAlphaNumeric ||
      byte === 0x2d || byte === 0x2e || byte === 0x5f || byte === 0x7e;
    if (isUnreserved) {
      encoded += String.fromCharCode(byte);
    } else if (byte === 0x20) {
      encoded += "+";
    } else {
      encoded += `%${byte.toString(16).toUpperCase().padStart(2, "0")}`;
    }
  }

  return encoded;
}

function signedFields(params: {
  signableFields: Record<string, string>;
  config: CloudinaryConfig;
}): Promise<Record<string, string>> {
  return cloudinarySignature(params.signableFields, params.config.apiSecret)
    .then(
      (signature) => ({
        api_key: params.config.apiKey,
        ...params.signableFields,
        signature,
      }),
    );
}

export async function prepareCloudinaryUploadFields(params: {
  intent: CloudinaryClientUploadIntent;
  config: CloudinaryConfig;
  uploadPreset: string;
  nowUnixSeconds: number;
}): Promise<Record<string, string>> {
  const publicId = `content_submissions/${params.intent.contentSha256}`;
  const signableFields: Record<string, string> = {
    public_id: publicId,
    timestamp: String(params.nowUnixSeconds),
    overwrite: "false",
    upload_preset: params.uploadPreset,
  };
  const transformationParts: string[] = [];
  if (params.intent.maxWidth !== null) {
    transformationParts.push(`w_${params.intent.maxWidth}`);
  }
  if (params.intent.maxHeight !== null) {
    transformationParts.push(`h_${params.intent.maxHeight}`);
  }
  if (transformationParts.length > 0) transformationParts.push("c_limit");
  transformationParts.push(STRIP_METADATA);
  signableFields.transformation = transformationParts.join(",");
  if (params.intent.tags.length > 0) {
    signableFields.tags = params.intent.tags.join(",");
  }
  if (params.intent.context.size > 0) {
    signableFields.context = [...params.intent.context.entries()]
      .map(([key, value]) =>
        `${queryComponentEncode(key)}=${queryComponentEncode(value)}`
      )
      .join("|");
  }

  return await signedFields({ signableFields, config: params.config });
}

function mimeTypeForFormat(format: unknown): string | null {
  if (typeof format !== "string") return null;

  switch (format.trim().toLowerCase()) {
    case "jpg":
    case "jpeg":
      return "image/jpeg";
    case "png":
      return "image/png";
    case "gif":
      return "image/gif";
    case "webp":
      return "image/webp";
    case "avif":
      return "image/avif";
    case "bmp":
      return "image/bmp";
    case "tif":
    case "tiff":
      return "image/tiff";
    case "svg":
      return "image/svg+xml";
    default:
      return null;
  }
}

async function withCloudinaryTimeout<T>(
  operation: (signal: AbortSignal) => Promise<T>,
  timeoutMs = CLOUDINARY_TIMEOUT_MS,
): Promise<T> {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), timeoutMs);

  try {
    return await operation(controller.signal);
  } finally {
    clearTimeout(timeout);
  }
}

/** Parses only the generic Cloudinary delivery identity shared by consumers. */
export function parseCloudinaryDeliveryUrl(
  value: string,
  cloudName: string,
): URL | null {
  try {
    const parsed = new URL(value);
    return parsed.protocol === "https:" &&
        parsed.hostname === "res.cloudinary.com" &&
        parsed.pathname.split("/")[1] === cloudName
      ? parsed
      : null;
  } catch {
    return null;
  }
}

export async function lookupCloudinaryImage(params: {
  publicId: string;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<CloudinaryDuplicateAsset | null> {
  const fetchImpl = params.fetchImpl ?? fetch;
  const encodedPublicId = params.publicId.split("/").map(encodeURIComponent)
    .join("/");
  const authorization = `Basic ${
    btoa(`${params.config.apiKey}:${params.config.apiSecret}`)
  }`;
  try {
    return await withCloudinaryTimeout(async (signal) => {
      const response = await fetchImpl(
        `https://api.cloudinary.com/v1_1/${
          encodeURIComponent(params.config.cloudName)
        }/resources/image/upload/${encodedPublicId}`,
        { headers: { Authorization: authorization }, signal },
      );
      if (response.status === 404) {
        await response.body?.cancel();
        return null;
      }
      if (response.status === 401 || response.status === 403) {
        await response.body?.cancel();
        throw new CloudinaryLookupAuthenticationError(
          "Cloudinary duplicate lookup authentication failed",
        );
      }

      let body: unknown = null;
      try {
        body = await response.json();
      } catch {
        // Shape validation below returns a typed operational failure.
      }
      if (!response.ok || !isRecord(body)) {
        throw new CloudinaryLookupError("Cloudinary duplicate lookup failed");
      }

      const secureUrl = body.secure_url;
      const width = body.width;
      const height = body.height;
      if (
        body.public_id !== params.publicId ||
        typeof secureUrl !== "string" ||
        !parseCloudinaryDeliveryUrl(secureUrl, params.config.cloudName) ||
        typeof width !== "number" || !Number.isSafeInteger(width) ||
        width <= 0 ||
        typeof height !== "number" || !Number.isSafeInteger(height) ||
        height <= 0
      ) {
        throw new CloudinaryLookupError("Cloudinary duplicate lookup failed");
      }

      return {
        secureUrl,
        width,
        height,
        mimeType: mimeTypeForFormat(body.format),
        durationSeconds: null,
      };
    }, params.timeoutMs);
  } catch (error) {
    if (error instanceof CloudinaryLookupAuthenticationError) throw error;
    throw new CloudinaryLookupError("Cloudinary duplicate lookup failed");
  }
}

function unexpectedShape(): CloudinaryUploadError {
  return new CloudinaryUploadError(
    "response_shape",
    "Cloudinary upload response has an unexpected shape",
  );
}

/** Uploads by URL, storing only verified formats without personal metadata. */
async function uploadImageByUrl(params: {
  sourceUrl: string;
  extraFields?: Record<string, string>;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<{ result: CloudinaryUploadResult; createdAt: unknown }> {
  const fetchImpl = params.fetchImpl ?? fetch;
  const timestamp = Math.floor(Date.now() / 1000);
  const fields = await signedFields({
    signableFields: {
      timestamp: String(timestamp),
      allowed_formats: VERIFIED_FORMATS,
      transformation: STRIP_METADATA,
      ...params.extraFields,
    },
    config: params.config,
  });

  const form = new FormData();
  form.set("file", params.sourceUrl);
  for (const [key, value] of Object.entries(fields)) {
    form.set(key, value);
  }

  return await withCloudinaryTimeout(async (signal) => {
    let response: Response;
    let body: unknown;
    try {
      response = await fetchImpl(
        `https://api.cloudinary.com/v1_1/${
          encodeURIComponent(params.config.cloudName)
        }/image/upload`,
        { method: "POST", body: form, signal },
      );
      body = response.ok
        ? await response.json()
        : await response.body?.cancel();
    } catch (cause) {
      throw new CloudinaryUploadError(
        signal.aborted
          ? "timeout"
          : cause instanceof SyntaxError
          ? "response_shape"
          : "network",
        "Cloudinary upload gave no usable answer",
        cause,
      );
    }
    if (!response.ok) {
      throw new CloudinaryUploadError(
        `http_${response.status}`,
        `Cloudinary upload failed with HTTP ${response.status}`,
      );
    }
    if (!isRecord(body)) throw unexpectedShape();

    const url = body.secure_url;
    const width = body.width;
    const height = body.height;
    const publicId = body.public_id;

    if (
      typeof url !== "string" ||
      !url.startsWith("https://res.cloudinary.com/") ||
      typeof width !== "number" ||
      !Number.isInteger(width) ||
      width <= 0 ||
      typeof height !== "number" ||
      !Number.isInteger(height) ||
      height <= 0 ||
      typeof publicId !== "string" ||
      !publicId
    ) {
      throw unexpectedShape();
    }

    return {
      result: {
        url,
        width,
        height,
        mimeType: mimeTypeForFormat(body.format),
        publicId,
      },
      createdAt: body.created_at,
    };
  }, params.timeoutMs);
}

/**
 * Uploads under a name that the caller recorded before, so that the image can
 * be found even when this answer is lost.
 */
export async function uploadRemoteImage(params: {
  sourceUrl: string;
  publicId: string;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<CloudinaryUploadResult> {
  const { publicId, ...upload } = params;
  const { result } = await uploadImageByUrl({
    ...upload,
    extraFields: { public_id: publicId, overwrite: "false" },
  });
  if (result.publicId !== publicId) {
    throw new CloudinaryUploadError(
      "stored_identity",
      "Cloudinary stored the image under another name",
    );
  }
  return result;
}

/** One app upload, as named by a validated receipt URL. */
export type CloudinaryUploadSource = { publicId: string; version: string };

/** Accepts only a versioned original under content_submissions/ of this cloud. */
export function parseCloudinaryUploadSource(
  value: string,
  cloudName: string,
): CloudinaryUploadSource | null {
  const prefix = `https://res.cloudinary.com/${cloudName}/image/upload/`;
  if (!value.startsWith(prefix)) return null;
  const match =
    /^v([1-9][0-9]*)\/(content_submissions\/[0-9a-f]{64})\.[a-z0-9]+$/
      .exec(value.slice(prefix.length));
  return match ? { version: match[1], publicId: match[2] } : null;
}

export type CloudinaryImageCopy = {
  url: string;
  width: number;
  height: number;
  mimeType: "image/webp";
  /** Cloudinary's own time: the database admits the copy for one hour. */
  createdAt: string;
};

/**
 * Copies an app upload into a unique, never-reused, server-owned name without
 * personal metadata. Fails with `CloudinaryAssetUnavailableError` only when a
 * lookup proves that the upload is gone, otherwise with
 * `CloudinaryCopyUnavailableError`.
 */
export async function copyCloudinaryUpload(params: {
  source: CloudinaryUploadSource;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<CloudinaryImageCopy> {
  const { source, config, fetchImpl, timeoutMs } = params;
  const deliveryPrefix =
    `https://res.cloudinary.com/${config.cloudName}/image/upload/v`;
  const publicId = `submissions/${crypto.randomUUID()}`;
  try {
    const { result, createdAt } = await uploadImageByUrl({
      sourceUrl: `${deliveryPrefix}${source.version}/${source.publicId}`,
      extraFields: {
        public_id: publicId,
        overwrite: "false",
        transformation: STRIP_AND_STORE_WEBP,
      },
      config,
      fetchImpl,
      timeoutMs,
    });
    if (result.mimeType !== "image/webp") {
      throw new CloudinaryUploadError(
        `stored_format:${result.mimeType ?? "unknown"}`,
        "Cloudinary did not store the copy as WebP",
      );
    }
    // The database recognizes a copy by this exact URL form.
    if (
      result.publicId !== publicId ||
      !result.url.startsWith(deliveryPrefix) ||
      !/^[1-9][0-9]*\/$/.test(
        result.url.slice(deliveryPrefix.length).replace(`${publicId}.webp`, ""),
      )
    ) {
      throw new CloudinaryUploadError(
        "stored_identity",
        "Cloudinary stored the copy under another name",
      );
    }
    if (typeof createdAt !== "string" || Number.isNaN(Date.parse(createdAt))) {
      throw unexpectedShape();
    }
    return {
      url: result.url,
      width: result.width,
      height: result.height,
      mimeType: "image/webp",
      createdAt,
    };
  } catch (cause) {
    let upload;
    try {
      upload = await lookupCloudinaryImage({
        publicId: source.publicId,
        config,
        fetchImpl,
        timeoutMs,
      });
    } catch {
      throw new CloudinaryCopyUnavailableError(cause, true);
    }
    throw upload === null
      ? new CloudinaryAssetUnavailableError(cause)
      : new CloudinaryCopyUnavailableError(cause);
  }
}

export type CloudinaryListedImage = { publicId: string; createdAt: string };

/**
 * Lists the uploaded images under a prefix from its beginning. `complete` is
 * false when a page failed, or a limit was reached before the last page; the
 * images listed until then are returned.
 */
export async function listCloudinaryImages(params: {
  prefix: string;
  config: CloudinaryConfig;
  maxPages: number;
  mayContinue?: () => boolean;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<
  { images: CloudinaryListedImage[]; pages: number; complete: boolean }
> {
  const fetchImpl = params.fetchImpl ?? fetch;
  const images: CloudinaryListedImage[] = [];
  let cursor: string | undefined;
  let pages = 0;
  while (pages < params.maxPages && (params.mayContinue?.() ?? true)) {
    const query = new URLSearchParams({
      prefix: params.prefix,
      max_results: String(LISTING_PAGE_SIZE),
      ...(cursor === undefined ? {} : { next_cursor: cursor }),
    });
    try {
      const body = await withCloudinaryTimeout(async (signal) => {
        const response = await fetchImpl(
          `https://api.cloudinary.com/v1_1/${
            encodeURIComponent(params.config.cloudName)
          }/resources/image/upload?${query}`,
          {
            headers: {
              Authorization: `Basic ${
                btoa(`${params.config.apiKey}:${params.config.apiSecret}`)
              }`,
            },
            signal,
          },
        );
        if (!response.ok) {
          await response.body?.cancel();
          throw new Error(`Cloudinary listing HTTP ${response.status}`);
        }
        return await response.json() as unknown;
      }, params.timeoutMs);
      if (
        !isRecord(body) || !Array.isArray(body.resources) ||
        !body.resources.every((resource) =>
          isRecord(resource) && typeof resource.public_id === "string" &&
          typeof resource.created_at === "string"
        ) ||
        (body.next_cursor !== undefined && body.next_cursor !== null &&
          (typeof body.next_cursor !== "string" || !body.next_cursor))
      ) throw new Error("Cloudinary listing has an unexpected shape");
      pages++;
      for (const resource of body.resources) {
        images.push({
          publicId: resource.public_id,
          createdAt: resource.created_at,
        });
      }
      if (typeof body.next_cursor !== "string") {
        return { images, pages, complete: true };
      }
      cursor = body.next_cursor;
    } catch {
      return { images, pages, complete: false };
    }
  }
  return { images, pages, complete: false };
}

/**
 * `failed`: Cloudinary answered that it did not destroy the image. `unknown`:
 * no usable answer, so the destroy may still take effect later.
 */
export type CloudinaryDestroyOutcome =
  | "ok"
  | "not_found"
  | "failed"
  | "unknown";

/** Destroys an image and its CDN copies; never throws and never retries. */
export async function attemptCloudinaryDestroy(params: {
  publicId: string;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<CloudinaryDestroyOutcome> {
  const fetchImpl = params.fetchImpl ?? fetch;
  try {
    const timestamp = Math.floor(Date.now() / 1000);
    const fields = await signedFields({
      signableFields: {
        public_id: params.publicId,
        invalidate: "true",
        timestamp: String(timestamp),
      },
      config: params.config,
    });
    const form = new FormData();
    for (const [key, value] of Object.entries(fields)) {
      form.set(key, value);
    }

    return await withCloudinaryTimeout(async (signal) => {
      const response = await fetchImpl(
        `https://api.cloudinary.com/v1_1/${
          encodeURIComponent(params.config.cloudName)
        }/image/destroy`,
        { method: "POST", body: form, signal },
      );
      if (!response.ok) {
        await response.body?.cancel();
        return response.status >= 400 && response.status < 500 &&
            response.status !== 408
          ? "failed"
          : "unknown";
      }
      const body: unknown = await response.json();
      if (!isRecord(body) || typeof body.result !== "string") return "unknown";
      switch (body.result) {
        case "ok":
          return "ok";
        case "not found":
          return "not_found";
        default:
          return "failed";
      }
    }, params.timeoutMs);
  } catch {
    return "unknown";
  }
}

/** Resolves only when Cloudinary confirms that it destroyed this image. */
export async function destroyCloudinaryImage(params: {
  publicId: string;
  config: CloudinaryConfig;
  fetchImpl?: FetchLike;
  timeoutMs?: number;
}): Promise<void> {
  if (await attemptCloudinaryDestroy(params) !== "ok") {
    throw new Error("Cloudinary destroy was not confirmed");
  }
}
