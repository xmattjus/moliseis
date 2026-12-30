// Local stand-ins for the services of replace_historical_images.ts: Cloudinary,
// with its delivery networks, and a database in memory. Nothing is sent.
import { createHash } from "node:crypto";

import {
  type CleanupWindow,
  type Comparison,
  type CurrentRow,
  type Dependencies,
  main,
  type Manifest,
  type Replacement,
  replacementRefusal,
  resolveReferences,
  safeCode,
  type Snapshot,
  type Store,
} from "./replace_historical_images.ts";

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

export const project = "abcdefghijklmnopqrst";

/** The rows that the tool reads and writes. Its SQL has tests of its own. */
export class FakeDatabase implements Store {
  rows: CurrentRow[] = [];
  submissions: Snapshot["submissions"] = [];
  imports: string[] = [];
  texts: string[] = [];
  /** Added to a count of the database, to make it differ from the rows. */
  hiddenRows = 0;
  window: CleanupWindow = {
    open: true,
    reason: "open",
    next_start: "2026-12-31T03:20:00.000Z",
  };
  replacements: Replacement[] = [];
  /** What happens to an answer, or right before the transaction. */
  fault: () => "lost_request" | "lost_answer" | undefined = () => undefined;
  before: () => void = () => {};
  now: () => number = Date.now;
  // Easy to find in an output that must not have them.
  #id = 987_000;

  add(
    table: CurrentRow["table"],
    parent: string,
    url: string,
    values: Partial<CurrentRow> = {},
  ): CurrentRow {
    const row: CurrentRow = {
      table,
      id: ++this.#id,
      parent,
      url,
      width: 640,
      height: 480,
      mime_type: table === "media" ? null : "image/jpeg",
      deleted: false,
      managed: null,
      ambiguous: false,
      ...values,
    };
    this.rows.push(row);
    return row;
  }

  submission(id: number, status = "pending", target: string | null = null) {
    this.submissions.push({ id, status, target });
    return `submission:${id}`;
  }

  remove(row: CurrentRow): void {
    this.rows.splice(this.rows.indexOf(row), 1);
  }

  snapshot = (): Promise<Snapshot> =>
    Promise.resolve({
      totals: {
        media: this.rows.filter(({ table }) => table === "media").length +
          this.hiddenRows,
        submissions_assets: this.rows.filter(({ table }) =>
          table !== "media"
        ).length,
        urls: new Set(this.rows.map(({ url }) => url)).size,
      },
      rows: this.rows.map((row) => ({
        ...row,
        managed:
          /(content_submissions\/[0-9a-f]{64}|submissions\/[0-9a-f-]{36})/
            .exec(row.url)?.[1] ?? null,
      })),
      submissions: structuredClone(this.submissions),
      imports: [...this.imports],
      texts: [...this.texts],
    });

  cleanupWindow = () => Promise.resolve(this.window);

  replace = async (request: Replacement): Promise<string> => {
    const fault = this.fault();
    if (fault === "lost_request") throw new Error("lost SENTINEL connection");
    this.before();
    const refusal = replacementRefusal(request, await this.snapshot());
    if (refusal) return refusal;
    const age = this.now() - Date.parse(request.copy.created_at);
    if (age >= 3_600_000 || age < -300_000) return "copy_too_old";
    for (const { table, id } of request.rows) {
      const row = this.rows.find((each) =>
        each.table === table && each.id === id
      )!;
      const { url, width, height } = request.copy;
      Object.assign(row, { url, width, height });
      if (table !== "media") row.mime_type = "image/webp";
    }
    this.replacements.push(request);
    if (fault === "lost_answer") throw new Error("lost SENTINEL connection");
    return "replaced";
  };
}

/** One session of an operator: two folders, a clock and every output. */
export class World {
  cloudinary = new FakeCloudinary();
  database = new FakeDatabase();
  time = Date.parse("2026-12-30T08:00:00Z");
  sleeps: number[] = [];
  comparison: Comparison | Error = {
    frames: [1, 1],
    same_size: true,
    difference: 1.5,
    same_transparency: true,
  };
  outputs: string[] = [];
  /** Changes of the dependencies, for a real file or a real database. */
  overrides: Partial<Dependencies> = {};

  constructor(readonly folders: [string, string]) {
    this.cloudinary.now = () => this.time;
    this.database.now = () => this.time;
  }

  get dependencies(): Dependencies {
    return {
      config,
      store: this.database,
      fetch: this.cloudinary.fetch,
      inspect: inspectFake,
      compare: () =>
        this.comparison instanceof Error
          ? Promise.reject(this.comparison)
          : Promise.resolve(this.comparison),
      now: () => this.time,
      sleep: (milliseconds) => {
        this.time += milliseconds;
        this.sleeps.push(milliseconds);
        return Promise.resolve();
      },
      ...this.overrides,
    };
  }

  /** The object that a command prints, or the code with which it stops. */
  // deno-lint-ignore no-explicit-any
  async run(command: string, ...options: (string | number)[]): Promise<any> {
    try {
      const result = await main(
        [
          command,
          ...this.folders,
          "--project",
          project,
          ...options.map(String),
        ],
        this.dependencies,
      );
      this.outputs.push(JSON.stringify(result));
      return result;
    } catch (error) {
      const code = safeCode(error);
      this.outputs.push(code);
      return code;
    }
  }

  async manifest(folder: 0 | 1 = 0): Promise<Manifest> {
    return JSON.parse(
      await Deno.readTextFile(`${this.folders[folder]}/manifest.json`),
    ).body;
  }

  /** The label of the image that a row shows now. */
  labels(): string[] {
    return this.database.rows.map(({ url }) => {
      const { references } = resolveReferences({
        totals: { media: 1, submissions_assets: 0, urls: 1 },
        rows: [{
          ...this.database.rows[0],
          table: "media",
          url,
        }],
        submissions: [],
        imports: [],
        texts: [],
      }, cloud);
      const image = this.cloudinary.images.get(references[0]?.name);
      return image ? decodeImage(image.bytes).label : "missing";
    });
  }

  /** Accepts every waiting pair, as a person who found them all right. */
  async acceptAll(): Promise<unknown> {
    const compared = `${this.folders[0]}/compare.tsv`;
    const lines = (await Deno.readTextFile(compared)).trim().split("\n");
    return await this.run(
      "accept",
      "--compared",
      compared,
      "--count",
      lines.length - 1,
    );
  }
}

/** Nothing that a command prints can name a photo, a row or a credential. */
export const PRIVATE =
  /SENTINEL|https?:|cloudinary\.com|submissions\/|[0-9a-f]{64}|\b987\d{3}\b|secret|\/tmp/;

export async function withWorld(
  test: (world: World) => Promise<void>,
): Promise<void> {
  const folders: [string, string] = [
    await Deno.makeTempDir({ prefix: "historical-a-" }),
    await Deno.makeTempDir({ prefix: "historical-b-" }),
  ];
  try {
    const world = new World(folders);
    await test(world);
    for (const output of world.outputs) {
      if (PRIVATE.test(output)) throw new Error(`Private output: ${output}`);
    }
  } finally {
    for (const folder of folders) {
      await Deno.remove(folder, { recursive: true }).catch(() => {});
    }
  }
}
