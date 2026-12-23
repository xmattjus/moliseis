# External Event migration tools

These tools prepare and test audited migration data. No production audit,
backfill, freeze or cut-over has been executed by this implementation.

`audit_external_events.ts` consumes a JSON export with `submissions` (complete
database rows) and `observations` (parsed `EventiMoliseEvent` values from the
existing production provider adapter). `mismatch_evidence` optionally supplies
explicit operator classifications and evidence references. Capture raw provider
responses alongside this export so its interpretation can be reproduced.

Export only known historical technical importer rows, selected using the audited
legacy importer UUID, including accepted/rejected/pending history. Include
malformed notes in that population so failures are visible. Do not include human
submissions or select only successfully parsed notes. The UUID identifies
candidate history; source notes establish identity only, never immutable content
or image-attempt evidence. Keep exports private: submission rows contain
contributor identity.

```sh
deno run --allow-read supabase/tools/audit_external_events.ts audit-export.json
deno test --allow-read supabase/tools/external_event_migration_test.ts
```

The audit reports historical identity repetition separately from duplicate
current observations. Multiple historical revisions can be legitimate; multiple
canonical Event links remain a conflict. Handled ordering follows
`handled_at DESC NULLS
LAST, id DESC`, after UTC timestamp normalization,
retaining microseconds. Shadow comparison canonicalizes the moderated row only
for diagnostics. It never uses that row as an immutable source snapshot. Missing
observations, invalid rows, conflicting source observations and unexplained
differences remain unresolved.

The backfill drift baseline MUST be the SQL JSONB export from
`export_external_event_history.sql`, not a PostgREST export. The latter can
round coordinates differently from the direct SQL connection. Supply the audited
legacy UUID through psql's `legacy_importer_user_id` variable; save the JSON
privately and add the provider `observations` array and evidence manifest. SQL
JSONB preserves raw six-digit timestamps and double values. Backfill revalidates
all exported columns under locks, normalizing only named timestamp columns for
transport offset equivalence. Plaintext is never interpreted as a timestamp.

`planVerifiedBackfill` accepts closed classifications with evidence references,
per-submission source captures and separate mismatch explanations. A missing
observation only means unknown to the audit. A verified-absence classification
requires an explicit provider discovery/availability evidence reference. Pending
without its own capture, failed notes/adapter observations, contradictory
captures, accepted Place history or conflicting canonical Event links block the
gate.

`backfillVerifiedPlans` is privileged one-shot direct SQL tooling, not a public
RPC. It locks all submissions, then records, then Events; revalidates the
export; populates only verified provenance; preserves moderated
content/resolution; and calls the existing private enqueue primitive. Each batch
is atomic. Set `rollback: true` for local/dry-run verification. No production
invocation is included in this implementation. Replay validates existing record
snapshots and tuples instead of rewriting them. Legacy pending image budgets
consume the explicit migration timestamp unless a positive never-attempted
evidence reference is supplied; zero assets is not proof.

Migration manifest fields:

- `submissions`, `observations`: the complete SQL JSONB history and production
  adapter observations described above;
- `captures`: each verified source capture has submission ID, strong identity,
  `origin: verified_source_capture`, normalized v1 value and `evidence_ref`;
- `decisions`: one closed classification per audited identity, with the specific
  evidence/authorization references enforced by `planVerifiedBackfill`;
- `mismatch_evidence`: explicit mismatch classifications, never a percentage;
- `proposal_explanations`: exact strong identity, pending source hash and
  reference proving that source state remains unhandled;
- `never_attempted`: only positively verified pending submission IDs and
  evidence references; use an empty list for conservative image-budget
  consumption;
- `migration_timestamp`: explicit six-digit timestamp for budget consumption;
  The configured technical UUID comes only from the existing
  `EXTERNAL_EVENTS_IMPORTER_USER_ID` environment variable and is passed only to
  the real ingest RPC during dry-run. A manifest `importer_user_id` is rejected.
  Local `--plan` needs no importer environment; historical identity is never
  rewritten.

```sh
# Local JSON planning; no database access.
deno run --allow-read supabase/tools/migrate_external_events.ts manifest.json --plan
# Supply the privileged connection privately in MIGRATION_DB_URL. Never log it.
deno run --allow-read --allow-env --allow-net supabase/tools/migrate_external_events.ts manifest.json --dry-run
# ONLY after M9 release gates and operator authorization, not during implementation:
deno run --allow-read --allow-env --allow-net supabase/tools/migrate_external_events.ts manifest.json --apply
```

`--apply` additionally requires nonempty `release_gates` evidence references for
`additive_schema_notifications`, `compatible_admin_backend`,
`updated_admin_client`, `legacy_writer_frozen`, `queued_inflight_drained`,
`writer_quiescent`, `reviewed_audit_manifest`, and quiescent `t0` on the current
Europe/Rome date. These are auditable operator assertions, not an invented
runtime freeze API. The command runs the production-contract dry-run before
backfill and reports backfill separately from **NOT_EXECUTED** production
cut-over. It does not schedule, unschedule, deploy, fetch provider data,
activate ingest or retire the legacy writer. M9 owns those operational steps.
Keep the writer frozen throughout.

The new importer already uses only `ingestPreparedObservations` →
`ingest_external_event`; city/name/day similarity is advisory only. Preparing
that code does not authorize activation. Deploy/activate the provenance-aware
importer only at rollout step 8, after explicit cut-over and permanent legacy
retirement.

Apply checks the original quiescent T0 date before dry-run, again after dry-run,
and inside the committing backfill transaction immediately before completion.
Crossing Rome midnight rolls back; a fresh audit/T0 is required before cut-over.

`--plan` delivers the exported-data gate report: exact unresolved counts, closed
classifications and evidence references. Dataset kind and population evidence
must be explicit. The tool does not claim live production readiness from JSON
inputs. `--dry-run` adds `ROLLED_BACK_VERIFIED` only after the real production
RPC contract passes; an unexplained proposal fails the transaction. No mismatch
percentage is accepted. Populate `external_event_cutover_report.template.json`
with actual production evidence under M9: its counts are initially unknown and
production audit/backfill/cut-over remain **NOT_EXECUTED** in this
implementation.

## Cloudinary image hygiene check

`verify_cloudinary_image_hygiene.ts` runs tasks 1.1–1.3 of the
`submission-image-hygiene` change against the real Cloudinary account.

- It reports the content preset's incoming transformation and allowed formats.
- It uploads the synthetic images in `fixtures/cloudinary_hygiene/` (fake GPS,
  author, device and capture time) in four variants:
  - `current` and `current_no_limits`: today's signed contracts, with and
    without size limits, which signatures issued before the rollout still
    send. They strip metadata only if the preset itself carries the flag, and
    `old_signatures_stripped` reports whether it does.
  - `candidate`: the signed contract with the flag added.
  - `candidate_no_limits`: the flag alone, as a client that nulls both size
    limits gets it.
  - `import_candidate`: the external event import path, without the preset.
- It downloads each stored original, inspects it with ExifTool and checks the
  orientation by pixels.
- It destroys a test object through the Upload API by `asset_id` with CDN
  invalidation, trying `/destroy` and then `/image/destroy`, and falls back to
  `public_id`. It waits for the delivery URL to answer 404, re-uploads the same
  `public_id` and downloads the new object. After a destruction by `asset_id`
  it retries it and requires the new object to survive.
- `--flag` takes any transformation; the default is `fl_force_strip,f_webp`, the preset's.
- It reports whether Cloudinary lists backup versions.
- It signs uploads with timestamps 55, 65 and 120 minutes old and requires
  only the first to be accepted, the others refused as stale (task 1.4).
  `--signature-only` runs this check alone.

`--check` runs one of the gates of tasks 1.6–1.8 alone instead:

- `copy` (1.6): uploads each fixture without stripping under
  `content_submissions/`, requires it to keep its metadata, copies it by URL
  from `v<version>/<public_id>` into `submissions/<uuid>` with
  `overwrite=false`, the flag and `allowed_formats`, then checks the copy's
  original with the sentinel and with the audit tool's classification, plus
  WebP format, size and orientation by pixels.
- `cdn-forms` (1.7): warms the versioned original, the unversioned URL with
  and without extension and a `w_400` derivative of an upload and of its copy,
  destroys each by `public_id` with invalidation, and reports the seconds until
  each form answers 404. The app requests stored versioned URLs unchanged;
  `w_400` stands for a transformed form. A form still served after
  `--cdn-wait` fails the gate.
- `listing-start` and `listing-resume` (1.8): the first creates three objects
  under `moliseis_listing_check/<run>/`, named in the reverse of their creation
  order, lists the prefix with `direction=asc` and reports whether the order
  is by creation time or by name. Whatever the order, it saves `next_cursor` to
  a new `--state` file, prints its path as `state_file` and keeps the objects;
  if it cannot save it, it fails and destroys them. It waits up to 40 attempts
  for new uploads to be listed. The last line printed is `State saved` or
  `FAILED:` with the reason. Run the second at least 20
  hours later: it adds a fourth object, resumes from the saved cursor, reports
  whether the cursor was accepted and continued where the first page stopped,
  then destroys all four and deletes the file. A resume that is too early, or
  that fails for any reason other than a refused cursor, keeps the three
  objects and the file, so it can be repeated. Pages hold two objects, not 100,
  so three objects produce a cursor.

Every object it creates is registered before upload, destroyed at the end and
tagged `moliseis_hygiene_check`. The output contains results only: no secrets,
URLs or metadata values. It exits with status 1 if:

- any candidate variant keeps personal metadata or shows the wrong orientation;
- the CDN still serves the destroyed object within `--cdn-wait`;
- a task 1.2 property fails;
- a signature older than one hour is accepted, or one of 55 minutes is refused;
- the final cleanup fails;
- with `--check`, the chosen gate fails.

The sentinel check only detects the synthetic fixtures; it is not a policy for
deciding which real images to sanitize.

```sh
export CLOUDINARY_CLOUD_NAME=… CLOUDINARY_API_KEY=… CLOUDINARY_API_SECRET=…
export CLOUDINARY_CONTENT_UPLOAD_PRESET=…
deno run --allow-env --allow-net=api.cloudinary.com,res.cloudinary.com \
  --allow-read --allow-write --allow-run=exiftool \
  supabase/tools/verify_cloudinary_image_hygiene.ts \
  [--flag fl_force_strip,f_webp] [--cdn-wait 300] [--skip-destroy] [--signature-only]
  # or: --check copy | --check cdn-forms | --check listing-start --state <file>
  #   | --check listing-resume --state <file>
deno test --allow-read --allow-write --allow-run=exiftool \
  supabase/tools/verify_cloudinary_image_hygiene_test.ts
```

Requires ExifTool on `PATH`. `fixtures/cloudinary_hygiene/make_fixtures.sh`
regenerates the images (JPEG, PNG, WebP, HEIC and GIF) with ImageMagick,
ExifTool and Python with `pillow-heif`. Whether backup is enabled must also
be confirmed in the Cloudinary console, because a missing versions list does not
prove that older backups are absent.

## Personal metadata audit of referenced images

`audit_image_metadata.ts` is read-only. It downloads each referenced image
from the public CDN and inspects it with ExifTool. It needs no Cloudinary or
Supabase credentials and makes no Admin API calls. It prints counts by status
(`clean`, `personal`, `unavailable` for a 404, `error`, which includes invalid
URLs) and by category (`location`, `author`, `device`, `capture_time`, and
`description` for free-text fields, which need a manual look). Any other tag
that is not known technical metadata counts as `unreviewed`: unknown is never
clean. Cloudinary URLs are audited on the stored original, without their
delivery transformations; a transformed URL without a version, a file that
ExifTool does not read as an image, and an ExifTool error or warning are
`unverified`. An empty list is never `verified`: compare `total` with a
`select count(*)` of the same export.
`verified` is true only when every URL was checked and found clean: use the
first run for discovery, and require `verified` for the final check. The per-URL list of images
that are not clean goes to the report file: keep it private and out of the
repository.

Export the URLs from the Supabase SQL editor as CSV, one query per table, so
that published images are counted apart from submission images:

```sql
select distinct url from public.media;              -- media.csv, published (soft-deleted included)
select distinct url from public.submissions_assets; -- submissions.csv
```

```sh
deno run --allow-net=res.cloudinary.com --allow-read --allow-write \
  --allow-run=exiftool supabase/tools/audit_image_metadata.ts \
  media.csv media-report.json
deno run --allow-net=res.cloudinary.com --allow-read --allow-write \
  --allow-run=exiftool supabase/tools/audit_image_metadata.ts \
  submissions.csv submissions-report.json
```

If `media` holds URLs from other hosts, widen `--allow-net` to those hosts or
they are reported as `error`.

With `--retired`, the tool requests each URL of a list of retired URLs exactly
as stored, transformations included, and inspects nothing. Each URL is
`unavailable` (404), `served` or `error`; `verified` is true only when every
URL is `unavailable`.

```sh
deno run --allow-net=res.cloudinary.com --allow-read --allow-write \
  supabase/tools/audit_image_metadata.ts --retired retired.csv retired-report.json
```

## Cloudinary copy latency

`measure_cloudinary_copy_latency.ts` measures the server-side copy of
alternative B in `openspec/changes/submission-image-hygiene/architecture-comparison.md`.
It stages one image five times through the content preset, as an installed app
does. Then it copies by URL into unique public IDs with `fl_force_strip,f_webp`:
one at a time, then as a batch of five, both in parallel and sequentially. It
also measures a no-op round trip as the network baseline from where it runs.
It prints timings only, and destroys every object it created (tag
`moliseis_copy_latency_check`). Pass a real phone photo, so that the staged
size is realistic.

```sh
export CLOUDINARY_CLOUD_NAME=… CLOUDINARY_API_KEY=… CLOUDINARY_API_SECRET=…
export CLOUDINARY_CONTENT_UPLOAD_PRESET=…
deno run --allow-env --allow-net=api.cloudinary.com --allow-read \
  supabase/tools/measure_cloudinary_copy_latency.ts --image photo.jpg [--runs 10]
```
