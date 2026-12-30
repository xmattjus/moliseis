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

## Personal metadata audit of referenced images

`audit_image_metadata.ts` is read-only. It downloads each referenced image
from the public CDN and inspects it with ExifTool. It needs no Cloudinary or
Supabase credentials and makes no Admin API calls. It prints counts by status
(`clean`, `personal`, `out_of_scope`, `unavailable` for a 404, `unverified`,
`error`, which includes invalid URLs) and by category (`location`, `author`, `device`, `capture_time`, and
`description` for free-text fields, which need a manual look). Any other tag
that is not known technical metadata counts as `unreviewed`: unknown is never
clean. The text of an ICC profile is `unreviewed` too, except five tags
of [a few verified profiles](#verified-icc-profiles), and so is all XMP, except
the two tags of [one verified packet](#verified-xmp-packet).
Cloudinary URLs are audited on the stored original, without their delivery transformations and without their extension, which is a conversion too.
A Cloudinary URL whose original cannot be told for certain, a file that ExifTool
does not read as an image, and an ExifTool error or warning are `unverified`.
Images hotlinked from other sites are `out_of_scope`: they are counted and
reported, never downloaded. A list with no image in scope is never `verified`:
compare `total` with a `select count(*)` of the same export.
`verified` is true only when every image in scope was checked and found clean:
use the first run for discovery, and require `verified` for the final check. The
per-URL list of images that are not clean goes to the report file: keep it
private and out of the repository.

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

With `--retired`, the tool requests each URL of a list of retired URLs exactly
as stored, transformations included, and inspects nothing. Each URL is
`unavailable` (404), `served` or `error`; `verified` is true only when every
URL is `unavailable`.

```sh
deno run --allow-net=res.cloudinary.com --allow-read --allow-write \
  supabase/tools/audit_image_metadata.ts --retired retired.csv retired-report.json
```

Its tests use the synthetic images in `fixtures/image_metadata/` (fake GPS,
author, device and capture time), which `make_fixtures.sh` regenerates with
ImageMagick and ExifTool, and a browser canvas in `audit_image_metadata_fixtures.ts`.
Those that need ExifTool run only when it is granted:

```sh
deno test --allow-read --allow-write --allow-run=exiftool \
  supabase/tools/audit_image_metadata_test.ts
```

### Verified ICC profiles

The text of an ICC profile can name a person or a device, so it is `unreviewed`.
The audit ignores it only when the SHA-256 of the whole profile is one of those
in `audit_image_metadata.ts`, and the file holds no other profile. It exempts
only the description, the copyright and the three signatures of the header
(manufacturer, model and creator). It reads bytes and tags in one ExifTool call,
made only for an image with one of those tags. Nothing is decided from the
texts, and every other tag is judged as before.

| SHA-256 | Profile | Texts |
| --- | --- | --- |
| `12afb4d9…edb37bc` | The sRGB profile that Chromium browsers write in the images that a canvas encodes | `sRGB`, `Google Inc. 2016` |
| `0a8a33ae…dbacda7a` | [`sRGB-v2-micro.icc`](https://github.com/saucecontrol/Compact-ICC-Profiles/blob/bdd84663061bc4ae95ca70decff54f581e27f702/profiles/sRGB-v2-micro.icc) of Compact ICC Profiles, CC0 | `uRGB`, `CC0`, `saws`, `ctrl`, `hand` |
| `2e2c5534…1ba995` | The same, with 28 instead of 95 as the size of its description | the same |

**Chromium.** Google does not publish this digest: it was measured on images. On
2026-12-28 it was the same in the JPEG and in the WebP of a synthetic canvas made
with Chromium 159.0.8154.112, and the operator reported it from Brave
159.1.101.67, and the copyright in the
[source of Skia](https://github.com/google/skia/blob/main/src/encode/SkICC.cpp),
the graphics library that writes it. To check it again, run the script in
`audit_image_metadata_fixtures.ts` in a browser, save the image and compare:

```sh
exiftool -b -ICC_Profile canvas.webp | sha256sum
```

**Compact.** The first is the published file. The second is that file with byte
143, counted from zero, changed from `5f` to `1c`; the fixture is made this way,
and a stored copy had the same digest. Who changed it is not known: the profile
ID in the header is the MD5 of the published file, not of this one.

Both declare version 2.1.0. The closest specification that the ICC still serves
is [ICC.1:2001-04](https://www.color.org/ICC_Minor_Revision_for_Web.pdf), for
2.4.0, whose description type (6.5.17, table 68) is the one of
[version 3.2 of 1995](https://www.color.org/icc32.pdf) (6.5.13, table 55), from
before 2.1.0. That type ends with 67 bytes of Macintosh text, which "should be
filled with 0's" when unused.

- The published file declares them, so its size is right. It is a tolerated
  deviation: other tags are packed inside those 67 bytes. The rule against
  partial overlaps is explicit only in
  [later versions](https://www.color.org/specification/ICC.1-2022-05.pdf) (7.3.1).
- The other file is **malformed**: its size stops right before the 67 bytes.
  Readers tolerate it: lcms
  [says so in its code](https://github.com/mm2/Little-CMS/blob/lcms2.16/src/cmstypes.c)
  about "buggy profiles" with less data than required, and gives the same texts
  for both files, as Argyll and ExifTool do. That is no proof of conformity.

It is accepted all the same, because the audit looks for personal data, not for
conformity. Header, tag table and tags cover all of its 456 bytes, equal to the
published ones except for a number that holds no text. A reader that trusts the
size, or one that goes on for 67 bytes, finds only them: no Unicode or
Macintosh text, since both counts are 0. This holds for this file only, and says
nothing about a malformed description in another one.

**Another profile.** It stays `unreviewed` and stops the batch, also when a
browser, a library or a phone writes it in every image. To accept it, find the
same bytes in a public source or in a synthetic image made on purpose, account
for every byte, add its digest, fixture and row here, and have it reviewed. A
digest taken only from a stored photo is never enough. There is no rule for a
class of profiles: a well formed text can still name a person, so a list of
texts would be needed anyway, with a parser on top. If new profiles keep coming,
the way out is to stop storing them, with a conversion to sRGB in the copy. That
changes the functions and the colours, and needs its own change.

**Known limit**, for profiles that are not verified. ExifTool shows neither the
Unicode and Macintosh parts of a description nor private tags, so a profile
made on purpose with a text only there, and no other text, is reported as clean.

### Verified XMP packet

[`DigitalSourceType`](http://cv.iptc.org/newscodes/digitalsourcetype/) is the
IPTC field that says how a picture was made, for example with AI. It is worth
keeping, and it is not personal data, but its value and the packet around it can
hold any text. So the audit ignores two tags, `XMP-iptcExt:DigitalSourceType` and
`XMP-x:XMPToolkit`, only when all the XMP of the file is the 2924 bytes that
ExifTool writes for one code, `compositeWithTrainedAlgorithmicMedia`, and nothing
else. No tag, namespace, address or name of a program is trusted by itself.

The reference is made from a fixture, never from a stored photo:

```sh
exiftool -q -all= '-XMP-iptcExt:DigitalSourceType=http://cv.iptc.org/newscodes/digitalsourcetype/compositeWithTrainedAlgorithmicMedia' \
  -o "${reference:?a new .jpg}" supabase/tools/fixtures/image_metadata/jpeg_small.jpg
exiftool -b -XMP "$reference" | sed "s/Image::ExifTool [0-9.]*'/Image::ExifTool 13.55'/" | sha256sum
```

It gives `017405071491b034c431ed88ae60fa2740a9c35a87d7d3b0c101ee54c460879b`. On
2026-12-28 the packets of ExifTool 12.76, 13.55 and 13.69 differed only in the
version, and the operator reported the bytes of 13.55 in a stored copy. The
original of that photo named another program, so the packet was written on the
way to the copy.

**What can vary**: only the four digits of the version, `NN.NN`, at bytes 115 to
119 counted from zero. They change when Cloudinary updates its ExifTool, and a
digest for each version would stop a batch each time for no new information. The
rest, with the padding and the `xpacket` instructions, is compared by SHA-256
after the version is put back to `13.55`. There is no XML parser.

**What is read**: one call gives the raw bytes of every packet in the file, then
the values of every tag with these two names, in any group. The whole output must
be the packet and its two values. A second packet, also inside EXIF, a tag with
the same name elsewhere, a comment, or one more byte makes it something else, and
then both tags stay `unreviewed`. The output is not JSON, because there ExifTool
drops the NUL bytes. A failed call is an `error`.

**Another packet** stays `unreviewed` and stops the batch: another code of IPTC,
such as `trainedAlgorithmicMedia`, a second field, or another way to write the
same field. To accept one, make it with a synthetic image as above, and have its
digest, fixture and text here reviewed.

## Repair of the pending photos that do not pass the audit

`repair_submission_images.ts` replaces them with sanitized copies through the
deployed Admin and upload functions. Its only documented use is step 1.13 of
[the image hygiene runbook](submission_image_hygiene_runbook.md#repair-of-the-photos-that-block-the-audit-step-113),
which defines the `repair` command, the login and every step.

- `plan` audits the photos of an export of associations and writes the manifest;
- `run` reports what a batch would do, and does it only with `--execute`;
- `accept` records that a person compared the new copies with their originals,
  and refuses any other pair than those of the list that the person used;
- `contest` reopens a closed entry whose copy is wrong;
- `save` keeps the original of a repair by hand;
- `settle` closes an entry repaired by hand, if the server agrees and the
  original is saved;
- `check` compares every closed entry with the server and the saved files.

All of them need `--project`. The workspace must be a private folder outside the
repository: it holds the manifest, the original photos and their copies.

Its tests need no service. Those that use the real ExifTool run only when it
is granted. `supabase/tests/run_submission_image_hygiene_db_test.sh` runs a batch
with the real database functions of a local Supabase.

```sh
deno test --allow-env --allow-read --allow-write --allow-run=exiftool \
  supabase/tools/repair_submission_images_test.ts
```

## Replacement of the historical images

`replace_historical_images.ts` copies every historical photo without its
metadata, moves the rows to the copy, then destroys the original. An operator
runs it once, against production, and a destroyed original cannot be recovered:
follow [its runbook](historical_image_replacement_runbook.md) step by step, which
also says how to recover a database that was restored from an older backup.

Its tests need no service. Those that use ExifTool and ImageMagick run only when
both are granted. `supabase/tests/run_historical_image_replacement_db_test.sh`
runs its transaction and the recovery on a local Supabase.

```sh
deno test --allow-env --allow-read --allow-write --allow-run=exiftool,convert \
  supabase/tools/replace_historical_images_test.ts
```
