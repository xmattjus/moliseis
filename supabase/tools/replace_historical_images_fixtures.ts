// Local stand-ins for the services of replace_historical_images.ts: Cloudinary,
// with its delivery networks, and a database in memory. Nothing is sent.
import { createHash } from "node:crypto";

export const cloud = "test";
export const config = { cloudName: cloud, apiKey: "key", apiSecret: "secret" };
export const delivery = `https://res.cloudinary.com/${cloud}/image/upload`;

/** What the fake ExifTool reads from an image, which is only this JSON. */
export type FakeImage = {
  label: string;
  mime?: string;
  size?: [number, number];
  tags?: Record<string, unknown>;
  /** The transformation and the extension that made it, when derived. */
  rendition?: string;
};
export const encodeImage = (image: FakeImage): Uint8Array<ArrayBuffer> =>
  new TextEncoder().encode(JSON.stringify(image));
export const decodeImage = (bytes: Uint8Array): FakeImage =>
  JSON.parse(new TextDecoder().decode(bytes));

export const gps = { "GPS:GPSLatitude": 41.5 };

export const inspectFake = (
  bytes: Uint8Array,
): Promise<Record<string, unknown>> => {
  const { mime = "image/jpeg", size = [640, 480], tags = {} } = decodeImage(
    bytes,
  );
  return Promise.resolve({
    "File:MIMEType": mime,
    "Composite:ImageSize": size.join(" "),
    ...tags,
  });
};

/** How the images of the account are made. Tests of real files replace it. */
export type Codec = {
  describe: (
    bytes: Uint8Array<ArrayBuffer>,
  ) => Promise<{ format: string; width: number; height: number }>;
  /** The stored file of a sanitized copy. */
  copy: (bytes: Uint8Array<ArrayBuffer>) => Promise<Uint8Array<ArrayBuffer>>;
  render: (
    bytes: Uint8Array<ArrayBuffer>,
    rendition: string,
  ) => Promise<Uint8Array<ArrayBuffer>>;
};

const oriented = ({ size = [640, 480], tags }: FakeImage): [number, number] =>
  Number(tags?.["IFD0:Orientation"]) >= 5 ? [size[1], size[0]] : size;

const fakeCodec: Codec = {
  describe: (bytes) => {
    const { mime = "image/jpeg", size = [640, 480] } = decodeImage(bytes);
    return Promise.resolve({
      format: mime.slice("image/".length).replace("jpeg", "jpg"),
      width: size[0],
      height: size[1],
    });
  },
  copy: (bytes) => {
    const image = decodeImage(bytes);
    return Promise.resolve(encodeImage({
      label: image.label,
      size: oriented(image),
      mime: "image/webp",
    }));
  },
  render: (bytes, rendition) =>
    Promise.resolve(encodeImage({ ...decodeImage(bytes), rendition })),
};

type StoredImage = {
  assetId: string;
  version: number;
  bytes: Uint8Array<ArrayBuffer>;
  createdAt: string;
  derived: Set<string>;
  tags: string[];
  context: Record<string, string>;
};

const HOSTS = {
  "resa.cloudinary.com": "akamai",
  "resc.cloudinary.com": "cloudflare",
  "resf.cloudinary.com": "fastly",
} as const;
type Network = (typeof HOSTS)[keyof typeof HOSTS];
const METRICS: Record<Network, string> = {
  akamai: "akam",
  cloudflare: "cloudflare",
  fastly: "fastly",
};

export type Request = {
  kind:
    | "usage"
    | "listing"
    | "lookup"
    | "details"
    | "upload"
    | "destroy"
    | "delivery";
  /** The name, or the URL of a delivery. */
  target: string;
  /** The network of a delivery; for `res`, the one of this location. */
  network?: Network;
};
export type Fault = "lost_request" | "lost_answer" | Response;

export class FakeCloudinary {
  images = new Map<string, StoredImage>();
  /** What each network holds, by path. */
  caches: Record<Network, Map<string, Uint8Array<ArrayBuffer>>> = {
    akamai: new Map(),
    cloudflare: new Map(),
    fastly: new Map(),
  };
  /** The network that serves `res` where the operator is. */
  local: Network = "cloudflare";
  /** Networks that keep an image after its destroy. */
  stale = new Set<Network>();
  /** Fewer images in a page than the client asked for. */
  pageSize = 500;
  remaining = 500;
  requests: Request[] = [];
  fault: (request: Request) => Fault | undefined = () => undefined;
  /** Runs right before the server handles a request. */
  before: (request: Request) => void | Promise<void> = () => {};
  /** The time of a request, which can come long after it was sent. */
  now: () => number = Date.now;
  #version = 1_700_000_000;

  constructor(private readonly codec: Codec = fakeCodec) {}

  add(
    publicId: string,
    image: FakeImage | Uint8Array<ArrayBuffer>,
    options: Partial<StoredImage> = {},
  ): StoredImage {
    const stored = {
      assetId: crypto.randomUUID().replaceAll("-", ""),
      version: ++this.#version,
      bytes: image instanceof Uint8Array ? image : encodeImage(image),
      createdAt: "2025-01-01T00:00:00Z",
      derived: new Set<string>(),
      tags: [],
      context: {},
      ...options,
    };
    this.images.set(publicId, stored);
    return stored;
  }

  /** The versioned URL of an image, with an extension if there is one. */
  url(publicId: string, extension = "", transformation = ""): string {
    return `${delivery}/${transformation && `${transformation}/`}v${
      this.images.get(publicId)!.version
    }/${publicId}${extension && `.${extension}`}`;
  }

  count(kind: Request["kind"]): number {
    return this.requests.filter((request) => request.kind === kind).length;
  }

  destroy(publicId: string): boolean {
    for (const [network, cache] of Object.entries(this.caches)) {
      if (this.stale.has(network as Network)) continue;
      for (const path of cache.keys()) {
        if (path.includes(`/${publicId}`)) cache.delete(path);
      }
    }
    return this.images.delete(publicId);
  }

  #find(path: string): [string, StoredImage] | undefined {
    return [...this.images].find(([name]) =>
      new RegExp(`/${RegExp.escape(name)}(\\.\\w+)?$`).test(path)
    );
  }

  async #deliver(url: URL, network: Network): Promise<Response> {
    const headers = {
      "server-timing": `cld-${
        METRICS[network]
      };dur=4;start=1;desc=hit,rtt;dur=9`,
    };
    const path = decodeURIComponent(url.pathname);
    const cached = this.caches[network].get(path);
    if (cached) return new Response(cached, { headers });
    const found = this.#find(path);
    if (!found) return new Response(null, { status: 404, headers });
    const [name, image] = found;
    const [, transformation, extension = ""] = new RegExp(
      `^/[^/]+/image/upload/(?:(.*?)/)??(?:v\\d+/)?${
        RegExp.escape(name)
      }(?:\\.(\\w+))?$`,
    ).exec(path)!;
    const { format } = await this.codec.describe(image.bytes);
    let { bytes } = image;
    if (transformation || (extension && extension !== format)) {
      bytes = await this.codec.render(
        bytes,
        `${transformation ?? ""}.${extension}`,
      );
      image.derived.add(`https://res.cloudinary.com${url.pathname}`);
    }
    this.caches[network].set(path, bytes);
    return new Response(bytes, { headers });
  }

  async #describe(name: string, image: StoredImage) {
    const { format, width, height } = await this.codec.describe(image.bytes);
    return {
      asset_id: image.assetId,
      public_id: name,
      version: image.version,
      format,
      bytes: image.bytes.length,
      width,
      height,
      created_at: image.createdAt,
      secure_url: `${delivery}/v${image.version}/${name}.${format}`,
    };
  }

  async #admin(url: URL): Promise<Response> {
    this.remaining--;
    const answer = (body: unknown, status = 200) =>
      Response.json(body, {
        status,
        headers: {
          "x-featureratelimit-remaining": String(Math.max(this.remaining, 0)),
          "x-featureratelimit-reset": "Wed, 30 Dec 2026 15:00:00 GMT",
        },
      });
    if (this.remaining < 0) return answer({ error: {} }, 420);
    if (url.pathname.endsWith("/usage")) {
      return answer({
        resources: this.images.size,
        bandwidth: { used_percent: 12.5 },
        transformations: { used_percent: 3 },
      });
    }
    const name = decodeURIComponent(
      url.pathname.split("/resources/image/upload/")[1] ?? "",
    );
    if (name) {
      const image = this.images.get(name);
      if (!image) return answer({ error: {} }, 404);
      return answer({
        ...await this.#describe(name, image),
        etag: createHash("md5").update(image.bytes).digest("hex"),
        media_metadata: { GPSLatitude: "SENTINEL position" },
        derived: [...image.derived].map((secure_url) => ({ secure_url })),
        tags: image.tags,
        context: { custom: image.context },
      });
    }
    const names = url.searchParams.getAll("public_ids[]");
    const from = Number(url.searchParams.get("next_cursor") ?? 0);
    const found = [...this.images].filter(([each]) =>
      names.length === 0 || names.includes(each)
    );
    const page = names.length ? found : found.slice(from, from + this.pageSize);
    return answer({
      resources: await Promise.all(
        page.map(([each, image]) => this.#describe(each, image)),
      ),
      ...(from + page.length < found.length
        ? { next_cursor: String(from + page.length) }
        : {}),
    });
  }

  async #upload(form: FormData): Promise<Response> {
    const name = String(form.get("public_id"));
    if (
      form.get("overwrite") !== "false" || !form.get("signature") ||
      form.get("transformation") !==
        "fl_force_strip.awebp.strip_profile,f_webp,q_80"
    ) throw new Error("The upload is not the one of the design");
    const file = form.get("file");
    if (!(file instanceof Blob)) throw new Error("The upload is not a file");
    if (!this.images.has(name)) {
      this.add(
        name,
        await this.codec.copy(new Uint8Array(await file.arrayBuffer())),
        { createdAt: new Date(this.now()).toISOString() },
      );
    }
    return Response.json(
      await this.#describe(name, this.images.get(name)!),
    );
  }

  fetch: typeof fetch = async (input, init) => {
    const url = new URL(String(input));
    let request: Request;
    let handle: () => Promise<Response>;
    if (url.hostname === "api.cloudinary.com") {
      if (init?.method === "POST") {
        const form = init.body as FormData;
        const target = String(form.get("public_id"));
        const destroys = url.pathname.endsWith("/destroy");
        request = { kind: destroys ? "destroy" : "upload", target };
        if (destroys && form.get("invalidate") !== "true") {
          throw new Error("The destroy leaves the CDN");
        }
        handle = destroys
          ? () =>
            Promise.resolve(
              Response.json({
                result: this.destroy(target) ? "ok" : "not found",
              }),
            )
          : () => this.#upload(form);
      } else {
        const name = url.pathname.split("/resources/image/upload/")[1];
        request = {
          kind: url.pathname.endsWith("/usage")
            ? "usage"
            : name
            ? "details"
            : url.searchParams.has("public_ids[]")
            ? "lookup"
            : "listing",
          target: decodeURIComponent(name ?? ""),
        };
        handle = () => this.#admin(url);
      }
    } else {
      const network = url.hostname === "res.cloudinary.com"
        ? this.local
        : HOSTS[url.hostname as keyof typeof HOSTS];
      if (!network) throw new Error("Unexpected host");
      if (init?.redirect !== "manual") {
        throw new Error("Redirects are followed");
      }
      request = { kind: "delivery", target: url.href, network };
      handle = () => this.#deliver(url, network);
    }
    this.requests.push(request);
    const fault = this.fault(request);
    if (fault instanceof Response) return fault;
    if (fault === "lost_request") throw new TypeError(`lost ${url}`);
    await this.before(request);
    const response = await handle();
    if (fault === "lost_answer") throw new TypeError(`lost ${url}`);
    return response;
  };
}
