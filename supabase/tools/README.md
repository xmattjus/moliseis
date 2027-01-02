# Operator tools

Nothing here runs by itself. A command that reads or changes production needs the
owner's authorization, each time. Keep exports and reports private and out of the
repository, and never print credentials, Vault values or request headers.

## Daily import of EventiMolise

`import-external-events` proposes each event of the source once, as a pending
submission. A cron job calls it every day. The job is managed by the operator:
no migration creates it, so a new database has none. The function answers only
to requests with the secret `x-import-secret`, and `EXTERNAL_EVENTS_IMPORTER_USER_ID`
names the account that owns the submissions.

The job runs at 22:00 and 23:00 UTC, to cover daylight saving time. With
`mode = scheduled` the function works only in the run that falls between 00:00
and 00:59 in Rome, and skips the other. Production allows up to five new
submissions per run. Known events do not count toward this limit. A missed
run or a reached limit can leave events for a later run if the source still
lists them.

**Activate or update.** Run it as the privileged database role that schedules
jobs. A job with the same name replaces the one of the same role, and the guard
refuses a second one that belongs to another role:

```sql
-- daily import: activate
begin;

do $$
begin
  if exists (
    select 1 from cron.job
    where jobname = 'import-external-events-eventimolise-provenance'
      and username <> current_user
  ) then
    raise exception 'Use the role that already schedules the daily import';
  end if;
end;
$$;

select cron.schedule_in_database(
  'import-external-events-eventimolise-provenance',
  '0 22,23 * * *',
  $import_command$
    select net.http_post(
      url := (
        select decrypted_secret from vault.decrypted_secrets
        where name = 'import_external_events_function_url'
        limit 1
      ),
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-import-secret', (
          select decrypted_secret from vault.decrypted_secrets
          where name = 'import_external_events_cron_secret'
          limit 1
        )
      ),
      body := jsonb_build_object(
        'source', 'eventimolise',
        'dry_run', false,
        'limit', 5,
        'mode', 'scheduled'
      ),
      timeout_milliseconds := 120000
    ) as request_id;
  $import_command$,
  'postgres',
  null,
  true
);

commit;
```

**Check.** Expect exactly one active job with the schedule `0 22,23 * * *`
and `limit_is_five` true. The query checks the job without printing its command:

```sql
-- daily import: check
select jobid, jobname, schedule, active,
  command ~ '''limit''[[:space:]]*,[[:space:]]*5([^0-9]|$)' as limit_is_five
from cron.job
where jobname like 'import-external-events-%';
```

**Stop.** It can be repeated. It also removes the job of before October 2026,
which only an old backup can bring back. Requests already sent still run, for at
most 400 seconds:

```sql
-- daily import: stop
select cron.unschedule(jobid)
from cron.job
where jobname in (
  'import-external-events-eventimolise',
  'import-external-events-eventimolise-provenance'
);
```

## Release of the import that proposes once

These are the steps for `20261231100000_propose_external_events_once.sql` in
production. It **removes columns, and production has no managed backup and no
point-in-time recovery**: after it, the export of step 3 is the only copy of their
values. The migration checks that export by itself, and stops without it.

**Production release completed on 1 January 2027.** The owner verified the
Admin list, the origin of an imported submission and Save on the updated app.
The migration preserved 331 source records, 22 linked records, 358 submissions
and 313 imported submissions. The manual import checked 11 events. It and the
first scheduled import at midnight in Rome on 2 January both returned HTTP 200
with zero insertions and zero errors. All four counts stayed the same.
Keep the export private until the change is archived. For an older restored
database, follow the [recovery runbook](historical_image_replacement_runbook.md).

**Before the merge**, the owner checks that the Supabase GitHub integration does
not deploy `main` to production: it would not follow this order. The migration
would stop, but the functions could be deployed without it.

The steps need Bash, `jq`, the Supabase CLI 3.8.0 with a login, and a checkout of
`main` that contains the migration. Every command takes its target from
`release_project_ref` and from nothing else. Check that the name next to that
reference is the one of production:

```bash
# release: target
umask 077
release_project_ref='' # the reference of the production project
release_dir=''         # a new private folder outside the repository, for each attempt
mkdir "${release_dir:?}"
supabase projects list
```

1. **Install the app first**, in a build that contains this change. It works with
   the old server too. The app of before cannot use the new server for all it
   offers, because the new server refuses the removed operations.

2. **Choose the time and stop the writers.** Stay outside 22:00-23:59 UTC, when
   the daily import runs. From now to the end of step 5 nobody uses the Admin or
   imports by hand. An import that was already sent can still write for 400
   seconds: wait for them before step 3. From step 4 to the end of step 5 the Admin
   and the importer fail. Contributors and readers notice nothing, because their
   functions use none of these objects.

3. **Export the columns that go away**, with the ID of their row and nothing else
   of the submissions. One query reads both tables and the counts, so they are of
   the same moment:

   ```bash
   # release: export
   release_sql() {
     supabase db query --agent no -o json --remote="${release_project_ref:?}" "$@"
   }
   release_counts='select
     (select count(*)::int from public.external_event_records) as records,
     (select count(*)::int from public.external_event_records where event_id is not null) as linked_records,
     (select count(*)::int from public.content_submissions) as submissions,
     (select count(*)::int from public.content_submissions where external_event_record_id is not null) as imported_submissions'
   release_export() (
     set -euo pipefail
     cd "${release_dir:?}"
     test ! -e export.json # an earlier attempt: use a new folder
     result="$(release_sql --read-only "$release_counts, jsonb_build_object(
       'external_event_records', (
         select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from (
           select id, normalized, normalization_version, moderation_hash,
             proposed_normalized, proposed_normalization_version, proposed_hash,
             metadata, metadata_version, ignored_at
           from public.external_event_records
         ) as r
       ),
       'content_submissions', (
         select coalesce(jsonb_agg(to_jsonb(s) order by s.id), '[]') from (
           select id, external_normalized, external_normalization_version,
             external_moderation_hash, target_event_id
           from public.content_submissions
           where num_nonnulls(external_normalized, external_normalization_version,
             external_moderation_hash, target_event_id) > 0
         ) as s
       )
     )::text as export")"
     jq -j '.[0].export' <<< "$result" > export.json
     jq '.[0] | del(.export)' <<< "$result" | tee counts.json
     jq -e --slurpfile counts counts.json '
       (.external_event_records | length) == $counts[0].records and
       (.content_submissions | length) == $counts[0].imported_submissions' export.json
     sha256sum export.json | tee export.sha256
   )
   release_export
   ```

   Go on only if it prints the four counts, `true` and the checksum. Open
   the file and read a few rows: `jq . "$release_dir/export.json" | less`. Then keep a second
   copy of the folder, encrypted. The owner deletes the export when the change
   `simplify-admin-moderation` is archived.

4. **Apply the migration.** First leave the receipt, which is the checksum of the
   saved file, in the database. Then list what would be applied, and go on only if
   it is this migration alone. Before a change the CLI names its target and asks:

   ```bash
   # release: receipt
   (cd "${release_dir:?}" && sha256sum --check export.sha256) &&
     supabase db query --remote="${release_project_ref:?}" \
       "comment on column public.external_event_records.normalized
         is 'export $(cut -c 1-64 "$release_dir/export.sha256")'" &&
     supabase db push --remote="${release_project_ref:?}" --skip-vault --dry-run
   ```

   ```bash
   # release: migrate
   supabase db push --remote="${release_project_ref:?}" --skip-vault
   ```

   With both tables locked, the migration makes the export again and compares its
   checksum with the receipt. It stops, and changes nothing, with one of these
   messages. Then nothing has to be deployed: the old functions go on working, and
   the cause must be understood before trying again.

   | Message | Meaning |
   | --- | --- |
   | `an external event record is ignored` | A source was ignored, and no function would remember it |
   | `a submission has a link target` | A submission was linked to an existing event |
   | `an external event record has two submissions` | The new unique index would refuse one of them |
   | `a pending submission has a linked record` | It proposed a change to a published event, and could not be published |
   | `no export of the values as they are now` | This database has no receipt, the saved file is not complete, or something wrote after the export. Find the writer, then repeat from step 2 with a new folder |

   Count again: **the four numbers must be the same** as in `counts.json`. Only
   `submissions` can have grown, if a contributor sent one in the meantime. If
   anything else differs, go on with step 5, because the old functions no longer
   work, and find out why before the next import.

   ```bash
   # release: count
   release_sql --read-only "$release_counts"
   ```

5. **Deploy both functions at once**, and no other:

   ```bash
   supabase functions deploy admin-content-submissions import-external-events --remote="${release_project_ref:?}"
   ```

6. **Check in the app**: the list of submissions opens; an imported one opens and
   shows its origin; Save works without editing or publishing it. Then import
   by hand with the smallest limit. The secret is typed, not written:

   ```bash
   (
   set -e
   read -rsp 'Import secret: ' import_secret; echo
   curl --silent --show-error --fail --max-time 400 \
     --header 'Content-Type: application/json' \
     --header @<(printf 'x-import-secret: %s' "$import_secret") \
     --data '{"source":"eventimolise","dry_run":false,"limit":1}' \
     "https://${release_project_ref:?}.supabase.co/functions/v1/import-external-events" \
     > "$release_dir/manual-import.json"
   )
   ```

   In the report `errors` must have no `ingest_event`, and `inserted` is 0, or 1 if
   the source has an event that was never seen. In `release: count`, `records` and
   `imported_submissions` must grow by exactly `inserted`.

7. **After the next daily import**, run `daily import: check` and `release: count`.
   In a new shell, first set `release_project_ref` again and repeat the definitions
   of `release_sql` and `release_counts` from step 3.
   Compare `records` and `imported_submissions` with the counts **after the manual
   import**. Each increase must equal `inserted`, including zero. Within six
   hours of the run, replace the example date below with the date of the first
   midnight in Rome after the release. Require exactly one report, with HTTP 200,
   the configured limit of 5, `errors` 0 and `ingest_errors` 0. `errors` counts
   every stage, for example a failed image; `ingest_errors` only the events that
   were not imported. The report keeps at most 50 errors, so 0 means none, but 50
   can mean more.

   Anything else needs investigation before the release is accepted: no report or
   more than one, a query that fails because a report is not valid JSON, an empty
   value in a column, or a number of errors other than 0.

   ```sql
   -- release: last report
   with run as (
     select timestamp '2027-01-02 00:00:00' at time zone 'Europe/Rome' as midnight
   )
   select created, status_code, content::jsonb ->> 'limit' as requested_limit,
     content::jsonb ->> 'inserted' as inserted,
     jsonb_array_length(content::jsonb -> 'errors') as errors,
     (select count(*) from jsonb_array_elements(content::jsonb -> 'errors') as e
       where e ->> 'stage' = 'ingest_event') as ingest_errors
   from net._http_response
   cross join run
   where created >= midnight and created < midnight + interval '1 hour'
     and content like '%eventimolise%'
     and content::jsonb ->> 'source' = 'eventimolise'
     and content::jsonb ->> 'mode' = 'scheduled'
     and content::jsonb ->> 'dry_run' = 'false'
   order by created;
   ```

**Going back.** Before step 4, install the earlier app: nothing else changed.
After step 4, correct forward. The old functions need columns that no longer
exist, so going back to them takes a new migration that adds the columns and
fills them from the export. Never deploy the old functions alone.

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
