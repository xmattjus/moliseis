// Local stand-ins for the services of repair_submission_images.ts. The Edge
// Function handlers and the Cloudinary client are the real ones; Cloudinary
// itself and, by default, the database are in memory. Nothing is sent.
import type { User } from "npm:@supabase/supabase-js@2.112.3";

import {
  copyCloudinaryUpload,
  lookupCloudinaryImage,
  parseCloudinaryUploadSource,
  prepareCloudinaryUploadFields,
} from "../functions/_shared/cloudinary.ts";
import type {
  AdminSubmissionStore,
  SubmissionRecord,
} from "../functions/admin-content-submissions/admin_submission_store.ts";
import { createHandler as createAdminHandler } from "../functions/admin-content-submissions/index.ts";
import { createHandler as createPrepareHandler } from "../functions/prepare-cloudinary-upload/index.ts";
import type { Dependencies, Entry } from "./repair_submission_images.ts";

export const project = "abcdefghijklmnopqrst";
export const cloud = "test";
export const token = "secret-admin-token";
const config = {
  cloudName: cloud,
  apiKey: "key",
  apiSecret: "secret",
  uploadPreset: "preset",
};
const delivery = `https://res.cloudinary.com/${cloud}/image/upload`;

/** What the fake ExifTool reads from an image, which is only this JSON. */
export type FakeImage = {
  label: string;
  mime?: string;
  size?: [number, number];
  tags?: Record<string, unknown>;
  /** Its WebP is larger, so without a quality Cloudinary stores a JPEG. */
  growsInWebp?: true;
};
const encodeImage = (image: FakeImage) =>
  new TextEncoder().encode(JSON.stringify(image));
const decodeImage = (bytes: Uint8Array): FakeImage =>
  JSON.parse(new TextDecoder().decode(bytes));

/** The defect found in production: text after the pixels of a PNG. */
export const lateText = {
  "PNG:SpecialInstructions": "SENTINEL usage conditions",
  "ExifTool:Warning":
    "[minor] Text/EXIF chunk(s) found after PNG IDAT (may be ignored by some readers)",
};

export async function hashOf(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))]
    .map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

type Row = {
  id: number;
  submission: number;
  url: string;
  width: number;
  height: number;
  receipt: { url: string; [key: string]: unknown } | null;
};

export type Call = {
  index: number;
  /** For example `admin deleteAsset`, `upload` or `download`. */
  name: string;
};
export type Fault = "lost_request" | "lost_response" | Response;

export class Services {
  stored = new Map<
    string,
    { bytes: Uint8Array<ArrayBuffer>; version: number }
  >();
  statuses = new Map<number, string>();
  rows: Row[] = [];
  calls: string[] = [];
  urls: string[] = [];
  validToken = token;
  currentToken: string | undefined = token;
  /** Applied to each request of the tool, by number or by name. */
  fault: (call: Call) => Fault | undefined = () => undefined;
  /** Runs right before the server handles a request. */
  before: (call: Call) => void | Promise<void> = () => {};
  /** What the copy keeps; by default `fl_force_strip` works. */
  strip: (image: FakeImage) => FakeImage = ({ label, size, tags }) => ({
    label,
    size: size && Number(tags?.["IFD0:Orientation"]) >= 5
      ? [size[1], size[0]]
      : size,
  });
  copyFails: "gone" | "unavailable" | undefined;
  logs: string[] = [];
  #version = 100;
  #row = 1000;

  constructor(private readonly store?: AdminSubmissionStore) {}

  get dependencies(): Dependencies {
    return {
      fetch: this.fetch,
      inspect: (bytes) => Promise.resolve(this.#inspect(bytes)),
      token: () => this.currentToken,
      apiKey: () => "publishable",
      now: Date.now,
      log: (line) => this.logs.push(line),
    };
  }

  /** Stores an image as an old importer or an old app upload did. */
  addImage(image: FakeImage, publicId?: string): string {
    const bytes = encodeImage(image);
    const name = publicId ?? crypto.randomUUID().replaceAll("-", "");
    this.stored.set(name, { bytes, version: 1 });
    return `${delivery}/v1/${name}.png`;
  }

  /** Stores a sanitized copy, as the server names it. */
  addCopy(label: string): string {
    const url = this.addImage(
      { label, mime: "image/webp" },
      `submissions/${crypto.randomUUID()}`,
    );
    return url.replace(".png", ".webp");
  }

  async uploadName(image: FakeImage): Promise<string> {
    return `content_submissions/${await hashOf(encodeImage(image))}`;
  }

  addSubmission(id: number, urls: string[], status = "pending"): number[] {
    this.statuses.set(id, status);
    return urls.map((url) => {
      this.rows.push(
        {
          id: ++this.#row,
          submission: id,
          url,
          width: 640,
          height: 480,
          receipt: null,
        },
      );
      return this.#row;
    });
  }

  photos(submission: number): Row[] {
    return this.rows.filter((row) => row.submission === submission);
  }

  labels(submission: number): string[] {
    return this.photos(submission).map(({ url }) => this.imageAt(url).label);
  }

  imageAt(url: string): FakeImage {
    const name = url.replace(/^.*\/v\d+\//, "").replace(/\.\w+$/, "");
    return decodeImage(this.stored.get(name)!.bytes);
  }

  #inspect(bytes: Uint8Array): Record<string, unknown> {
    const { mime = "image/png", size = [640, 480], tags = {} } = decodeImage(
      bytes,
    );
    return {
      "File:MIMEType": mime,
      "Composite:ImageSize": size.join(" "),
      ...tags,
    };
  }

  /** The two hosts of Cloudinary, for the tool and for the functions. */
  #cloudinary = async (
    input: string | URL | Request,
    init?: RequestInit,
  ): Promise<Response> => {
    const url = new URL(String(input));
    if (url.hostname === "res.cloudinary.com") {
      const name = url.pathname.replace(/^.*\/v\d+\//, "");
      const image = this.stored.get(name);
      return image
        ? new Response(image.bytes)
        : new Response(null, { status: 404 });
    }
    const describe = (name: string) => {
      const { bytes, version } = this.stored.get(name)!;
      const { mime = "image/png", size = [640, 480] } = decodeImage(bytes);
      const format = mime.slice(6).replace("jpeg", "jpg");
      return Response.json({
        public_id: name,
        secure_url: `${delivery}/v${version}/${name}.${format}`,
        width: size[0],
        height: size[1],
        format,
        created_at: new Date().toISOString(),
      });
    };
    if (init?.method !== "POST") {
      const name = url.pathname.split("/resources/image/upload/")[1];
      return this.stored.has(name)
        ? describe(name)
        : new Response(null, { status: 404 });
    }
    const form = init.body as FormData;
    const name = form.get("public_id") as string;
    if (!this.stored.has(name)) {
      const file = form.get("file")!;
      let bytes: Uint8Array;
      if (typeof file === "string") {
        // The server copies an upload by its URL.
        const source = this.stored.get(file.replace(/^.*\/v\d+\//, ""));
        if (!source || this.copyFails) {
          return Response.json({ error: {} }, { status: 400 });
        }
        bytes = source.bytes;
      } else bytes = new Uint8Array(await file.arrayBuffer());
      const transformation = String(form.get("transformation"));
      if (!transformation.includes("fl_force_strip")) {
        throw new Error("The upload does not strip metadata");
      }
      const image = decodeImage(bytes);
      const { growsInWebp } = image;
      this.stored.set(name, {
        bytes: encodeImage({
          ...this.strip(image),
          growsInWebp,
          mime: growsInWebp && !/,q_\d/.test(transformation)
            ? "image/jpeg"
            : "image/webp",
        }),
        version: ++this.#version,
      });
    }
    return describe(name);
  };

  #admin = createAdminHandler({
    authenticate: (header) =>
      Promise.resolve(
        header === `Bearer ${this.validToken}`
          ? { id: "admin", app_metadata: { admin: true } } as unknown as User
          : null,
      ),
    cloudName: cloud,
    copyAsset: async (uploadUrl) => {
      const source = parseCloudinaryUploadSource(uploadUrl, cloud)!;
      if (this.copyFails === "gone") this.stored.delete(source.publicId);
      const copy = await copyCloudinaryUpload({
        source,
        config,
        fetchImpl: this.#cloudinary,
      });
      return {
        url: copy.url,
        width: copy.width,
        height: copy.height,
        mime_type: copy.mimeType,
        duration_seconds: null,
        copy_created_at: copy.createdAt,
      };
    },
    createStore: () => this.store ?? this.#memoryStore(),
    nowIso: () => new Date().toISOString(),
  });

  #prepare = createPrepareHandler({
    authenticate: (header) =>
      Promise.resolve(
        header === `Bearer ${this.validToken}` ? { id: "admin" } as User : null,
      ),
    loadCloudinaryConfig: () => config,
    lookup: (params) =>
      lookupCloudinaryImage({ ...params, fetchImpl: this.#cloudinary }),
    prepareFields: prepareCloudinaryUploadFields,
    nowUnixSeconds: () => Math.floor(Date.now() / 1000),
    warn: () => {},
  });

  fetch: typeof fetch = async (input, init) => {
    const url = String(input);
    this.urls.push(url);
    if (init?.redirect !== "manual") throw new Error("Redirects are followed");
    const host = new URL(url).hostname;
    const name = host === "res.cloudinary.com"
      ? "download"
      : host === "api.cloudinary.com"
      ? "upload"
      : url.endsWith("/prepare-cloudinary-upload")
      ? "prepare"
      : `admin ${JSON.parse(String(init?.body)).operation}`;
    const call = { index: this.calls.length, name };
    this.calls.push(name);
    const fault = this.fault(call);
    if (fault instanceof Response) return fault;
    if (fault === "lost_request") throw new TypeError(`lost ${url}`);
    await this.before(call);
    const response =
      await (host.endsWith("cloudinary.com")
        ? this.#cloudinary(url, init)
        : host === `${project}.supabase.co`
        ? (name === "prepare" ? this.#prepare : this.#admin)(
          new Request(url, init),
        )
        : Promise.reject(new Error("Unexpected host")));
    if (fault === "lost_response") throw new TypeError(`lost ${url}`);
    return response;
  };

  /** The rules of the SQL functions, proved by the database tests. */
  #memoryStore(): AdminSubmissionStore {
    const identity = (url: string) =>
      /content_submissions\/[0-9a-f]{64}/.exec(url)?.[0] ?? url;
    const wire = ({ id, url, width, height }: Row) => ({
      id,
      url,
      width,
      height,
    });
    const replay = (id: number, receipt: { url: string }) =>
      this.photos(id).find((row) =>
        identity(row.receipt?.url ?? row.url) === identity(receipt.url)
      );
    return {
      getById: (id: number) => {
        const status = this.statuses.get(id);
        return Promise.resolve(
          status
            ? {
              submission: {
                id,
                status,
                name: "SENTINEL name",
              } as SubmissionRecord,
              assets: this.photos(id).map(wire),
            }
            : null,
        );
      },
      findStagedAssociation: (id: number, receipt: { url: string }) => {
        const row = replay(id, receipt);
        // A row from before copies recorded no receipt to compare with.
        return Promise.resolve(
          !row
            ? null
            : row.receipt
            ? { outcome: "replayed", asset: wire(row) }
            : { outcome: "metadata_conflict" },
        );
      },
      associateStagedAsset: (
        id: number,
        receipt: { url: string },
        copy: { url: string; width: number; height: number },
      ) => {
        const existing = replay(id, receipt);
        if (existing) {
          return Promise.resolve({
            outcome: "replayed",
            asset: wire(existing),
          });
        }
        if (this.statuses.get(id) !== "pending") {
          return Promise.resolve({ outcome: "not_pending" });
        }
        if (this.photos(id).length >= 5) {
          return Promise.resolve({ outcome: "limit_reached" });
        }
        const row = {
          id: ++this.#row,
          submission: id,
          url: copy.url,
          width: copy.width,
          height: copy.height,
          receipt,
        };
        this.rows.push(row);
        return Promise.resolve({ outcome: "created", asset: wire(row) });
      },
      deleteAsset: (id: number, asset: number) => {
        if (this.statuses.get(id) !== "pending") {
          return Promise.resolve("not_pending");
        }
        const index = this.photos(id).findIndex((row) => row.id === asset);
        if (index < 0) return Promise.resolve("asset_not_found");
        this.rows = this.rows.filter((row) => row.id !== asset);
        return Promise.resolve("deleted");
      },
    } as unknown as AdminSubmissionStore;
  }
}

/** What `open_entries` of the runbook lists of these entries. */
export const openEntries = (entries: Entry[]) =>
  entries.map((entry) =>
    [
      entry.submission_id,
      entry.asset_id,
      entry.state,
      entry.problem,
      entry.original?.look_at.join(" "),
      entry.replacement?.id,
    ].join("\t")
  ).join("\n") + "\n";
