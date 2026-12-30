import {
  assert,
  assertEquals,
  assertMatch,
  assertRejects,
} from "jsr:@std/assert@1";
import {
  attemptCloudinaryDestroy,
  CloudinaryAdminError,
  CloudinaryAssetUnavailableError,
  CloudinaryCopyUnavailableError,
  CloudinaryLookupAuthenticationError,
  CloudinaryLookupError,
  cloudinarySignature,
  CloudinaryUploadError,
  copyCloudinaryUpload,
  copyVerifiedOriginal,
  destroyCloudinaryImage,
  listAllCloudinaryImages,
  listCloudinaryImages,
  lookupCloudinaryImage,
  lookupCloudinaryImages,
  parseCloudinaryDeliveryUrl,
  parseCloudinaryUploadSource,
  prepareCloudinaryUploadFields,
  readCloudinaryImageDetails,
  readCloudinaryUsage,
  uploadRemoteImage,
} from "./cloudinary.ts";
import { assetCopyFailure } from "./submission_asset_copy.ts";

const config = {
  cloudName: "test-cloud",
  apiKey: "test-key",
  apiSecret: "test-secret",
};
const digest = "a".repeat(64);
const publicId = `content_submissions/${digest}`;
const deliveryUrl =
  `https://res.cloudinary.com/test-cloud/image/upload/v1/${publicId}.png`;

Deno.test("parses only the generic configured Cloudinary delivery identity", () => {
  assertEquals(
    parseCloudinaryDeliveryUrl(deliveryUrl, "test-cloud")?.href,
    deliveryUrl,
  );
  assertEquals(parseCloudinaryDeliveryUrl(deliveryUrl, "wrong-cloud"), null);
  assertEquals(
    parseCloudinaryDeliveryUrl(
      "http://res.cloudinary.com/test-cloud/image/upload/x",
      "test-cloud",
    ),
    null,
  );
  assertEquals(
    parseCloudinaryDeliveryUrl(
      "https://example.test/test-cloud/image/upload/x",
      "test-cloud",
    ),
    null,
  );
});

Deno.test("Cloudinary signature sorts signed parameters before hashing", async () => {
  assertEquals(
    await cloudinarySignature(
      { timestamp: 1315060510 },
      "abcd",
    ),
    "a21ad0f63beb4de2e5575204b79ab90bffb02c10",
  );
});

Deno.test("an import stored under another name than the recorded one is refused", async () => {
  await assertRejects(
    () =>
      uploadRemoteImage({
        sourceUrl: "https://example.test/source-image",
        publicId: "recorded",
        config,
        fetchImpl: () =>
          Promise.resolve(Response.json({
            secure_url:
              "https://res.cloudinary.com/test-cloud/image/upload/image",
            width: 10,
            height: 20,
            public_id: "other",
            format: "webp",
          })),
      }),
    CloudinaryUploadError,
    "another name",
  );
});

async function uploadMimeType(format: unknown): Promise<string | null> {
  const result = await uploadRemoteImage({
    sourceUrl: "https://example.test/source-image",
    publicId: "test-image",
    config,
    fetchImpl: () =>
      Promise.resolve(
        new Response(JSON.stringify({
          secure_url:
            "https://res.cloudinary.com/test-cloud/image/upload/image",
          width: 10,
          height: 20,
          public_id: "test-image",
          format,
        })),
      ),
  });
  return result.mimeType;
}

Deno.test("Cloudinary upload maps only known image formats to explicit MIME types", async () => {
  assertEquals(await uploadMimeType("jpg"), "image/jpeg");
  assertEquals(await uploadMimeType(" JPEG "), "image/jpeg");
  assertEquals(await uploadMimeType("png"), "image/png");
  assertEquals(await uploadMimeType("svg"), "image/svg+xml");
  assertEquals(await uploadMimeType("tif"), "image/tiff");
  assertEquals(await uploadMimeType("webp"), "image/webp");
});

Deno.test("Cloudinary upload leaves missing and unknown MIME types null", async () => {
  assertEquals(await uploadMimeType(null), null);
  assertEquals(await uploadMimeType("unrecognized-image-format"), null);
});

Deno.test("trusted importer upload signs stripping and the verified formats", async () => {
  await uploadRemoteImage({
    sourceUrl: "https://example.test/source-image?size=small",
    publicId: "test-image",
    config,
    fetchImpl: async (_input, init) => {
      const form = init?.body as FormData;
      const fields = Object.fromEntries(form.entries());
      assertEquals(fields.file, "https://example.test/source-image?size=small");
      assertEquals(fields.api_key, config.apiKey);
      assertEquals(typeof fields.timestamp, "string");
      assertEquals(Object.keys(fields).sort(), [
        "allowed_formats",
        "api_key",
        "file",
        "overwrite",
        "public_id",
        "signature",
        "timestamp",
        "transformation",
      ]);
      assertEquals([fields.public_id, fields.overwrite], [
        "test-image",
        "false",
      ]);
      assertEquals(fields.transformation, "fl_force_strip.awebp,f_webp");
      assertEquals(fields.allowed_formats, "jpg,png,webp,heic,gif");
      assertEquals(
        fields.signature,
        await cloudinarySignature(
          {
            public_id: "test-image",
            overwrite: "false",
            timestamp: fields.timestamp as string,
            transformation: "fl_force_strip.awebp,f_webp",
            allowed_formats: "jpg,png,webp,heic,gif",
          },
          config.apiSecret,
        ),
      );
      return Promise.resolve(
        new Response(JSON.stringify({
          secure_url:
            "https://res.cloudinary.com/test-cloud/image/upload/image",
          width: 10,
          height: 20,
          public_id: "test-image",
        })),
      );
    },
  });
});

Deno.test("prepares bounded client upload fields with explicit overwrite protection", async () => {
  const fields = await prepareCloudinaryUploadFields({
    intent: {
      contentSha256: "a".repeat(64),
      maxWidth: 1200,
      maxHeight: 800,
      tags: ["content-submission", "photo"],
      context: new Map([
        ["space key", "a b"],
        ["special", "&=|%~"],
        ["unicode", "è"],
        ["empty", ""],
      ]),
    },
    config,
    uploadPreset: "content_submission_signed",
    nowUnixSeconds: 1_715_060_510,
  });

  assertEquals(fields, {
    api_key: "test-key",
    public_id: `content_submissions/${"a".repeat(64)}`,
    timestamp: "1715060510",
    overwrite: "false",
    upload_preset: "content_submission_signed",
    transformation: "w_1200,h_800,c_limit,fl_force_strip.awebp,f_webp",
    tags: "content-submission,photo",
    context: "space+key=a+b|special=%26%3D%7C%25~|unicode=%C3%A8|empty=",
    signature: await cloudinarySignature({
      public_id: `content_submissions/${"a".repeat(64)}`,
      timestamp: "1715060510",
      overwrite: "false",
      upload_preset: "content_submission_signed",
      transformation: "w_1200,h_800,c_limit,fl_force_strip.awebp,f_webp",
      tags: "content-submission,photo",
      context: "space+key=a+b|special=%26%3D%7C%25~|unicode=%C3%A8|empty=",
    }, "test-secret"),
  });
});

Deno.test("strips metadata also when both client dimensions are absent", async () => {
  const fields = await prepareCloudinaryUploadFields({
    intent: {
      contentSha256: "b".repeat(64),
      maxWidth: null,
      maxHeight: null,
      tags: [],
      context: new Map(),
    },
    config,
    uploadPreset: "content_submission_signed",
    nowUnixSeconds: 1,
  });

  assertEquals(fields.transformation, "fl_force_strip.awebp,f_webp");
  assertEquals(
    fields.signature,
    await cloudinarySignature({
      public_id: `content_submissions/${"b".repeat(64)}`,
      timestamp: "1",
      overwrite: "false",
      upload_preset: "content_submission_signed",
      transformation: "fl_force_strip.awebp,f_webp",
    }, config.apiSecret),
  );
  assertEquals(fields.overwrite, "false");
});

Deno.test("looks up a valid duplicate with server-only Basic authentication", async () => {
  let authorization: string | null = null;
  const result = await lookupCloudinaryImage({
    publicId,
    config,
    fetchImpl: (input, init) => {
      assertEquals(
        String(input),
        `https://api.cloudinary.com/v1_1/test-cloud/resources/image/upload/${publicId}`,
      );
      authorization = new Headers(init?.headers).get("Authorization");
      return Promise.resolve(
        new Response(JSON.stringify({
          public_id: publicId,
          secure_url: deliveryUrl,
          width: 1200,
          height: 800,
          format: "png",
        })),
      );
    },
  });

  assertEquals(result, {
    secureUrl: deliveryUrl,
    width: 1200,
    height: 800,
    mimeType: "image/png",
    durationSeconds: null,
  });
  assertEquals(authorization, "Basic dGVzdC1rZXk6dGVzdC1zZWNyZXQ=");
});

Deno.test("maps a missing Cloudinary duplicate to null", async () => {
  const result = await lookupCloudinaryImage({
    publicId,
    config,
    fetchImpl: () => Promise.resolve(new Response(null, { status: 404 })),
  });

  assertEquals(result, null);
});

Deno.test("classifies Cloudinary lookup authentication failures as non-fallbackable", async () => {
  for (const status of [401, 403]) {
    await assertRejects(
      () =>
        lookupCloudinaryImage({
          publicId: "content_submissions/abc",
          config,
          fetchImpl: () => Promise.resolve(new Response(null, { status })),
        }),
      CloudinaryLookupAuthenticationError,
    );
  }
});

Deno.test("rejects malformed and operational duplicate lookup responses", async () => {
  const malformedLookup = (body: unknown) =>
    lookupCloudinaryImage({
      publicId: "content_submissions/abc",
      config,
      fetchImpl: () =>
        Promise.resolve(
          new Response(JSON.stringify(body)),
        ),
    });
  const failedLookup = () =>
    lookupCloudinaryImage({
      publicId: "content_submissions/abc",
      config,
      fetchImpl: () =>
        Promise.resolve(
          new Response("upstream failure", {
            status: 500,
          }),
        ),
    });

  await assertRejects(
    () =>
      malformedLookup({
        public_id: "different",
        secure_url: "https://res.cloudinary.com/test-cloud/image/upload/v1/a",
        width: 1,
        height: 1,
      }),
    CloudinaryLookupError,
  );
  await assertRejects(
    () =>
      malformedLookup({
        public_id: "content_submissions/abc",
        secure_url: "https://example.test/not-cloudinary.png",
        width: 1,
        height: 1,
      }),
    CloudinaryLookupError,
  );
  await assertRejects(
    () =>
      malformedLookup({
        public_id: "content_submissions/abc",
        secure_url: "https://res.cloudinary.com/wrong-cloud/image/upload/v1/a",
        width: 1,
        height: 1,
      }),
    CloudinaryLookupError,
  );
  await assertRejects(
    () =>
      malformedLookup({
        public_id: "content_submissions/abc",
        secure_url: "https://res.cloudinary.com/test-cloud/image/upload/v1/a",
        width: Number.MAX_SAFE_INTEGER + 1,
        height: 1,
      }),
    CloudinaryLookupError,
  );
  await assertRejects(failedLookup, CloudinaryLookupError);
  await assertRejects(
    () =>
      lookupCloudinaryImage({
        publicId: "content_submissions/abc",
        config,
        fetchImpl: () => Promise.reject(new Error("network unavailable")),
      }),
    CloudinaryLookupError,
  );
});

Deno.test("lookup timeout during response body consumption is fallbackable", async () => {
  await assertRejects(
    () =>
      lookupCloudinaryImage({
        publicId: "content_submissions/abc",
        config,
        timeoutMs: 1,
        fetchImpl: (_input, init) => {
          const signal = init?.signal;
          return Promise.resolve(
            new Response(
              new ReadableStream({
                start(controller) {
                  signal?.addEventListener(
                    "abort",
                    () => controller.error(signal.reason),
                    { once: true },
                  );
                },
              }),
            ),
          );
        },
      }),
    CloudinaryLookupError,
  );
});

Deno.test("remote upload timeout includes response body consumption", async () => {
  await assertRejects(() =>
    uploadRemoteImage({
      sourceUrl: "https://example.test/source-image",
      publicId: "test-image",
      config,
      timeoutMs: 1,
      fetchImpl: (_input, init) => {
        const signal = init?.signal;
        return Promise.resolve(
          new Response(
            new ReadableStream({
              start(controller) {
                signal?.addEventListener(
                  "abort",
                  () => controller.error(signal.reason),
                  { once: true },
                );
              },
            }),
          ),
        );
      },
    })
  );
});

Deno.test("destroy confirms only a successful HTTP response with result ok", async () => {
  let requests = 0;
  await destroyCloudinaryImage({
    publicId,
    config,
    fetchImpl: (input, init) => {
      requests++;
      assertEquals(
        input,
        "https://api.cloudinary.com/v1_1/test-cloud/image/destroy",
      );
      assertEquals(init?.method, "POST");
      assertEquals((init?.body as FormData).get("public_id"), publicId);
      assertEquals((init?.body as FormData).get("invalidate"), "true");
      return Promise.resolve(new Response(JSON.stringify({ result: "ok" })));
    },
  });
  assertEquals(requests, 1);
});

Deno.test("destroy leaves rejected, absent and malformed results unconfirmed without retry", async (t) => {
  for (
    const [name, body, status] of [
      ["HTTP failure", '{"result":"ok"}', 500],
      ["not found", '{"result":"not found"}', 200],
      ["unexpected result", '{"result":"unexpected"}', 200],
      ["missing result", "{}", 200],
      ["null", "null", 200],
      ["array", '[{"result":"ok"}]', 200],
      ["non-string result", '{"result":true}', 200],
      ["malformed JSON", '{"result":', 200],
      ["empty body", "", 200],
      ["secret-bearing error body", '{"error":"test-secret test-key"}', 200],
    ] as const
  ) {
    await t.step(name, async () => {
      let requests = 0;
      const error = await assertRejects(() =>
        destroyCloudinaryImage({
          publicId,
          config,
          fetchImpl: () => {
            requests++;
            return Promise.resolve(new Response(body, { status }));
          },
        }), Error);
      assertEquals(error.message, "Cloudinary destroy was not confirmed");
      assertEquals(requests, 1);
    });
  }
});

Deno.test("destroy sanitizes a lost transport response without retry", async () => {
  let requests = 0;
  const error = await assertRejects(() =>
    destroyCloudinaryImage({
      publicId,
      config,
      fetchImpl: () => {
        requests++;
        return Promise.reject(
          new Error("test-secret test-key upstream payload"),
        );
      },
    }), Error);
  assertEquals(error.message, "Cloudinary destroy was not confirmed");
  assertEquals(requests, 1);
});

Deno.test("destroy timeout includes response body consumption", async () => {
  let requests = 0;
  const error = await assertRejects(() =>
    destroyCloudinaryImage({
      publicId,
      config,
      timeoutMs: 1,
      fetchImpl: (_input, init) => {
        requests++;
        const signal = init?.signal;
        return Promise.resolve(
          new Response(
            new ReadableStream({
              start(controller) {
                signal?.addEventListener("abort", () =>
                  controller.error(signal.reason), {
                  once: true,
                });
              },
            }),
          ),
        );
      },
    }), Error);
  assertEquals(error.message, "Cloudinary destroy was not confirmed");
  assertEquals(requests, 1);
});

Deno.test("an upload source is only a versioned upload of the configured cloud", () => {
  const base = "https://res.cloudinary.com/test-cloud/image/upload";
  assertEquals(
    parseCloudinaryUploadSource(`${base}/v12/${publicId}.webp`, "test-cloud"),
    { publicId, version: "12" },
  );
  for (
    const url of [
      `${base}/${publicId}.webp`,
      `${base}/v0/${publicId}.webp`,
      `${base}/v12/${publicId}`,
      `${base}/v12/${publicId}.webp?x=1`,
      `${base}/w_400/v12/${publicId}.webp`,
      `${base}/v12/submissions/0f8fad5b-d9cb-469f-a165-70867728950e.webp`,
      `${base}/v12/random.webp`,
      `https://res.cloudinary.com/other/image/upload/v12/${publicId}.webp`,
      `https://example.test/test-cloud/image/upload/v12/${publicId}.webp`,
    ]
  ) assertEquals(parseCloudinaryUploadSource(url, "test-cloud"), null, url);
});

const source = { publicId, version: "1766000000" };

function copyResponse(form: FormData, overrides: Record<string, unknown> = {}) {
  const id = form.get("public_id");
  return new Response(JSON.stringify({
    public_id: id,
    secure_url:
      `https://res.cloudinary.com/test-cloud/image/upload/v1766000100/${id}.webp`,
    width: 640,
    height: 480,
    format: "webp",
    created_at: "2026-12-27T10:00:00Z",
    ...overrides,
  }));
}

Deno.test("copies from the server-built source into a new unique stripped image", async () => {
  const ids = new Set<string>();
  for (let n = 0; n < 2; n++) {
    let id = "";
    const copy = await copyCloudinaryUpload({
      source,
      config,
      fetchImpl: async (input, init) => {
        assertEquals(
          input,
          "https://api.cloudinary.com/v1_1/test-cloud/image/upload",
        );
        const form = init?.body as FormData;
        const { file, api_key, signature, ...signed } = Object.fromEntries(
          form.entries(),
        ) as Record<string, string>;
        id = signed.public_id;
        assertEquals(
          file,
          `https://res.cloudinary.com/test-cloud/image/upload/v1766000000/${publicId}`,
        );
        assertEquals(api_key, config.apiKey);
        assertMatch(
          id,
          /^submissions\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/,
        );
        assertEquals(signed, {
          public_id: id,
          overwrite: "false",
          // The quality is what makes Cloudinary store WebP in any case.
          transformation: "fl_force_strip.awebp,f_webp,q_80",
          allowed_formats: "jpg,png,webp,heic,gif",
          timestamp: signed.timestamp,
        });
        assertEquals(
          signature,
          await cloudinarySignature(signed, config.apiSecret),
        );
        return copyResponse(form);
      },
    });
    assertEquals(copy, {
      url:
        `https://res.cloudinary.com/test-cloud/image/upload/v1766000100/${id}.webp`,
      width: 640,
      height: 480,
      mimeType: "image/webp",
      createdAt: "2026-12-27T10:00:00Z",
    });
    ids.add(id);
  }
  assertEquals(ids.size, 2);
});

/** Runs a copy that fails, answering the following lookup of the upload. */
async function failedCopy(
  copy: (form: FormData, signal: AbortSignal) => Promise<Response>,
  lookup: () => Promise<Response>,
): Promise<{ error: Error; requests: string[] }> {
  const requests: string[] = [];
  const error = await assertRejects(
    () =>
      copyCloudinaryUpload({
        source,
        config,
        timeoutMs: 50,
        fetchImpl: (input, init) => {
          requests.push(`${init?.method ?? "GET"} ${input}`);
          return init?.method === "POST"
            ? copy(init.body as FormData, init.signal as AbortSignal)
            : lookup();
        },
      }),
    Error,
  );
  return { error, requests };
}

const existingUpload = () =>
  Promise.resolve(
    new Response(JSON.stringify({
      public_id: publicId,
      secure_url: deliveryUrl,
      width: 1,
      height: 1,
    })),
  );
const refusedCopy = () => Promise.resolve(new Response("{}", { status: 400 }));

Deno.test("only an authoritative lookup proves that an upload is gone", async (t) => {
  const missing = () => Promise.resolve(new Response(null, { status: 404 }));
  const { error, requests } = await failedCopy(refusedCopy, missing);
  assert(error instanceof CloudinaryAssetUnavailableError);
  assertEquals(requests, [
    "POST https://api.cloudinary.com/v1_1/test-cloud/image/upload",
    `GET https://api.cloudinary.com/v1_1/test-cloud/resources/image/upload/${publicId}`,
  ]);

  for (
    const [name, lookup] of [
      ["existing upload", existingUpload],
      [
        "rate limited",
        () => Promise.resolve(new Response(null, { status: 420 })),
      ],
      [
        "unauthorized",
        () => Promise.resolve(new Response(null, { status: 401 })),
      ],
      [
        "server error",
        () => Promise.resolve(new Response(null, { status: 500 })),
      ],
      [
        "network error",
        () => Promise.reject(new TypeError("test-secret unreachable")),
      ],
      ["malformed", () => Promise.resolve(new Response("{"))],
    ] as const
  ) {
    await t.step(name, async () => {
      const { error } = await failedCopy(refusedCopy, lookup);
      assert(error instanceof CloudinaryCopyUnavailableError);
    });
  }
});

Deno.test("a copy answer that is not the requested image is never returned", async (t) => {
  const other = "submissions/0f8fad5b-d9cb-469f-a165-70867728950e";
  for (
    const overrides of [
      { public_id: other },
      { public_id: undefined },
      { secure_url: deliveryUrl },
      {
        secure_url:
          `https://res.cloudinary.com/test-cloud/image/upload/v1/${other}.webp`,
      },
      { format: "jpg" },
      { width: 0 },
      { height: null },
      { created_at: undefined },
      { created_at: "yesterday" },
    ]
  ) {
    await t.step(JSON.stringify(overrides), async () => {
      const { error } = await failedCopy(
        (form) => Promise.resolve(copyResponse(form, overrides)),
        existingUpload,
      );
      assert(error instanceof CloudinaryCopyUnavailableError);
    });
  }
});

Deno.test("a failed copy is logged as one bounded category", async (t) => {
  const secret = "test-secret https://example.test/private";
  const other = "submissions/0f8fad5b-d9cb-469f-a165-70867728950e";
  const answer = (overrides: Record<string, unknown>) => (form: FormData) =>
    Promise.resolve(copyResponse(form, overrides));
  const jpeg = (form: FormData) =>
    Promise.resolve(copyResponse(form, {
      format: "jpg",
      secure_url:
        `https://res.cloudinary.com/test-cloud/image/upload/v1766000100/${
          form.get("public_id")
        }.jpg`,
    }));
  const lookupFails = () => Promise.reject(new TypeError(secret));
  const lookupMissing = () =>
    Promise.resolve(new Response(null, { status: 404 }));
  for (
    const [reasons, copy, lookup] of [
      // The production incident of 2026-12-27.
      ["stored_format:image/jpeg", jpeg, existingUpload],
      ["stored_format:image/gif", answer({ format: "gif" }), existingUpload],
      ["stored_format:unknown", answer({ format: secret }), existingUpload],
      ["stored_identity", answer({ public_id: other }), existingUpload],
      ["stored_identity", answer({ secure_url: deliveryUrl }), existingUpload],
      ["response_shape", answer({ created_at: secret }), existingUpload],
      ["response_shape", answer({ width: 0 }), existingUpload],
      [
        "response_shape",
        () => Promise.resolve(new Response(secret)),
        existingUpload,
      ],
      [
        "http_400",
        () =>
          Promise.resolve(
            Response.json({ error: { message: secret } }, { status: 400 }),
          ),
        existingUpload,
      ],
      ["network", () => Promise.reject(new TypeError(secret)), existingUpload],
      [
        "timeout",
        (_form, signal) =>
          new Promise((_resolve, reject) =>
            signal.addEventListener("abort", () => reject(signal.reason), {
              once: true,
            })
          ),
        existingUpload,
      ],
      ["stored_format:image/jpeg+source_lookup_failed", jpeg, lookupFails],
      ["http_400+source_missing", refusedCopy, lookupMissing],
      // Both facts stay, and the missing upload decides the answer.
      ["stored_format:image/jpeg+source_missing", jpeg, lookupMissing],
    ] as Array<[
      string,
      (form: FormData, signal: AbortSignal) => Promise<Response>,
      () => Promise<Response>,
    ]>
  ) {
    await t.step(reasons, async () => {
      const { error } = await failedCopy(copy, lookup);
      const failure = assetCopyFailure([error]);
      assertEquals(failure.reasons, reasons);
      assertEquals(
        [failure.status, failure.code],
        lookup === lookupMissing
          ? [409, "ASSET_UNAVAILABLE"]
          : [503, "ASSET_COPY_UNAVAILABLE"],
      );
    });
  }
  assertEquals(
    assetCopyFailure([
      new Error(secret),
      new CloudinaryCopyUnavailableError(new Error(secret)),
    ]).reasons,
    "unexpected,unexpected",
  );
});

Deno.test("a copy timeout is not proof of absence", async () => {
  const hang = (init?: RequestInit) =>
    new Promise<Response>((_resolve, reject) =>
      init?.signal?.addEventListener(
        "abort",
        () => reject(init.signal?.reason),
        { once: true },
      )
    );
  await assertRejects(
    () =>
      copyCloudinaryUpload({
        source,
        config,
        timeoutMs: 1,
        fetchImpl: (_input, init) => hang(init),
      }),
    CloudinaryCopyUnavailableError,
  );
});

function listingPage(ids: string[], nextCursor?: string): Response {
  return new Response(JSON.stringify({
    resources: ids.map((public_id) => ({
      public_id,
      created_at: "2026-12-01T00:00:00Z",
      bytes: 1,
    })),
    ...(nextCursor ? { next_cursor: nextCursor } : {}),
  }));
}

Deno.test("lists a prefix to its end, 500 per page", async () => {
  const requests: URL[] = [];
  const pages = [["a", "b"], [], ["c"]];
  const result = await listCloudinaryImages({
    prefix: "submissions/",
    config,
    maxPages: 3,
    fetchImpl: (input, init) => {
      requests.push(new URL(String(input)));
      assertEquals(
        new Headers(init?.headers).get("Authorization"),
        "Basic dGVzdC1rZXk6dGVzdC1zZWNyZXQ=",
      );
      const n = requests.length;
      return Promise.resolve(
        listingPage(pages[n - 1], n < 3 ? `cursor=${n}&` : undefined),
      );
    },
  });
  assertEquals(result.images.map((image) => image.publicId), ["a", "b", "c"]);
  assertEquals(result.images[0].createdAt, "2026-12-01T00:00:00Z");
  assertEquals([result.pages, result.complete], [3, true]);
  assertEquals(
    requests.map((url) => [
      url.pathname,
      url.searchParams.get("prefix"),
      url.searchParams.get("max_results"),
      url.searchParams.get("next_cursor"),
    ]),
    [null, "cursor=1&", "cursor=2&"].map((cursor) => [
      "/v1_1/test-cloud/resources/image/upload",
      "submissions/",
      "500",
      cursor,
    ]),
  );
});

Deno.test("a listing stopped before its end is incomplete and keeps its images", async (t) => {
  for (
    const [name, second] of [
      ["HTTP error", () => new Response(null, { status: 420 })],
      ["malformed JSON", () => new Response("{")],
      ["no resources", () => new Response("{}")],
      [
        "image without date",
        () => new Response(JSON.stringify({ resources: [{ public_id: "b" }] })),
      ],
      [
        "invalid cursor",
        () => new Response(JSON.stringify({ resources: [], next_cursor: 1 })),
      ],
    ] as const
  ) {
    await t.step(name, async () => {
      let requests = 0;
      const result = await listCloudinaryImages({
        prefix: "submissions/",
        config,
        maxPages: 10,
        fetchImpl: () =>
          Promise.resolve(
            ++requests === 1 ? listingPage(["a"], "next") : second(),
          ),
      });
      assertEquals(result.images.map((image) => image.publicId), ["a"]);
      assertEquals([result.pages, result.complete, requests], [1, false, 2]);
    });
  }
  await t.step("page cap and time limit", async () => {
    let requests = 0;
    const endless = () =>
      Promise.resolve(listingPage([`${++requests}`], "next"));
    const list = (maxPages: number, mayContinue?: () => boolean) =>
      listCloudinaryImages({
        prefix: "submissions/",
        config,
        maxPages,
        mayContinue,
        fetchImpl: endless,
      });
    const capped = await list(2);
    assertEquals([capped.pages, capped.complete, requests], [2, false, 2]);
    assertEquals((await list(0)).complete, false);
    const timed = await list(9, () => requests < 4);
    assertEquals([timed.pages, timed.complete, requests], [2, false, 4]);
  });
});

Deno.test("destroy outcomes separate refusals from unknown results", async (t) => {
  const respond = (body: string, status = 200) => () =>
    Promise.resolve(new Response(body, { status }));
  for (
    const [expected, fetchImpl] of [
      ["ok", respond('{"result":"ok"}')],
      ["not_found", respond('{"result":"not found"}')],
      ["failed", respond('{"result":"error"}')],
      ["failed", respond("{}", 400)],
      ["failed", respond("{}", 401)],
      ["failed", respond("{}", 420)],
      ["unknown", respond("{}", 408)],
      ["unknown", respond('{"result":"ok"}', 500)],
      ["unknown", respond("{")],
      ["unknown", respond("{}")],
      ["unknown", () => Promise.reject(new TypeError("lost"))],
    ] as const
  ) {
    await t.step(expected, async () => {
      assertEquals(
        await attemptCloudinaryDestroy({ publicId, config, fetchImpl }),
        expected,
      );
    });
  }
});

Deno.test("a historical original is copied from its bytes, without its profile", async () => {
  const bytes = new Uint8Array([1, 2, 3]);
  const names = new Set<string>();
  for (let n = 0; n < 2; n++) {
    const copy = await copyVerifiedOriginal({
      bytes,
      config,
      fetchImpl: async (input, init) => {
        assertEquals(
          input,
          "https://api.cloudinary.com/v1_1/test-cloud/image/upload",
        );
        const form = init?.body as FormData;
        const { file, api_key, signature, ...signed } = Object.fromEntries(
          form.entries(),
        ) as Record<string, string> & { file: File };
        assertEquals(new Uint8Array(await file.arrayBuffer()), bytes);
        assertEquals(api_key, config.apiKey);
        assertMatch(
          signed.public_id,
          /^submissions\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/,
        );
        names.add(signed.public_id);
        assertEquals(signed, {
          public_id: signed.public_id,
          overwrite: "false",
          transformation: "fl_force_strip.awebp.strip_profile,f_webp,q_80",
          allowed_formats: "jpg,png,webp,heic,gif",
          timestamp: signed.timestamp,
        });
        assertEquals(
          signature,
          await cloudinarySignature(signed, config.apiSecret),
        );
        return copyResponse(form);
      },
    });
    assertEquals(copy.url.includes([...names][n]), true);
    assertEquals([copy.mimeType, copy.createdAt], [
      "image/webp",
      "2026-12-27T10:00:00Z",
    ]);
  }
  // A name is never used twice, also after a lost answer.
  assertEquals(names.size, 2);
});

Deno.test("a stored historical copy with another format, name or URL is refused", async (t) => {
  const other = "submissions/0f8fad5b-d9cb-469f-a165-70867728950e";
  const at = "https://res.cloudinary.com/test-cloud/image/upload";
  for (
    const [reason, overrides] of [
      ["stored_format:image/jpeg", { format: "jpg" }],
      ["stored_identity", { public_id: other }],
      ["stored_identity", { secure_url: `${at}/v1/${other}.webp` }],
      ["stored_identity", { secure_url: deliveryUrl }],
      ["response_shape", { created_at: "yesterday" }],
      ["response_shape", { height: 0 }],
    ] as const
  ) {
    await t.step(`${reason} ${Object.keys(overrides)}`, async () => {
      const error = await assertRejects(
        () =>
          copyVerifiedOriginal({
            bytes: new Uint8Array([1]),
            config,
            fetchImpl: (_input, init) =>
              Promise.resolve(copyResponse(init?.body as FormData, overrides)),
          }),
        CloudinaryUploadError,
      );
      assertEquals(error.reason, reason);
    });
  }
});

const allowance = {
  "x-featureratelimit-remaining": "321",
  "x-featureratelimit-reset": "Wed, 30 Dec 2026 11:00:00 GMT",
};
const left = { remaining: 321, renewsAt: "2026-12-30T11:00:00.000Z" };

const stored = (
  public_id: string,
  overrides: Record<string, unknown> = {},
) => ({
  asset_id: `asset of ${public_id}`,
  public_id,
  version: 1766000000,
  format: "jpg",
  bytes: 1000,
  width: 640,
  height: 480,
  created_at: "2026-12-01T10:00:00Z",
  ...overrides,
});
const image = (publicId: string) => ({
  assetId: `asset of ${publicId}`,
  publicId,
  version: 1766000000,
  format: "jpg",
  bytes: 1000,
  width: 640,
  height: 480,
  createdAt: "2026-12-01T10:00:00Z",
});

/** Answers the requests in order, and records their URLs. */
function adminApi(...answers: (Record<string, unknown> | Response | Error)[]) {
  const urls: URL[] = [];
  return {
    urls,
    config,
    fetchImpl: (input: string | URL | Request, init?: RequestInit) => {
      urls.push(new URL(String(input)));
      assertEquals(init?.method, undefined);
      assertEquals(
        new Headers(init?.headers).get("authorization"),
        `Basic ${btoa("test-key:test-secret")}`,
      );
      const answer = answers.shift();
      if (answer === undefined) throw new Error("Unexpected request");
      return answer instanceof Error ? Promise.reject(answer) : Promise.resolve(
        answer instanceof Response
          ? answer
          : Response.json(answer, { headers: allowance }),
      );
    },
  };
}

async function adminFailure(action: () => Promise<unknown>) {
  const { reason, allowance } = await assertRejects(
    action,
    CloudinaryAdminError,
  );
  return { reason, allowance };
}

const status = (code: number, headers: HeadersInit = allowance) =>
  new Response(null, { status: code, headers });
const badImages = [
  { asset_id: undefined },
  { public_id: "" },
  { version: "1766000000" },
  { format: null },
  { bytes: 0 },
  { width: -1 },
  { height: 1.5 },
  { created_at: "yesterday" },
];

Deno.test("the listing of the account has every page and the calls left", async () => {
  const api = adminApi(
    { resources: [stored("one"), stored("two")], next_cursor: "next&page" },
    { resources: [stored("content_submissions/three")] },
  );
  assertEquals(await listAllCloudinaryImages(api), {
    images: [image("one"), image("two"), image("content_submissions/three")],
    allowance: left,
  });
  assertEquals(
    api.urls.map(({ pathname, searchParams }) => [
      pathname,
      Object.fromEntries(searchParams),
    ]),
    [
      ["/v1_1/test-cloud/resources/image/upload", { max_results: "500" }],
      ["/v1_1/test-cloud/resources/image/upload", {
        max_results: "500",
        next_cursor: "next&page",
      }],
    ],
  );
});

Deno.test("an incomplete listing is an error, never a shorter list", async (t) => {
  const first = { resources: [stored("one")], next_cursor: "a" };
  const cases: [string, Parameters<typeof adminApi>][] = [
    ["no_usable_answer", [first, new TypeError("test-secret")]],
    ["no_usable_answer", [first, new Response("{", { headers: allowance })]],
    ["http_500", [first, status(500)]],
    ["http_420", [first, status(420)]],
    ["response_shape", [first, status(404)]],
    ["response_shape", [first, {}]],
    ["allowance_missing", [Response.json({ resources: [] })]],
    // Cloudinary would go round without an end.
    ["cursor", [first, { resources: [stored("two")], next_cursor: "a" }]],
    ["cursor", [{ resources: [], next_cursor: 3 }]],
    ["image_listed_twice", [first, { resources: [stored("one")] }]],
    ...badImages.map((bad): [string, Parameters<typeof adminApi>] => [
      "image_shape",
      [first, { resources: [stored("two", bad)] }],
    ]),
  ];
  for (const [reason, answers] of cases) {
    await t.step(reason, async () => {
      const failure = await adminFailure(() =>
        listAllCloudinaryImages(adminApi(...answers))
      );
      assertEquals(failure.reason, reason);
      if (reason === "http_420") assertEquals(failure.allowance, left);
    });
  }
});

Deno.test("a lookup asks for encoded names and says which are there", async () => {
  const names = ["Città & borgo", "content_submissions/two", "gone"];
  const api = adminApi({ resources: [stored(names[1]), stored(names[0])] });
  const { images, allowance } = await lookupCloudinaryImages({
    ...api,
    publicIds: names,
  });
  assertEquals([...images.keys()].sort(), names.slice(0, 2));
  assertEquals(images.get(names[0]), image(names[0]));
  assertEquals(allowance, left);
  assertEquals(
    api.urls[0].search,
    "?public_ids%5B%5D=Citt%C3%A0+%26+borgo&" +
      "public_ids%5B%5D=content_submissions%2Ftwo&public_ids%5B%5D=gone&" +
      "max_results=100",
  );
});

Deno.test("a lookup never makes an image look absent", async (t) => {
  const lookup = (
    publicIds: string[],
    ...answers: Parameters<typeof adminApi>
  ) =>
    adminFailure(() =>
      lookupCloudinaryImages({ ...adminApi(...answers), publicIds })
    );
  for (
    const [reason, answer] of [
      ["http_500", status(500)],
      ["response_shape", status(404)],
      ["response_shape", { resources: [], next_cursor: "more" }],
      ["image_shape", { resources: [stored("other")] }],
      ["image_shape", { resources: [stored("one"), stored("one")] }],
      ...badImages.map((bad) =>
        ["image_shape", { resources: [stored("one", bad)] }] as const
      ),
    ] as const
  ) {
    await t.step(reason, async () => {
      assertEquals((await lookup(["one"], answer)).reason, reason);
    });
  }
  // Cloudinary cannot find a name with a plus sign, and answers without it.
  for (
    const names of [[], ["a+b"], Array.from({ length: 101 }, (_, n) => `${n}`)]
  ) assertEquals((await lookup(names)).reason, "names_not_supported");
});

const etag = "0123456789abcdef0123456789abcdef";
const derived = (...names: string[]) =>
  names.map((name) => ({
    secure_url: `https://res.cloudinary.com/test-cloud/image/upload/${name}`,
  }));

Deno.test("the details hold the etag and every derived URL, and no other metadata", async () => {
  const name = "folder/Città?";
  const personal = {
    media_metadata: { GPSLatitude: "41.5" },
    url: "http://res.cloudinary.com/private",
  };
  const api = adminApi(
    stored(name, {
      etag,
      derived: derived("a", "b"),
      derived_next_cursor: "next&page",
      tags: ["tag"],
      context: { custom: { credit: "somebody" } },
      ...personal,
    }),
    stored(name, { etag, derived: derived("c"), ...personal }),
  );
  assertEquals(await readCloudinaryImageDetails({ ...api, publicId: name }), {
    image: {
      ...image(name),
      etag,
      derivedUrls: derived("a", "b", "c").map(({ secure_url }) => secure_url),
      tags: ["tag"],
      context: { credit: "somebody" },
    },
    allowance: left,
  });
  assertEquals(
    api.urls.map(({ pathname, searchParams }) => [
      pathname,
      Object.fromEntries(searchParams),
    ]),
    [
      [
        "/v1_1/test-cloud/resources/image/upload/folder/Citt%C3%A0%3F",
        { media_metadata: "true", max_results: "100" },
      ],
      [
        "/v1_1/test-cloud/resources/image/upload/folder/Citt%C3%A0%3F",
        {
          media_metadata: "true",
          max_results: "100",
          derived_next_cursor: "next&page",
        },
      ],
    ],
  );
  assertEquals(
    await readCloudinaryImageDetails({
      ...adminApi(status(404)),
      publicId: "gone",
    }),
    { image: null, allowance: left },
  );
});

Deno.test("another page of the details never goes below the reserve", async () => {
  const pages = [
    stored("one", { etag, derived: derived("a"), derived_next_cursor: "b" }),
    stored("one", { etag, derived: derived("c") }),
  ];
  for (const reserve of [left.remaining, left.remaining - 1]) {
    const api = adminApi(...pages);
    const read = () =>
      readCloudinaryImageDetails({ ...api, publicId: "one", reserve });
    if (reserve < left.remaining) {
      assertEquals((await read()).image?.derivedUrls.length, 2);
    } else {
      assertEquals((await adminFailure(read)).reason, "allowance_low");
      assertEquals(api.urls.length, 1);
    }
  }
});

Deno.test("details without an etag or a page of derived URLs are an error", async (t) => {
  const whole = { etag, derived: [] };
  const first = stored("one", { ...whole, derived_next_cursor: "a" });
  const full = derived(...Array.from({ length: 100 }, (_, n) => `${n}`));
  const cases: [string, Parameters<typeof adminApi>][] = [
    ["etag_missing", [stored("one", { derived: [] })]],
    ["etag_missing", [stored("one", { ...whole, etag: "W/1" })]],
    ["response_shape", [stored("one", { etag })]],
    ["response_shape", [stored("one", { etag, derived: [{}] })]],
    ["response_shape", [stored("one", { ...whole, tags: [1] })]],
    ["response_shape", [stored("one", { ...whole, context: { a: {} } })]],
    ["image_shape", [stored("other", whole)]],
    ["http_500", [first, status(500)]],
    ["http_420", [first, status(420)]],
    ["cursor", [first, first]],
    // The next page only in the field of the listing.
    ["cursor", [stored("one", { etag, derived: full, next_cursor: "b" })]],
    // The image changed between two pages.
    ["image_changed", [first, status(404)]],
    ["image_changed", [first, stored("one", { ...whole, version: 2 })]],
    ["image_changed", [first, stored("one", { ...whole, asset_id: "x" })]],
    ...badImages.map((bad): [string, Parameters<typeof adminApi>] => [
      "image_shape",
      [stored("one", { ...whole, ...bad })],
    ]),
  ];
  for (const [reason, answers] of cases) {
    await t.step(reason, async () => {
      const failure = await adminFailure(() =>
        readCloudinaryImageDetails({ ...adminApi(...answers), publicId: "one" })
      );
      assertEquals(failure.reason, reason);
    });
  }
});

Deno.test("the usage gives the size of the account and the calls left", async () => {
  const api = adminApi({
    resources: 1189,
    bandwidth: { used_percent: 12.5 },
    transformations: {},
  });
  assertEquals(await readCloudinaryUsage(api), {
    images: 1189,
    used: { bandwidth: 12.5, transformations: null },
    allowance: left,
  });
  assertEquals(api.urls[0].pathname, "/v1_1/test-cloud/usage");
  assertEquals(
    (await adminFailure(() => readCloudinaryUsage(adminApi({})))).reason,
    "response_shape",
  );
});
