import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";
import type { User } from "npm:@supabase/supabase-js@2.112.3";

import {
  CloudinaryAssetUnavailableError,
  CloudinaryCopyUnavailableError,
  CloudinaryUploadError,
} from "../_shared/cloudinary.ts";
import type { CopiedSubmissionAsset } from "../_shared/submission_asset_copy.ts";
import {
  type AddAssetStoreResult,
  type AdminSubmissionStore,
  AdminSubmissionStoreError,
  type AssociateStagedAssetStoreResult,
  type ChangeStatusStoreResult,
  type CreateStoreResult,
  type DeleteAssetStoreResult,
  type FindStagedAssociationStoreResult,
  type PromoteStoreResult,
  type SubmissionAssetRecord,
  type SubmissionRecord,
  type UpdateStoreResult,
} from "./admin_submission_store.ts";
import {
  createHandler,
  type HandlerDependencies,
  resolveNamedOrLegacyKey,
} from "./index.ts";

const uploadReceipt = (version = 1) => ({
  url:
    `https://res.cloudinary.com/demo/image/upload/v${version}/content_submissions/${
      "a".repeat(64)
    }.jpg`,
  width: 1600,
  height: 1200,
  mime_type: "image/jpeg",
  duration_seconds: null,
});

const copy: CopiedSubmissionAsset = {
  url:
    "https://res.cloudinary.com/demo/image/upload/v2/submissions/11111111-1111-4111-8111-111111111111.webp",
  width: 640,
  height: 480,
  mime_type: "image/webp",
  duration_seconds: null,
  copy_created_at: "2026-12-27T10:00:00Z",
};

const record: SubmissionRecord = {
  id: 7,
  city: "Campobasso",
  name: "Teatro",
  description: "Description",
  description_delta: [{ insert: "Description\n" }],
  start_date: null,
  end_date: null,
  all_day: false,
  category: "history",
  status: "pending",
  created_at: "2026-08-21T10:00:00.000Z",
  modified_at: "2026-08-21T10:00:00.000Z",
  latitude: null,
  longitude: null,
  promoted_place_id: null,
  promoted_event_id: null,
  external_event_record_id: null,
};

const adminUser = (overrides: Partial<User> = {}): User => ({
  id: "00000000-0000-4000-8000-000000000001",
  app_metadata: { admin: true },
  user_metadata: { name: " Plan Admin " },
  aud: "authenticated",
  created_at: "2026-08-21T10:00:00.000Z",
  email: " admin@example.test ",
  ...overrides,
});

const input = () => ({
  category: "unknown",
  city: "Campobasso",
  name: "Plan A",
  description: null,
  description_delta: null,
  all_day: false,
  start_calendar_date: null,
  end_calendar_date: null,
  start_date: null,
  end_date: null,
  latitude: null,
  longitude: null,
});

function persistedInput<
  T extends { start_calendar_date: unknown; end_calendar_date: unknown },
>(value: T) {
  const { start_calendar_date: _start, end_calendar_date: _end, ...values } =
    value;
  return values;
}

class FakeStore implements AdminSubmissionStore {
  calls: string[] = [];
  createValues: unknown;
  updateValues: unknown;
  statusValues: unknown;
  promoteValues: unknown;
  addAssetValues: unknown;
  deleteAssetValues: unknown;
  listResult = [record];
  getResult: Awaited<ReturnType<AdminSubmissionStore["getById"]>> = {
    submission: record,
    assets: [{
      id: 2,
      url: "https://example.test/a.jpg",
      width: 100,
      height: 80,
    }],
  };
  createOutcome: "created" | "replayed" = "created";
  createResult: SubmissionRecord = { ...record, status: "pending" };
  updateResults: UpdateStoreResult[] = [
    { outcome: "updated", submission: { ...record, status: "pending" } },
  ];
  statusResults: ChangeStatusStoreResult[] = ["updated"];
  promoteResults: PromoteStoreResult[] = [];
  promoteCalls: Array<Parameters<AdminSubmissionStore["promote"]>[0]> = [];
  addAssetResults: AddAssetStoreResult[] = [{
    outcome: "created",
    asset: { id: 3, url: copy.url, width: 640, height: 480 },
  }];
  deleteAssetResults: DeleteAssetStoreResult[] = ["deleted"];
  error: Error | null = null;

  async list(): Promise<SubmissionRecord[]> {
    this.calls.push("list");
    if (this.error) throw this.error;
    return this.listResult;
  }

  async getById(): ReturnType<AdminSubmissionStore["getById"]> {
    this.calls.push("getById");
    if (this.error) throw this.error;
    return this.getResult;
  }

  async create(
    values: Parameters<AdminSubmissionStore["create"]>[0],
  ): Promise<CreateStoreResult> {
    this.calls.push("create");
    this.createValues = values;
    if (this.error) throw this.error;
    return {
      outcome: this.createOutcome,
      detail: { submission: this.createResult, assets: [] },
    };
  }

  async update(
    ...args: Parameters<AdminSubmissionStore["update"]>
  ): Promise<UpdateStoreResult> {
    this.calls.push("update");
    this.updateValues = args;
    if (this.error) throw this.error;
    return this.updateResults.shift() ??
      { outcome: "not_found" };
  }

  async changeStatus(
    params: Parameters<AdminSubmissionStore["changeStatus"]>[0],
  ): Promise<ChangeStatusStoreResult> {
    this.calls.push("changeStatus");
    this.statusValues = params;
    if (this.error) throw this.error;
    return this.statusResults.shift() ?? "not_pending";
  }

  async promote(
    params: Parameters<AdminSubmissionStore["promote"]>[0],
  ): Promise<PromoteStoreResult> {
    this.calls.push("promote");
    this.promoteCalls.push(params);
    this.promoteValues = params;
    if (this.error) throw this.error;
    return this.promoteResults.shift() ?? { outcome: "not_pending" };
  }

  async addAsset(
    ...args: Parameters<AdminSubmissionStore["addAsset"]>
  ): Promise<AddAssetStoreResult> {
    this.calls.push("addAsset");
    this.addAssetValues = args;
    if (this.error) throw this.error;
    return this.addAssetResults.shift() ?? { outcome: "not_pending" };
  }

  knownAssociation: FindStagedAssociationStoreResult | null = null;
  async findStagedAssociation(
    ..._args: Parameters<AdminSubmissionStore["findStagedAssociation"]>
  ): Promise<FindStagedAssociationStoreResult | null> {
    this.calls.push("findStagedAssociation");
    if (this.error) throw this.error;
    return this.knownAssociation;
  }

  async associateStagedAsset(
    ...args: Parameters<AdminSubmissionStore["associateStagedAsset"]>
  ): Promise<AssociateStagedAssetStoreResult> {
    this.calls.push("associateStagedAsset");
    this.addAssetValues = args;
    if (this.error) throw this.error;
    return this.stagedAssetResult;
  }
  stagedAssetResult: AssociateStagedAssetStoreResult = {
    outcome: "created",
    asset: { id: 3, url: copy.url, width: 640, height: 480 },
  };

  async deleteAsset(
    ...args: Parameters<AdminSubmissionStore["deleteAsset"]>
  ): Promise<DeleteAssetStoreResult> {
    this.calls.push("deleteAsset");
    this.deleteAssetValues = args;
    if (this.error) throw this.error;
    return this.deleteAssetResults.shift() ?? "not_pending";
  }
}

const assetCopying = { cloudName: "demo", copyAsset: async () => copy };

function testHandler(
  user: User | null = adminUser(),
  store = new FakeStore(),
  copyAsset: HandlerDependencies["copyAsset"] = async () => copy,
): {
  handler: (request: Request) => Promise<Response>;
  store: FakeStore;
  created: () => number;
  copies: string[];
} {
  let storeCreations = 0;
  const copies: string[] = [];
  const dependencies: HandlerDependencies = {
    authenticate: async () => user,
    cloudName: "demo",
    copyAsset: (uploadUrl) => {
      copies.push(uploadUrl);
      return copyAsset(uploadUrl);
    },
    createStore: () => {
      storeCreations += 1;
      return store;
    },
    nowIso: () => "2026-08-21T11:00:00.000Z",
  };
  return {
    handler: createHandler(dependencies),
    store,
    created: () => storeCreations,
    copies,
  };
}

function request(body: unknown, authorization = "Bearer valid-token"): Request {
  return new Request("https://example.test/admin-content-submissions", {
    method: "POST",
    headers: {
      Authorization: authorization,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

async function responseJson(
  response: Response,
): Promise<Record<string, unknown>> {
  assertEquals(response.headers.get("cache-control"), "no-store");
  assert(response.headers.get("access-control-allow-origin") !== null);
  return await response.json();
}

Deno.test("handles OPTIONS and non-POST requests before auth or store construction", async () => {
  const { handler, created, store } = testHandler(null);
  const options = await handler(
    new Request("https://example.test", { method: "OPTIONS" }),
  );
  assertEquals(options.status, 200);
  assertEquals(await responseJson(options), { ok: true });

  const method = await handler(
    new Request("https://example.test", { method: "GET" }),
  );
  assertEquals(method.status, 405);
  assertEquals(method.headers.get("allow"), "POST, OPTIONS");
  assertEquals((await responseJson(method)).code, "METHOD_NOT_ALLOWED");
  assertEquals(created(), 0);
  assertEquals(store.calls, []);
});

Deno.test("rejects invalid, anonymous, and non-admin authorization before store construction", async () => {
  for (
    const authorization of [
      "",
      "Bearer ",
      "Bearer token extra",
      "Bearer token,other",
    ]
  ) {
    const { handler, created, store } = testHandler();
    const response = await handler(
      request({ operation: "list" }, authorization),
    );
    assertEquals(response.status, 401);
    assertEquals((await responseJson(response)).code, "UNAUTHORIZED");
    assertEquals(created(), 0);
    assertEquals(store.calls, []);
  }
  for (
    const user of [
      null,
      adminUser({ is_anonymous: true }),
      adminUser({ app_metadata: { admin: false } }),
      adminUser({ app_metadata: { admin: "true" } }),
    ]
  ) {
    const { handler, created, store } = testHandler(user);
    const response = await handler(request({ operation: "list" }));
    assertEquals(response.status, user === null ? 401 : 403);
    assertEquals(created(), 0);
    assertEquals(store.calls, []);
  }
});

Deno.test("rejects malformed and oversized requests before store construction", async () => {
  const malformed = testHandler();
  const malformedResponse = await malformed.handler(
    new Request("https://example.test", {
      method: "POST",
      headers: { Authorization: "Bearer valid-token" },
      body: "not-json",
    }),
  );
  assertEquals(malformedResponse.status, 400);
  assertEquals((await responseJson(malformedResponse)).code, "INVALID_JSON");
  assertEquals(malformed.created(), 0);

  const oversized = testHandler();
  const oversizedResponse = await oversized.handler(
    new Request("https://example.test", {
      method: "POST",
      headers: { Authorization: "Bearer valid-token" },
      body: "x".repeat(131073),
    }),
  );
  assertEquals(oversizedResponse.status, 413);
  assertEquals(
    (await responseJson(oversizedResponse)).code,
    "REQUEST_TOO_LARGE",
  );
  assertEquals(oversized.created(), 0);
});

Deno.test("maps list and detail DTOs without exposing internal fields", async () => {
  const list = testHandler();
  const listResponse = await list.handler(request({ operation: "list" }));
  assertEquals(listResponse.status, 200);
  const listBody = await responseJson(listResponse);
  assertEquals(list.created(), 1);
  assertEquals(
    (listBody.submissions as Array<Record<string, unknown>>)[0].assets,
    [],
  );
  assertEquals(
    Object.keys((listBody.submissions as Array<Record<string, unknown>>)[0])
      .sort(),
    [
      "all_day",
      "assets",
      "category",
      "city",
      "created_at",
      "description",
      "description_delta",
      "end_date",
      "external_event_record_id",
      "id",
      "latitude",
      "longitude",
      "modified_at",
      "name",
      "promoted_event_id",
      "promoted_place_id",
      "start_date",
      "status",
    ],
  );

  const detail = testHandler();
  const detailResponse = await detail.handler(
    request({ operation: "getById", submission_id: 7 }),
  );
  const detailBody = await responseJson(detailResponse);
  assertEquals(detail.created(), 1);
  assertEquals((detailBody.submission as Record<string, unknown>).assets, [{
    id: 2,
    url: "https://example.test/a.jpg",
    width: 100,
    height: 80,
  }]);
  detail.store.getResult = null;
  const missing = await detail.handler(
    request({ operation: "getById", submission_id: 8 }),
  );
  assertEquals(missing.status, 404);
});

Deno.test("passes validated coordinates to the store and round-trips them", async () => {
  const locatedRecord = {
    ...record,
    latitude: 41.5575078,
    longitude: 14.6485406,
  };

  const listedStore = new FakeStore();
  listedStore.listResult = [locatedRecord];
  const listed = testHandler(adminUser(), listedStore);
  const listResponse = await listed.handler(request({ operation: "list" }));
  assertEquals(listResponse.status, 200);
  assertEquals(
    (await responseJson(listResponse)).submissions,
    [{
      ...locatedRecord,
      assets: [],
    }],
  );

  const detailedStore = new FakeStore();
  detailedStore.getResult = { submission: locatedRecord, assets: [] };
  const detailed = testHandler(adminUser(), detailedStore);
  const detailResponse = await detailed.handler(
    request({ operation: "getById", submission_id: 7 }),
  );
  assertEquals(detailResponse.status, 200);
  assertEquals(
    await responseJson(detailResponse),
    {
      submission: {
        ...locatedRecord,
        assets: [],
      },
    },
  );

  const createdInput = {
    category: "unknown",
    city: "Campobasso",
    name: "Plan A",
    description: null,
    description_delta: null,
    all_day: false,
    start_calendar_date: null,
    end_calendar_date: null,
    start_date: null,
    end_date: null,
    latitude: 41.5575078,
    longitude: 14.6485406,
  };
  const createdStore = new FakeStore();
  createdStore.createResult = { ...locatedRecord, status: "pending" as const };
  const created = testHandler(adminUser(), createdStore);
  const createResponse = await created.handler(
    request({
      operation: "create",
      client_submission_id: "11111111-1111-4111-8111-111111111111",
      input: createdInput,
    }),
  );
  assertEquals(createResponse.status, 200);
  assertEquals(created.store.createValues, {
    ...persistedInput(createdInput),
    client_submission_id: "11111111-1111-4111-8111-111111111111",
    user_id: "00000000-0000-4000-8000-000000000001",
  });
  assertEquals(
    await responseJson(createResponse),
    {
      outcome: "created",
      submission: {
        ...locatedRecord,
        assets: [],
      },
    },
  );

  const updatedInput = {
    ...createdInput,
    latitude: null,
    longitude: null,
  };
  const clearedRecord = { ...record, status: "pending" as const };
  const updatedStore = new FakeStore();
  updatedStore.updateResults = [
    { outcome: "updated", submission: clearedRecord },
  ];
  const updated = testHandler(adminUser(), updatedStore);
  const updateResponse = await updated.handler(
    request({
      operation: "update",
      expected_modified_at: "2026-08-21T11:00:00.000Z",
      submission_id: 7,
      input: updatedInput,
    }),
  );
  assertEquals(updateResponse.status, 200);
  assertEquals(updated.store.updateValues, [
    7,
    persistedInput(updatedInput),
    "2026-08-21T11:00:00.000Z",
  ]);
  assertEquals(
    await responseJson(updateResponse),
    {
      submission: {
        ...clearedRecord,
        assets: [],
      },
    },
  );
});

Deno.test("creates with server-authoritative identity and no admin contacts", async () => {
  const success = testHandler();
  const response = await success.handler(
    request({
      operation: "create",
      client_submission_id: "11111111-1111-4111-8111-111111111111",
      input: input(),
    }),
  );
  assertEquals(response.status, 200);
  assertEquals(success.created(), 1);
  assertEquals(success.store.createValues, {
    ...persistedInput(input()),
    client_submission_id: "11111111-1111-4111-8111-111111111111",
    user_id: "00000000-0000-4000-8000-000000000001",
  });
  assertEquals(
    ((await responseJson(response)).submission as Record<string, unknown>)
      .assets,
    [],
  );

  for (
    const user of [
      adminUser({ email: undefined }),
      adminUser({ user_metadata: {} }),
    ]
  ) {
    const withoutProfile = testHandler(user);
    const profileResponse = await withoutProfile.handler(
      request({
        operation: "create",
        client_submission_id: "11111111-1111-4111-8111-111111111111",
        input: input(),
      }),
    );
    assertEquals(profileResponse.status, 200);
    assertEquals(withoutProfile.created(), 1);
  }
});

Deno.test("maps pending-guarded update outcomes without collapsing 409", async () => {
  const updated = testHandler();
  const updatedResponse = await updated.handler(
    request({
      operation: "update",
      expected_modified_at: "2026-08-21T11:00:00.000Z",
      submission_id: 7,
      input: input(),
    }),
  );
  assertEquals(updatedResponse.status, 200);
  assertEquals(updated.created(), 1);
  assertEquals(updated.store.updateValues, [
    7,
    persistedInput(input()),
    "2026-08-21T11:00:00.000Z",
  ]);
  assertEquals(await responseJson(updatedResponse), {
    submission: {
      ...record,
      status: "pending",
      assets: [],
    },
  });

  const missing = testHandler();
  missing.store.updateResults = [{ outcome: "not_found" }];
  const missingResponse = await missing.handler(
    request({
      operation: "update",
      expected_modified_at: "2026-08-21T11:00:00.000Z",
      submission_id: 8,
      input: input(),
    }),
  );
  assertEquals(missingResponse.status, 404);
  assertEquals((await responseJson(missingResponse)).code, "NOT_FOUND");

  const moderated = testHandler();
  moderated.store.updateResults = [{ outcome: "not_pending" }];
  const moderatedResponse = await moderated.handler(
    request({
      operation: "update",
      expected_modified_at: "2026-08-21T11:00:00.000Z",
      submission_id: 7,
      input: input(),
    }),
  );
  assertEquals(moderatedResponse.status, 409);
  assertEquals(
    (await responseJson(moderatedResponse)).code,
    "INVALID_STATUS_TRANSITION",
  );
});

Deno.test("rejects clean pending submissions and maps failure outcomes", async () => {
  const rejected = testHandler();
  rejected.store.statusResults = ["updated"];
  const rejectedResponse = await rejected.handler(
    request({
      operation: "changeStatus",
      submission_id: 7,
      status: "rejected",
    }),
  );
  assertEquals(rejectedResponse.status, 200);
  assertEquals(await responseJson(rejectedResponse), {
    ok: true,
    status: "rejected",
  });
  assertEquals(rejected.store.statusValues, {
    id: 7,
    status: "rejected",
    handledBy: "00000000-0000-4000-8000-000000000001",
    modifiedAt: "2026-08-21T11:00:00.000Z",
  });

  for (
    const [result, status, code] of [
      ["not_found", 404, "NOT_FOUND"],
      ["not_pending", 409, "INVALID_STATUS_TRANSITION"],
    ] as const
  ) {
    const failed = testHandler();
    failed.store.statusResults = [result];
    const failedResponse = await failed.handler(
      request({
        operation: "changeStatus",
        submission_id: 7,
        status: "rejected",
      }),
    );
    assertEquals(failedResponse.status, status);
    assertEquals((await responseJson(failedResponse)).code, code);
  }
});

Deno.test("rejects accepted-status requests before store construction", async () => {
  const { handler, created, store } = testHandler();
  const response = await handler(
    request({
      operation: "changeStatus",
      submission_id: 7,
      status: "accepted",
    }),
  );
  assertEquals(response.status, 400);
  assertEquals((await responseJson(response)).code, "VALIDATION_ERROR");
  assertEquals(created(), 0);
  assertEquals(store.calls, []);
});

Deno.test("promotes with the authenticated handler and returns the envelope", async () => {
  const created = testHandler();
  created.store.promoteResults = [{
    outcome: "created",
    target: "place",
    entityId: 42,
  }];
  const createdResponse = await created.handler(
    request({
      operation: "promote",
      submission_id: 7,
      target: "place",
      asset_ids: [3],
    }),
  );
  assertEquals(createdResponse.status, 200);
  assertEquals(await responseJson(createdResponse), {
    promotion: { target_type: "place", entity_id: 42 },
  });
  assertEquals(created.store.promoteValues, {
    id: 7,
    target: "place",
    handledBy: "00000000-0000-4000-8000-000000000001",
    assetIds: [3],
  });

  // Same-target already_promoted retry is idempotent success with the same
  // response envelope.
  const retried = testHandler();
  retried.store.promoteResults = [{
    outcome: "already_promoted",
    target: "event",
    entityId: 43,
  }];
  const retriedResponse = await retried.handler(
    request({ operation: "promote", submission_id: 7, target: "event" }),
  );
  assertEquals(retriedResponse.status, 200);
  assertEquals(await responseJson(retriedResponse), {
    promotion: { target_type: "event", entity_id: 43 },
  });
});

Deno.test("conflicts when a promoted submission is retried with another target", async () => {
  const conflict = testHandler();
  conflict.store.promoteResults = [{
    outcome: "already_promoted",
    target: "event",
    entityId: 43,
  }];
  const conflictResponse = await conflict.handler(
    request({ operation: "promote", submission_id: 7, target: "place" }),
  );
  assertEquals(conflictResponse.status, 409);
  assertEquals(
    (await responseJson(conflictResponse)).code,
    "PROMOTION_TARGET_CONFLICT",
  );
});

Deno.test("maps every promotion readiness outcome to a stable error", async () => {
  const outcomes: Array<[PromoteStoreResult, number, string]> = [
    [{ outcome: "not_found" }, 404, "NOT_FOUND"],
    [{ outcome: "not_pending" }, 409, "INVALID_STATUS_TRANSITION"],
    [{ outcome: "invalid_name" }, 422, "PROMOTION_INVALID_NAME"],
    [
      { outcome: "coordinates_required" },
      422,
      "PROMOTION_COORDINATES_REQUIRED",
    ],
    [
      { outcome: "invalid_coordinates" },
      422,
      "PROMOTION_INVALID_COORDINATES",
    ],
    [{ outcome: "city_not_found" }, 422, "PROMOTION_CITY_NOT_FOUND"],
    [
      { outcome: "place_has_event_dates" },
      422,
      "PROMOTION_PLACE_HAS_EVENT_DATES",
    ],
    [
      { outcome: "start_date_required" },
      422,
      "PROMOTION_START_DATE_REQUIRED",
    ],
    [{ outcome: "invalid_date_range" }, 422, "PROMOTION_INVALID_DATE_RANGE"],
    [{ outcome: "invalid_asset" }, 422, "PROMOTION_INVALID_ASSET"],
    [
      { outcome: "asset_not_sanitized" },
      422,
      "PROMOTION_ASSET_NOT_SANITIZED",
    ],
    [
      { outcome: "category_required" },
      422,
      "PROMOTION_CATEGORY_REQUIRED",
    ],
    [{ outcome: "assets_changed" }, 409, "PROMOTION_ASSETS_CHANGED"],
  ];
  for (const [result, status, code] of outcomes) {
    const test = testHandler();
    test.store.promoteResults = [result];
    const response = await test.handler(
      request({ operation: "promote", submission_id: 7, target: "place" }),
    );
    assertEquals(response.status, status);
    const responseBody = await responseJson(response);
    assertEquals(responseBody.code, code);
    if (result.outcome === "category_required") {
      assertEquals(
        responseBody.message,
        "The submission requires a category before publication.",
      );
    }
  }
});

Deno.test("adds assets and maps expected asset-add outcomes", async () => {
  const success = testHandler();
  const asset = uploadReceipt();
  const response = await success.handler(
    request({ operation: "addAsset", submission_id: 7, asset }),
  );
  assertEquals(response.status, 200);
  assertEquals(await responseJson(response), {
    asset: { id: 3, url: copy.url, width: 640, height: 480 },
  });
  assertEquals(success.copies, [asset.url]);
  assertEquals(success.store.addAssetValues, [7, copy]);

  for (
    const [result, status, code] of [
      [{ outcome: "not_found" }, 404, "NOT_FOUND"],
      [{ outcome: "not_pending" }, 409, "INVALID_STATUS_TRANSITION"],
      [{ outcome: "limit_reached" }, 409, "ASSET_LIMIT_REACHED"],
    ] as const
  ) {
    const test = testHandler();
    test.store.addAssetResults = [result];
    const failedResponse = await test.handler(
      request({ operation: "addAsset", submission_id: 7, asset }),
    );
    assertEquals(failedResponse.status, status);
    assertEquals((await responseJson(failedResponse)).code, code);
  }
});

Deno.test("deletes assets and maps expected asset-delete outcomes", async () => {
  const success = testHandler();
  const response = await success.handler(
    request({ operation: "deleteAsset", submission_id: 7, asset_id: 3 }),
  );
  assertEquals(response.status, 200);
  assertEquals(await responseJson(response), { ok: true });
  assertEquals(success.store.deleteAssetValues, [7, 3]);

  for (
    const [result, status, code] of [
      ["not_found", 404, "NOT_FOUND"],
      ["asset_not_found", 404, "ASSET_NOT_FOUND"],
      ["not_pending", 409, "INVALID_STATUS_TRANSITION"],
    ] as const
  ) {
    const test = testHandler();
    test.store.deleteAssetResults = [result];
    const failedResponse = await test.handler(
      request({ operation: "deleteAsset", submission_id: 7, asset_id: 3 }),
    );
    assertEquals(failedResponse.status, status);
    assertEquals((await responseJson(failedResponse)).code, code);
  }
});

Deno.test("rejects non-admin asset mutations before store construction", async () => {
  const { handler, created, store } = testHandler(
    adminUser({ app_metadata: { admin: false } }),
  );

  const response = await handler(
    request({
      operation: "addAsset",
      submission_id: 7,
      asset: {
        url: "https://res.cloudinary.com/demo/image/upload/v1/new.jpg",
        width: 1600,
        height: 1200,
        mime_type: null,
        duration_seconds: null,
      },
    }),
  );

  assertEquals(response.status, 403);
  assertEquals(created(), 0);
  assertEquals(store.calls, []);
});

Deno.test("sanitizes database and unexpected errors", async () => {
  const database = testHandler();
  database.store.error = new AdminSubmissionStoreError({
    message: "database details",
  });
  const databaseResponse = await database.handler(
    request({ operation: "list" }),
  );
  assertEquals(databaseResponse.status, 500);
  assertEquals(await responseJson(databaseResponse), {
    code: "DATABASE_ERROR",
    message: "The submission database operation failed.",
  });

  const dependencies: HandlerDependencies = {
    authenticate: async () => {
      throw new Error("unexpected");
    },
    createStore: () => new FakeStore(),
    ...assetCopying,
    nowIso: () => "2026-08-21T11:00:00.000Z",
  };
  const internalResponse = await createHandler(dependencies)(
    request({ operation: "list" }),
  );
  assertEquals(internalResponse.status, 500);
  assertEquals((await responseJson(internalResponse)).code, "INTERNAL_ERROR");
});

Deno.test("resolves named and legacy keys without environment access", () => {
  assertEquals(
    resolveNamedOrLegacyKey({
      namedKeysJson: '{"default":" named "}',
      legacyKey: "legacy",
      keyName: "default",
    }),
    "named",
  );
  assertEquals(
    resolveNamedOrLegacyKey({
      namedKeysJson: " ",
      legacyKey: " legacy ",
      keyName: "default",
    }),
    "legacy",
  );
  for (
    const namedKeysJson of ["{", "[]", "{}", '{"default":1}', '{"default":" "}']
  ) {
    assertThrows(() =>
      resolveNamedOrLegacyKey({
        namedKeysJson,
        legacyKey: "legacy",
        keyName: "default",
      })
    );
  }
  assertThrows(() =>
    resolveNamedOrLegacyKey({
      namedKeysJson: null,
      legacyKey: " ",
      keyName: "default",
    })
  );
});

Deno.test("Admin handler creates, reads and updates both temporal modes without civil columns", async () => {
  for (const allDay of [false, true]) {
    const harness = testHandler(adminUser());
    const temporal = {
      ...input(),
      all_day: allDay,
      start_calendar_date: allDay ? "2026-03-29" : null,
      end_calendar_date: allDay ? "2026-03-29" : null,
    };
    const createResponse = await harness.handler(
      request({
        operation: "create",
        client_submission_id: "11111111-1111-4111-8111-111111111111",
        input: temporal,
      }),
    );
    assertEquals(createResponse.status, 200);
    const created = harness.store.createValues as Record<string, unknown>;
    assertEquals(created.all_day, allDay);
    assertEquals(
      created.start_date,
      allDay ? "2026-03-28T23:00:00.000Z" : null,
    );
    assertEquals(
      created.end_date,
      allDay ? "2026-03-29T21:59:59.999999Z" : null,
    );
    assertEquals(Object.hasOwn(created, "start_calendar_date"), false);
    const updateResponse = await harness.handler(
      request({
        operation: "update",
        expected_modified_at: "2026-08-21T11:00:00.000Z",
        submission_id: 7,
        input: temporal,
      }),
    );
    assertEquals(updateResponse.status, 200);
    const updatedInput = (harness.store.updateValues as unknown[])[1] as Record<
      string,
      unknown
    >;
    assertEquals(updatedInput.all_day, allDay);
    assertEquals(updatedInput.start_date, created.start_date);
    assertEquals(updatedInput.end_date, created.end_date);
    harness.store.getResult = {
      submission: {
        ...record,
        all_day: allDay,
        start_date: created.start_date as string | null,
        end_date: created.end_date as string | null,
      },
      assets: [],
    };
    const readResponse = await harness.handler(
      request({ operation: "getById", submission_id: 7 }),
    );
    assertEquals(readResponse.status, 200);
    const detail = (await responseJson(readResponse)).submission as Record<
      string,
      unknown
    >;
    assertEquals(detail.all_day, allDay);
    assertEquals(detail.start_date, created.start_date);
    assertEquals(detail.end_date, created.end_date);
  }
});

Deno.test("Imported Save null-start rejection maps422 and does not accept provenance spoofing", async () => {
  const test = testHandler();
  test.store.updateResults = [{ outcome: "start_date_required" }];
  const body = {
    operation: "update",
    expected_modified_at: "2026-08-21T11:00:00.000Z",
    submission_id: 7,
    input: { ...input(), start_date: null, end_date: null, all_day: false },
  };
  const failed = await test.handler(request(body));
  assertEquals(failed.status, 422);
  assertEquals((await failed.json()).code, "START_DATE_REQUIRED");
  assertEquals(
    (await test.handler(request({ ...body, external_event_record_id: null })))
      .status,
    400,
  );
});

Deno.test("imported and human submissions share one DTO, told apart by the source record", async () => {
  const store = new FakeStore();
  store.listResult = [record, {
    ...record,
    id: 8,
    external_event_record_id: 12,
  }];
  store.getResult = { submission: store.listResult[1], assets: [] };
  const tested = testHandler(adminUser(), store);
  const rows = (await responseJson(
    await tested.handler(request({ operation: "list" })),
  )).submissions as Array<Record<string, unknown>>;
  assertEquals(rows.map((row) => row.external_event_record_id), [null, 12]);
  const detail = await responseJson(
    await tested.handler(request({ operation: "getById", submission_id: 8 })),
  );
  assertEquals(detail.submission, rows[1]);
});

Deno.test("removed source operations and options are refused before the store exists", async () => {
  for (
    const body of [
      { operation: "apply", submission_id: 7, target_event_id: 19 },
      { operation: "mergePreview", submission_id: 7, target_event_id: 19 },
      { operation: "eventCandidates", submission_id: 7 },
      { operation: "link", submission_id: 7, target_event_id: 19 },
      { operation: "listIgnoredSources" },
      { operation: "unIgnoreSource", external_event_record_id: 19 },
      {
        operation: "changeStatus",
        submission_id: 7,
        status: "rejected",
        ignore_source: true,
      },
      {
        operation: "promote",
        submission_id: 7,
        target: "event",
        acknowledge_current_source: true,
        expected_source_hash: "a".repeat(64),
      },
    ]
  ) {
    const test = testHandler();
    const response = await test.handler(request(body));
    assertEquals(response.status, 400, body.operation);
    assertEquals((await responseJson(response)).code, "VALIDATION_ERROR");
    assertEquals(test.created(), 0);
  }
});

Deno.test("Admin staged replay dispatch and stale Update return explicit outcomes", async () => {
  const replay = testHandler();
  replay.store.createOutcome = "replayed";
  replay.store.createResult = { ...record, status: "accepted" };
  const created = await replay.handler(
    request({
      operation: "create",
      client_submission_id: "11111111-1111-4111-8111-111111111111",
      input: input(),
    }),
  );
  assertEquals(created.status, 200);
  assertEquals((await responseJson(created)).outcome, "replayed");
  const stale = testHandler();
  stale.store.updateResults = [{ outcome: "submission_changed" }];
  const response = await stale.handler(
    request({
      operation: "update",
      submission_id: 7,
      expected_modified_at: "2026-08-21T11:00:00.000001Z",
      input: input(),
    }),
  );
  assertEquals(response.status, 409);
  assertEquals((await responseJson(response)).code, "SUBMISSION_CHANGED");
  const staged = testHandler();
  const body = {
    operation: "associateStagedAsset",
    submission_id: 7,
    asset: uploadReceipt(),
  };
  const associated = await staged.handler(request(body));
  assertEquals(associated.status, 200);
  assertEquals(await responseJson(associated), {
    outcome: "created",
    asset: { id: 3, url: copy.url, width: 640, height: 480 },
  });
  assertEquals(staged.copies, [body.asset.url]);
  assertEquals(staged.store.calls, [
    "findStagedAssociation",
    "associateStagedAsset",
  ]);
  assertEquals(staged.store.addAssetValues, [7, body.asset, copy]);
  staged.store.stagedAssetResult = { outcome: "metadata_conflict" };
  const conflict = await staged.handler(request(body));
  assertEquals(conflict.status, 409);
  assertEquals((await responseJson(conflict)).code, "ASSET_METADATA_CONFLICT");
  const forbidden = testHandler(adminUser({ app_metadata: {} }));
  assertEquals((await forbidden.handler(request(body))).status, 403);
  assertEquals(forbidden.created(), 0);
});

Deno.test("legacy Save envelopes fail closed before constructing the privileged store", async () => {
  for (
    const body of [{ operation: "create", input: input() }, {
      operation: "update",
      submission_id: 7,
      input: input(),
    }]
  ) {
    const test = testHandler();
    assertEquals((await test.handler(request(body))).status, 400);
    assertEquals(test.created(), 0);
  }
});

Deno.test("a known staged association answers without copying, even when the upload is gone", async () => {
  // A legacy association still references the upload itself.
  for (const url of [copy.url, uploadReceipt().url]) {
    const known = testHandler(adminUser(), new FakeStore(), async () => {
      throw new CloudinaryAssetUnavailableError();
    });
    known.store.knownAssociation = {
      outcome: "replayed",
      asset: { id: 3, url, width: 640, height: 480 },
    };
    const response = await known.handler(request({
      operation: "associateStagedAsset",
      submission_id: 7,
      asset: uploadReceipt(2),
    }));
    assertEquals(response.status, 200);
    assertEquals(await responseJson(response), {
      outcome: "replayed",
      asset: { id: 3, url, width: 640, height: 480 },
    });
    assertEquals(known.copies, []);
    assertEquals(known.store.calls, ["findStagedAssociation"]);
  }

  const conflict = testHandler();
  conflict.store.knownAssociation = { outcome: "metadata_conflict" };
  const response = await conflict.handler(request({
    operation: "associateStagedAsset",
    submission_id: 7,
    asset: uploadReceipt(),
  }));
  assertEquals(response.status, 409);
  assertEquals((await responseJson(response)).code, "ASSET_METADATA_CONFLICT");
  assertEquals(conflict.copies, []);
});

Deno.test("a failed association lookup copies nothing", async () => {
  const test = testHandler();
  test.store.error = new AdminSubmissionStoreError({ message: "details" });
  const response = await test.handler(request({
    operation: "associateStagedAsset",
    submission_id: 7,
    asset: uploadReceipt(),
  }));
  assertEquals(response.status, 500);
  assertEquals((await responseJson(response)).code, "DATABASE_ERROR");
  assertEquals(test.copies, []);
});

Deno.test("both asset writes refuse a failed copy without writing", async () => {
  for (const operation of ["addAsset", "associateStagedAsset"]) {
    for (
      const [failure, status, code, reason] of [
        [
          new CloudinaryAssetUnavailableError(
            new CloudinaryUploadError(
              "stored_format:image/jpeg",
              "private details",
            ),
          ),
          409,
          "ASSET_UNAVAILABLE",
          "stored_format:image/jpeg+source_missing",
        ],
        [
          new CloudinaryCopyUnavailableError(
            new CloudinaryUploadError(
              "stored_format:image/jpeg",
              "private details",
            ),
          ),
          503,
          "ASSET_COPY_UNAVAILABLE",
          "stored_format:image/jpeg",
        ],
      ] as const
    ) {
      const test = testHandler(
        adminUser(),
        new FakeStore(),
        () => Promise.reject(failure),
      );
      const logs: unknown[][] = [];
      const consoleError = console.error;
      console.error = (...details) => logs.push(details);
      let response: Response;
      try {
        response = await test.handler(
          request({ operation, submission_id: 7, asset: uploadReceipt() }),
        );
      } finally {
        console.error = consoleError;
      }
      assertEquals(logs, [
        ["admin-content-submissions copy failed", code, reason],
      ]);
      assertEquals(response.status, status);
      assertEquals((await responseJson(response)).code, code);
      assertEquals(
        test.store.calls,
        operation === "addAsset" ? [] : ["findStagedAssociation"],
      );
    }
  }
});

Deno.test("both asset writes refuse a URL that is not an upload of this account", async () => {
  const upload = uploadReceipt().url;
  for (const operation of ["addAsset", "associateStagedAsset"]) {
    for (
      const url of [
        copy.url,
        upload.replace("/demo/", "/other/"),
        upload.replace("/v1/", "/"),
        upload.replace("/v1/", "/w_100/v1/"),
        "https://res.cloudinary.com/demo/image/upload/v1/new.jpg",
      ]
    ) {
      const test = testHandler();
      const response = await test.handler(
        request({
          operation,
          submission_id: 7,
          asset: { ...uploadReceipt(), url },
        }),
      );
      assertEquals(response.status, 400);
      assertEquals((await responseJson(response)).code, "VALIDATION_ERROR");
      assertEquals(test.created(), 0);
      assertEquals(test.copies, []);
    }
  }
});

Deno.test("R04: a re-upload after a concurrent commit and a destroyed upload replays one association", async () => {
  /** Keeps one association per upload identity, as the database does. */
  class AssociationStore extends FakeStore {
    rows = new Map<string, SubmissionAssetRecord>();
    #key = (url: string) => url.replace(/^.*\/v[0-9]+\//, "");
    override async findStagedAssociation(
      ...args: Parameters<AdminSubmissionStore["findStagedAssociation"]>
    ): Promise<FindStagedAssociationStoreResult | null> {
      const asset = this.rows.get(this.#key(args[1].url));
      return asset ? { outcome: "replayed", asset } : null;
    }
    override async associateStagedAsset(
      ...args: Parameters<AdminSubmissionStore["associateStagedAsset"]>
    ): Promise<AssociateStagedAssetStoreResult> {
      const known = await this.findStagedAssociation(args[0], args[1]);
      if (known) return known;
      const { url, width, height } = args[2];
      const asset = { id: this.rows.size + 3, url, width, height };
      this.rows.set(this.#key(args[1].url), asset);
      return { outcome: "created", asset };
    }
  }
  const store = new AssociationStore();
  // Both requests miss the lookup and reach the copy before either commits.
  const bothCopying = Promise.withResolvers<void>();
  const firstCommitted = Promise.withResolvers<void>();
  let copies = 0;
  const { handler } = testHandler(adminUser(), store, async () => {
    copies += 1;
    if (copies === 1) {
      await bothCopying.promise;
      return copy;
    }
    bothCopying.resolve();
    await firstCommitted.promise;
    throw new CloudinaryAssetUnavailableError();
  });
  const associate = (version: number) =>
    handler(request({
      operation: "associateStagedAsset",
      submission_id: 7,
      asset: uploadReceipt(version),
    }));

  const first = associate(1);
  const second = associate(1);
  assertEquals((await responseJson(await first)).outcome, "created");
  firstCommitted.resolve();
  const refused = await second;
  assertEquals(refused.status, 409);
  assertEquals((await responseJson(refused)).code, "ASSET_UNAVAILABLE");

  assertEquals(await responseJson(await associate(2)), {
    outcome: "replayed",
    asset: { id: 3, url: copy.url, width: 640, height: 480 },
  });
  assertEquals(copies, 2);
  assertEquals(store.rows.size, 1);
});
