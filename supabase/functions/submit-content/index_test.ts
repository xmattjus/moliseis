import { assertEquals } from "jsr:@std/assert@1";
import type { User } from "npm:@supabase/supabase-js@2.112.3";

import {
  CloudinaryAssetUnavailableError,
  CloudinaryCopyUnavailableError,
  CloudinaryUploadError,
} from "../_shared/cloudinary.ts";
import type { CopiedSubmissionAsset } from "../_shared/submission_asset_copy.ts";
import { createHandler, type HandlerDependencies } from "./index.ts";
import type {
  PersistedContentSubmission,
  SubmissionStore,
  SubmissionStoreResult,
} from "./submission_store.ts";

const userId = "00000000-0000-4000-8000-000000000002";
const cloudName = "test-cloud";
const canonicalAssetUrl =
  `https://res.cloudinary.com/${cloudName}/image/upload/v1/content_submissions/${
    "a".repeat(64)
  }.jpg`;

const uploadUrl = (digit: string) =>
  `https://res.cloudinary.com/${cloudName}/image/upload/v1/content_submissions/${
    digit.repeat(64)
  }.jpg`;

/** Distinct per upload, with dimensions the client never reported. */
const copyOf = (url: string): CopiedSubmissionAsset => ({
  url: `https://res.cloudinary.com/${cloudName}/image/upload/v2/submissions/${
    url.at(-5)
  }.webp`,
  width: 640,
  height: 480,
  mime_type: "image/webp",
  duration_seconds: null,
  copy_created_at: "2026-12-27T10:00:00Z",
});

const submissionWithImages = (...digits: string[]) => ({
  ...validSubmission(),
  assets: digits.map((digit) => ({
    url: uploadUrl(digit),
    width: 1600,
    height: 1200,
    mime_type: "image/jpeg",
    duration_seconds: null,
  })),
});

const validSubmission = () => ({
  client_submission_id: "00000000-0000-4000-8000-000000000001",
  city: "Campobasso",
  name: "Teatro",
});

function user(): User {
  return { id: userId, aud: "authenticated", role: "authenticated" } as User;
}

function request(
  body: unknown,
  options: { method?: string; authorization?: string; contentLength?: string } =
    {},
): Request {
  const method = options.method ?? "POST";
  return new Request("https://example.test/submit-content", {
    method,
    headers: {
      "Content-Type": "application/json",
      ...(options.authorization === undefined
        ? { Authorization: "Bearer valid-token" }
        : options.authorization
        ? { Authorization: options.authorization }
        : {}),
      ...(options.contentLength
        ? { "Content-Length": options.contentLength }
        : {}),
    },
    body: method === "POST" ? JSON.stringify(body) : undefined,
  });
}

class FakeStore implements SubmissionStore {
  calls: Array<{ userId: string; submission: PersistedContentSubmission }> = [];
  lookups: Array<{ userId: string; clientSubmissionId: string }> = [];
  known: SubmissionStoreResult | null = null;
  lookupError: Error | null = null;
  result: SubmissionStoreResult = { outcome: "created", submissionId: 7 };
  error: Error | null = null;

  async findReplay(params: {
    userId: string;
    clientSubmissionId: string;
  }): Promise<SubmissionStoreResult | null> {
    this.lookups.push(params);
    if (this.lookupError) throw this.lookupError;
    return this.known;
  }

  /** The hourly limits of the SQL function, without the hour. */
  reserved = new Map<number, { userId: string; images: number }>();
  reservations = 0;
  releaseError: Error | null = null;

  async reserveCopies({ userId, images }: { userId: string; images: number }) {
    const total = (user?: string) =>
      [...this.reserved.values()].filter((held) =>
        !user || held.userId === user
      )
        .reduce((sum, held) => sum + held.images, 0);
    if (total(userId) + images > 25) return { outcome: "user_limit" as const };
    if (total() + images > 150) return { outcome: "global_limit" as const };
    this.reserved.set(++this.reservations, { userId, images });
    return { outcome: "reserved" as const, reservationId: this.reservations };
  }

  async releaseCopies(reservationId: number) {
    if (this.releaseError) throw this.releaseError;
    this.reserved.delete(reservationId);
  }

  async submit(params: {
    userId: string;
    submission: PersistedContentSubmission;
  }): Promise<SubmissionStoreResult> {
    this.calls.push(params);
    if (this.error) throw this.error;
    return this.result;
  }
}

function createHarness(overrides: Partial<HandlerDependencies> = {}) {
  const store = new FakeStore();
  const calls = {
    authenticate: 0,
    stores: 0,
    logs: [] as string[],
    copies: [] as string[],
  };
  const dependencies: HandlerDependencies = {
    cloudName,
    copyAsset: async (uploadUrl) => {
      calls.copies.push(uploadUrl);
      return copyOf(uploadUrl);
    },
    authenticate: async () => {
      calls.authenticate += 1;
      return user();
    },
    createStore: () => {
      calls.stores += 1;
      return store;
    },
    logFailure: (...details) => calls.logs.push(details.join(":")),
    ...overrides,
  };
  return { calls, handler: createHandler(dependencies), store };
}

async function responseJson(response: Response): Promise<unknown> {
  assertEquals(response.headers.get("access-control-allow-origin"), "*");
  assertEquals(response.headers.get("content-type"), "application/json");
  return await response.json();
}

Deno.test("OPTIONS and unsupported methods return before authentication or store construction", async () => {
  const { calls, handler } = createHarness();
  const options = await handler(request({}, { method: "OPTIONS" }));
  const method = await handler(request({}, { method: "GET" }));

  assertEquals(options.status, 200);
  assertEquals(await responseJson(options), { ok: true });
  assertEquals(method.status, 405);
  assertEquals(await responseJson(method), {
    code: "METHOD_NOT_ALLOWED",
    message: "GET is not allowed",
  });
  assertEquals(calls, {
    authenticate: 0,
    stores: 0,
    logs: [],
    copies: [],
  });
});

Deno.test("authentication gates invalid requests before body parsing or store construction", async () => {
  for (
    const authorization of ["", "Bearer ", "Bearer token extra", "Basic x"]
  ) {
    const { calls, handler } = createHarness();
    const response = await handler(
      request(validSubmission(), { authorization }),
    );
    assertEquals(response.status, 401);
    assertEquals(await responseJson(response), {
      code: "UNAUTHORIZED",
      message: "Missing bearer token",
    });
    assertEquals(calls, {
      authenticate: 0,
      stores: 0,
      logs: [],
      copies: [],
    });
  }

  for (
    const authenticate of [
      async () => null,
      async () => {
        throw new Error("transport failed");
      },
    ]
  ) {
    const { calls, handler } = createHarness({ authenticate });
    const response = await handler(request(validSubmission()));
    assertEquals(response.status, 401);
    assertEquals(
      (await responseJson(response) as { code: string }).code,
      "UNAUTHORIZED",
    );
    assertEquals(calls.stores, 0);
  }
});

Deno.test("malformed, oversized, and invalid bodies return before store construction", async () => {
  const malformed = createHarness();
  const malformedResponse = await malformed.handler(
    new Request("https://example.test/submit-content", {
      method: "POST",
      headers: { Authorization: "Bearer valid-token" },
      body: "not-json",
    }),
  );
  assertEquals(malformedResponse.status, 400);
  assertEquals(await responseJson(malformedResponse), {
    code: "VALIDATION_ERROR",
    message: "Request body must be valid JSON",
  });
  assertEquals(malformed.calls.stores, 0);

  const oversized = createHarness();
  const oversizedResponse = await oversized.handler(
    request(validSubmission(), { contentLength: "131073" }),
  );
  assertEquals(oversizedResponse.status, 400);
  assertEquals(
    (await responseJson(oversizedResponse) as { code: string }).code,
    "VALIDATION_ERROR",
  );
  assertEquals(oversized.calls.stores, 0);

  const invalid = createHarness();
  const invalidResponse = await invalid.handler(request({
    ...validSubmission(),
    city: "",
  }));
  assertEquals(invalidResponse.status, 400);
  assertEquals(await responseJson(invalidResponse), {
    code: "VALIDATION_ERROR",
    message: "city is required",
  });
  assertEquals(invalid.calls.stores, 0);
});

Deno.test("boundary validation rejects invalid coordinates and public assets before store construction", async () => {
  const invalidRequests: Array<[Record<string, unknown>, string]> = [
    [
      { ...validSubmission(), latitude: 41.5 },
      "latitude and longitude must be provided together",
    ],
    [
      { ...validSubmission(), latitude: 91, longitude: 0 },
      "latitude is not valid",
    ],
    [{
      ...validSubmission(),
      assets: [{
        url:
          `https://res.cloudinary.com/wrong-cloud/image/upload/v1/content_submissions/${
            "a".repeat(64)
          }.jpg`,
        width: 1,
        height: 1,
        mime_type: null,
        duration_seconds: null,
      }],
    }, "asset url is not valid"],
    [{
      ...validSubmission(),
      assets: Array.from(
        { length: 2 },
        () => ({
          url: canonicalAssetUrl,
          width: 1,
          height: 1,
          mime_type: null,
          duration_seconds: null,
        }),
      ),
    }, "assets must not contain duplicates"],
  ];
  for (const [body, message] of invalidRequests) {
    const harness = createHarness();
    const response = await harness.handler(request(body));
    assertEquals(response.status, 400);
    assertEquals(await responseJson(response), {
      code: "VALIDATION_ERROR",
      message,
    });
    assertEquals(harness.calls.stores, 0);
    assertEquals(harness.store.calls, []);
  }

  const replay = createHarness();
  replay.store.result = { outcome: "replayed", submissionId: 7 };
  const replayResponse = await replay.handler(request({
    ...validSubmission(),
    latitude: 41.5,
  }));
  assertEquals(replayResponse.status, 400);
  assertEquals(await responseJson(replayResponse), {
    code: "VALIDATION_ERROR",
    message: "latitude and longitude must be provided together",
  });
  assertEquals(replay.calls.stores, 0);
  assertEquals(replay.store.calls, []);
});

Deno.test("created and replayed acknowledgements make exactly one store call", async () => {
  for (
    const [result, status, body] of [
      [
        { outcome: "created", submissionId: 7 },
        201,
        { submission_id: 7, replayed: false },
      ],
      [
        { outcome: "replayed", submissionId: 7 },
        200,
        { submission_id: 7, replayed: true },
      ],
    ] as const
  ) {
    const harness = createHarness();
    harness.store.result = result;
    const response = await harness.handler(request({
      ...validSubmission(),
      category: null,
      assets: [],
    }));

    assertEquals(response.status, status);
    assertEquals(await responseJson(response), body);
    assertEquals(harness.calls.stores, 1);
    assertEquals(harness.store.calls, [{
      userId,
      submission: {
        ...validSubmission(),
        description: null,
        description_delta: null,
        latitude: null,
        longitude: null,
        address: null,
        all_day: false,
        start_date: null,
        end_date: null,
        category: null,
        assets: [],
      },
    }]);
  }
});

Deno.test("installed-client contacts are ignored for created and replayed submissions", async () => {
  const contactVariants: Array<Record<string, unknown>> = [
    {},
    { user_email: "author@example.test", user_name: "Author" },
    { user_email: "not-an-email", user_name: "" },
    { user_email: 42, user_name: null },
  ];
  for (const outcome of ["created", "replayed"] as const) {
    const responses: Array<[number, unknown]> = [];
    for (const contacts of contactVariants) {
      const harness = createHarness();
      harness.store.result = { outcome, submissionId: 7 };
      const response = await harness.handler(
        request({ ...validSubmission(), ...contacts }),
      );
      responses.push([response.status, await responseJson(response)]);
      assertEquals(harness.store.calls.length, 1);
      const stored = JSON.stringify(harness.store.calls[0].submission);
      assertEquals(stored.includes("user_email"), false);
      assertEquals(stored.includes("user_name"), false);
      assertEquals(stored.includes("author@example.test"), false);
      assertEquals(harness.calls.logs, []);
    }
    for (const response of responses) assertEquals(response, responses[0]);
  }
});

Deno.test("rate limit retains the public quota response", async () => {
  const harness = createHarness();
  harness.store.result = { outcome: "rate_limited" };
  const response = await harness.handler(request(validSubmission()));

  assertEquals(response.status, 429);
  assertEquals(await responseJson(response), {
    code: "RATE_LIMIT_EXCEEDED",
    message: "Maximum 5 submissions per 24 hours exceeded",
  });
  assertEquals(harness.store.calls.length, 1);
});

Deno.test("store failures and malformed outcomes are stable, safe server errors", async () => {
  const failure = createHarness();
  failure.store.error = new Error("database details");
  const failureResponse = await failure.handler(request(validSubmission()));
  assertEquals(failureResponse.status, 500);
  assertEquals(await responseJson(failureResponse), {
    code: "INTERNAL_ERROR",
    message: "Unable to save submission",
  });
  assertEquals(failure.calls.logs, ["submit_content:persistence_failed"]);

  const malformed = createHarness();
  malformed.store.result = {
    outcome: "unexpected",
  } as unknown as SubmissionStoreResult;
  const malformedResponse = await malformed.handler(request(validSubmission()));
  assertEquals(malformedResponse.status, 500);
  assertEquals(await responseJson(malformedResponse), {
    code: "INTERNAL_ERROR",
    message: "Unable to save submission",
  });
  assertEquals(malformed.calls.logs, ["submit_content:invalid_outcome"]);
});

Deno.test("temporal validation rejects malformed first attempts and replays before any store call", async () => {
  for (const replayed of [false, true]) {
    for (
      const fields of [
        { all_day: null },
        { all_day: true },
        { all_day: true, start_calendar_date: "2026-02-30" },
        {
          all_day: true,
          start_calendar_date: "2026-01-01",
          start_date: "2026-01-01",
        },
        { all_day: false, start_calendar_date: "2026-01-01" },
      ]
    ) {
      const harness = createHarness();
      if (replayed) {
        harness.store.result = { outcome: "replayed", submissionId: 7 };
      }
      const response = await harness.handler(
        request({ ...validSubmission(), ...fields }),
      );
      assertEquals(response.status, 400);
      assertEquals(harness.calls.stores, 0);
      assertEquals(harness.store.calls, []);
    }
  }
});

Deno.test("all-day first attempts and replay requests reach the store only as normalized persistence values", async () => {
  for (const outcome of ["created", "replayed"] as const) {
    const harness = createHarness();
    harness.store.result = { outcome, submissionId: 7 };
    const response = await harness.handler(
      request({
        ...validSubmission(),
        all_day: true,
        start_calendar_date: "2026-10-25",
        end_calendar_date: "2026-10-25",
      }),
    );
    assertEquals(response.status, outcome === "created" ? 201 : 200);
    assertEquals(harness.store.calls.length, 1);
    const submission = harness.store.calls[0].submission;
    assertEquals(submission.all_day, true);
    assertEquals(submission.start_date, "2026-10-24T22:00:00.000Z");
    assertEquals(submission.end_date, "2026-10-25T22:59:59.999999Z");
    assertEquals(Object.hasOwn(submission, "start_calendar_date"), false);
    assertEquals(Object.hasOwn(submission, "end_calendar_date"), false);
  }
});

Deno.test("a new submission stores server copies in order after one replay lookup", async () => {
  const harness = createHarness();
  const response = await harness.handler(
    request(submissionWithImages("a", "b", "c")),
  );

  assertEquals(response.status, 201);
  assertEquals(harness.store.lookups, [{
    userId,
    clientSubmissionId: validSubmission().client_submission_id,
  }]);
  assertEquals(harness.calls.stores, 1);
  assertEquals(
    harness.store.calls[0].submission.assets,
    ["a", "b", "c"].map((digit) => copyOf(uploadUrl(digit))),
  );
});

Deno.test("a known replay or exhausted quota answers without copying or writing", async () => {
  for (
    const [known, status, body] of [
      [
        { outcome: "replayed", submissionId: 7 },
        200,
        { submission_id: 7, replayed: true },
      ],
      [{ outcome: "rate_limited" }, 429, {
        code: "RATE_LIMIT_EXCEEDED",
        message: "Maximum 5 submissions per 24 hours exceeded",
      }],
    ] as const
  ) {
    // A copy would fail: the upload is gone.
    const harness = createHarness({
      copyAsset: () => Promise.reject(new CloudinaryAssetUnavailableError()),
    });
    harness.store.known = known;
    const response = await harness.handler(request(submissionWithImages("a")));
    assertEquals(response.status, status);
    assertEquals(await responseJson(response), body);
    assertEquals(harness.store.calls, []);
    assertEquals(harness.store.reservations, 0);
    assertEquals(harness.calls.logs, []);
  }
});

Deno.test("a failed replay lookup copies nothing and keeps the retryable error", async () => {
  const harness = createHarness();
  harness.store.lookupError = new Error("database details");
  const response = await harness.handler(request(submissionWithImages("a")));
  assertEquals(response.status, 500);
  assertEquals(
    (await responseJson(response) as { code: string }).code,
    "INTERNAL_ERROR",
  );
  assertEquals(harness.calls.copies, []);
  assertEquals(harness.store.calls, []);
});

Deno.test("one failed copy refuses the whole submission without calling the RPC", async () => {
  const gone = () =>
    new CloudinaryAssetUnavailableError(
      new CloudinaryUploadError("http_400", "private details"),
    );
  const uncertain = () =>
    new CloudinaryCopyUnavailableError(
      new CloudinaryUploadError("http_500", "private details"),
    );
  for (
    const [failures, status, code, reasons] of [
      [{ b: gone }, 409, "ASSET_UNAVAILABLE", "http_400+source_missing"],
      [{ b: uncertain }, 503, "ASSET_COPY_UNAVAILABLE", "http_500"],
      [
        { a: uncertain, b: gone },
        409,
        "ASSET_UNAVAILABLE",
        "http_500,http_400+source_missing",
      ],
      [
        { a: () => new Error("bug") },
        503,
        "ASSET_COPY_UNAVAILABLE",
        "unexpected",
      ],
    ] as Array<[Record<string, () => Error>, number, string, string]>
  ) {
    const harness = createHarness({
      copyAsset: async (url) => {
        const failure = failures[url.at(-5)!];
        if (failure) throw failure();
        return copyOf(url);
      },
    });
    const response = await harness.handler(
      request(submissionWithImages("a", "b", "c")),
    );
    assertEquals(response.status, status);
    assertEquals(
      (await responseJson(response) as { code: string }).code,
      code,
    );
    assertEquals(harness.store.calls, []);
    assertEquals(harness.calls.logs, [
      `submit_content:asset_copy_failed:${reasons}`,
    ]);
  }
});

Deno.test("a concurrent duplicate that copied its images receives the replay", async () => {
  const harness = createHarness();
  harness.store.result = { outcome: "replayed", submissionId: 7 };
  const response = await harness.handler(request(submissionWithImages("a")));
  assertEquals(response.status, 200);
  assertEquals(await responseJson(response), {
    submission_id: 7,
    replayed: true,
  });
  assertEquals(harness.calls.copies, [uploadUrl("a")]);
});

Deno.test("failed copies count against the hourly limits, created submissions do not", async () => {
  // One valid photo and one that is gone: a new copy for each attempt.
  let gone = true;
  let activeUser = userId;
  const harness = createHarness({
    authenticate: () => Promise.resolve({ ...user(), id: activeUser }),
    copyAsset: async (url) => {
      harness.calls.copies.push(url);
      if (gone && url === uploadUrl("b")) {
        throw new CloudinaryAssetUnavailableError();
      }
      return copyOf(url);
    },
  });
  const submit = async () => {
    const response = await harness.handler(
      request(submissionWithImages("a", "b")),
    );
    const { code } = await response.json();
    return [response.status, code];
  };

  // Concurrent attempts share the limit of 25 images.
  const attempts = await Promise.all(Array.from({ length: 20 }, submit));
  assertEquals(attempts.filter(([status]) => status === 409).length, 12);
  assertEquals(
    attempts.filter(([status, code]) =>
      status === 429 && code === "RATE_LIMIT_EXCEEDED"
    ).length,
    8,
  );
  assertEquals(harness.calls.copies.length, 24);
  assertEquals(harness.store.calls, []);

  // Other users are bounded together, with an answer that they can retry.
  for (let index = 0; index < 6; index++) {
    activeUser = `user-${index}`;
    await Promise.all(Array.from({ length: 12 }, submit));
  }
  assertEquals(harness.calls.copies.length, 150);
  assertEquals(await submit(), [503, "ASSET_COPY_UNAVAILABLE"]);
  assertEquals(harness.calls.copies.length, 150);

  // A committed submission still answers, and copies nothing.
  harness.store.known = { outcome: "replayed", submissionId: 7 };
  assertEquals((await submit())[0], 200);
  harness.store.known = null;

  // One hour later the same request works, and leaves no reservation.
  harness.store.reserved.clear();
  gone = false;
  for (let index = 0; index < 30; index++) {
    assertEquals((await submit())[0], 201);
  }
  assertEquals(harness.store.reserved.size, 0);
});

Deno.test("copies that no created submission uses stay reserved", async () => {
  for (
    const result of [
      { outcome: "replayed", submissionId: 7 },
      { outcome: "rate_limited" },
    ] as const
  ) {
    const harness = createHarness();
    harness.store.result = result;
    await (await harness.handler(request(submissionWithImages("a")))).text();
    assertEquals(harness.store.reserved.size, 1);
  }
});

Deno.test("a reservation that cannot be released does not change the created answer", async () => {
  const harness = createHarness();
  harness.store.releaseError = new Error("database details");
  const response = await harness.handler(request(submissionWithImages("a")));
  assertEquals(response.status, 201);
  assertEquals(harness.calls.logs, ["submit_content:copy_release_failed"]);
});
