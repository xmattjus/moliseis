# Architecture comparison: shared names vs server-owned copies

Decision input for change 2 of #69 (invariants 18 and 19). The owner chose alternative B on 2026-12-20, and the proposal, design, specs and tasks were rewritten from it.

## Why the current plan does not converge

Every review of PR #79 has found new major issues, and every fix has added state: generations, claims, release, quarantine, reopen, verified receipts, `reopened` rows, `absent_verified_at`, the legacy upload window. They all compensate for one fact.

An app upload is named `content_submissions/<sha256 of its bytes>`, and installed clients refuse any other name (`supabase_cloudinary_upload_preparation_client.dart`). So the name that rows reference is:

- **shared**: identical bytes from different users resolve to one object;
- **reusable**: after a destruction, anyone with those bytes and a signature recreates an object under the same name.

Cloudinary destroys only by name (destroy by `asset_id` was refused, task 1.2) and gives no bound on when a request ends. So a destruction can always meet a later incarnation of the same name, and keeping that race safe needs a distributed protocol between the database and a store with no conditional delete. Each patch of the protocol opens new interleavings, and that is why the reviews do not converge.

## Alternative A: the current plan

References keep pointing at shared, content-addressed names. A coordination table fences destruction against association (see `design.md`).

- **Moving parts:** coordination table with generations and claims; the reserve, confirm, quarantine, release, take-over and reopen transitions; preflight verification of re-uploads in two Edge Functions; preparation changes; Admin recovery; reconciliation; quarantine bookkeeping. On top of that, the legacy-window rules, because stripping depends on the client's signature.
- **Invariant 19** for new images depends on the preset and on the signed contract. Uploads made with old signatures are historical by definition.

## Alternative B: staging names, server-owned copies

The upload contract does not change, so installed apps keep working, but the content-addressed namespace becomes a **staging area only**. When `submit-content` or `admin-content-submissions` associates an image, the server copies it by URL into a **unique, never-reused** name such as `submissions/<uuid>`, applying `fl_force_strip,f_webp`. The rows store only the copy's URL. The copy reuses `uploadRemoteImage`, the import path verified in task 1.1.

What holds by construction:

1. **No new reference points at a staging name.** References to staging names form a fixed historical set that only shrinks, so the staging cleanup destroys only names without references. If a late destroy hits a fresh re-upload of the same bytes, the only effect is that its copy fails. The association is then refused as `ASSET_UNAVAILABLE`, which is the existing recoverable path: Public prepares again, and Admin uploads again.
2. **A unique name gets its first reference only in the request that created it.** That request is bounded by the Edge Function wall-clock limit (150 s on Free, 400 s on paid plans), and promotion copies a URL inside a transaction that already holds a reference. So a unique object with no reference that is older than a margin well past that bound (for example 24 hours) stays unreferenced forever. Destroying it needs no coordination, and a late destroy can only reach that same dead object. Change 4 can destroy an account's copies as soon as their rows are gone.
3. **Invariant 19 is enforced on the server** for every new reference, whatever the client or its signature did. The legacy window, `old_signatures_stripped` and the preset dependency stop mattering for new images.

Removed relative to A: the coordination table, generations, claims, quarantine, reopen, the preflight verification and the preparation changes. What remains is two cleanup passes over listings, staging and unique, each one "list, check references, destroy", plus the copy step.

Kept from the work done so far:

- the task 1 results (stripping flag, destroy by `public_id`, backup, signature validity);
- the verification script and the audit;
- the Admin `ASSET_UNAVAILABLE` recovery;
- the idempotent replay of both functions.

### Costs and open points of B

| Point | Why it matters | How it is settled |
|---|---|---|
| Copy latency | `submit-content` makes no Cloudinary call today; up to 5 images (`MAX_SUBMISSION_ASSETS`) per submission, under the 20 s Cloudinary timeout and the 150 s wall-clock limit | `measure_cloudinary_copy_latency.ts` (in the PR history) on the real account with a real phone photo |
| Copies made before a replay or a failed RPC | They are orphans in the unique namespace | Unique cleanup with a margin. Optionally, resolve replay before copying |
| Storage | Staging and copy coexist until the staging cleanup runs | Bounded by the 48-hour grace |
| Lost deduplication | Each submission owns its copy | Not a requirement; shrinks the blast radius of a deletion |
| Other writers of Cloudinary URLs | Property 2 needs every new reference to come from a copy made in the same request | Task 2.1 audit of every writer of `media.url` and `submissions_assets.url` |
| Historical references | The 6 root objects and the staging references stay as they are | Out of scope as today; a later one-time server copy can replace the manual procedure |
| Admin receipts older than 48 hours | Their staging object may be gone | Existing `ASSET_UNAVAILABLE` recovery |

## Decision criteria

B is preferred if the measurement shows that a full 5-image submission can be copied within a few seconds (p95 of the parallel batch well under the 20 s Cloudinary timeout), with no failures. Otherwise, the copy cannot sit in the request path. Copying after the RPC would leave rows pointing at staging names, which brings back the race of A, so the fallback is A with a smaller scope, decided after the numbers.

## Measurement (2026-12-20)

`measure_cloudinary_copy_latency.ts` on the real account, run from the operator's machine with a 5.3 MB phone photo (staged as 64 KB WebP by the preset), 10 runs, no failures, every object destroyed:

| Step | p50 | p95 |
|---|---|---|
| Network round trip with no image work (baseline) | 0.80 s | 0.82 s |
| Staging upload, as the app does it | 2.03 s | 2.88 s |
| One copy by URL | 1.23 s | 1.53 s |
| 5-image submission, copies in parallel | 1.54 s | 1.70 s |
| 5-image submission, copies in sequence | 5.73 s | 6.31 s |

A copy costs about 0.4–0.7 s over the baseline round trip. From an Edge Function the round trip should be shorter. A full submission with parallel copies adds under 2 s, against the 20 s Cloudinary timeout and the 150 s wall-clock limit. The decision criterion is met: alternative B is preferred.

