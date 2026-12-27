# Submission image hygiene runbook

Release and operation of the
[`submission-image-hygiene`](../../openspec/changes/submission-image-hygiene/tasks.md)
change (tasks 5.1 to 5.3). Every step here changes production and needs its own
explicit go-ahead. Run the steps in order; when one fails, stop there. Record
the outcome and the time of each step privately as you finish it.

Never commit or paste in a PR image URLs, submission identities, image files,
the audit report, the repair checklist or a secret. Evidence recorded in a PR is
counts, times and outcomes only.

The shell commands run in one `bash` session from the repository root. Set
`evidence` to a private folder outside the repository that lasts until section 3
is finished, at least 48 hours: `/tmp` can lose it. In a new session, set the
variables and define the functions again.

```sh
mkdir -p "${evidence:?set a private folder outside the repository}" && chmod 700 "$evidence"
for tool in curl deno exiftool jq sha256sum supabase uuidgen; do
  command -v "$tool" > /dev/null || echo "missing: $tool"
done
```

**If the rollout is interrupted**, the hold of step 1.1 stays in force. Read
where it stands, reconcile the open entries of the repair checklist, and go on
from the first step without evidence:

```sql
select
  (
    select array_agg(version order by version)
    from supabase_migrations.schema_migrations
    where version >= '20261227100000'
  ) as image_migrations,
  (
    select active from cron.job
    where jobname = 'import-external-events-eventimolise-provenance'
  ) as importer_active,
  exists (
    select 1 from cron.job where jobname = 'cleanup-submission-images'
  ) as cleanup_scheduled;
```

`supabase functions list` shows when each function was deployed.

- With no migration the old functions work, and with only the first one the old
  and the new ones both do, for as long as needed. Do not resume the importer
  before its new version is deployed. If the site cannot wait, resume the old
  one, and start again from step 1.1: what it imports meanwhile is from before
  the rollout.
- With both migrations, the old functions fail on photos: finish the deploy.
- If `late` was not uploaded before its time, do not sign it again after step
  1.7: follow the end of step 1.8.
- Waits and the check of step 1.11 can be repeated at any time; a later time
  only makes them stricter.

## 1. Release copies and stripping (task 5.1)

1. **Start the moderation hold.** From now until this section is finished,
   promote no import from before the rollout. Open the hold as an entry of the
   private checklist, outside the repository, so that an interruption cannot
   lose it.
2. Suspend the importer's cron, so that no old importer attaches an unstripped
   image after the audit below. Check that `active` is false.

   ```sql
   select cron.alter_job(jobid, active := false)
   from cron.job
   where jobname = 'import-external-events-eventimolise-provenance';
   ```

   Then wait at least 400 seconds, the longest that an Edge Function runs.
3. Apply only `20261227100000_add_submission_image_copies.sql`.
   `supabase db push` applies every pending migration, so push from a folder
   without the second one, and it targets the local database unless `--remote`
   names another. Do not go on with both applied: the deployed functions still
   store uploads and every submission with photos would fail.

   ```sh
   stage="$(mktemp -d)" &&
     mkdir -p "$stage/supabase/migrations" &&
     cp supabase/config.toml "$stage/supabase/" &&
     cp supabase/migrations/*.sql "$stage/supabase/migrations/" &&
     rm "$stage/supabase/migrations/20261227110000_refuse_upload_image_references.sql" &&
     supabase db push --dry-run --skip-vault \
       --remote="${release_project_ref:?set the authorized project reference}" --workdir "$stage"
   ```

   Only when it lists the first migration and nothing else:

   ```sh
   supabase db push --skip-vault --remote="${release_project_ref:?}" --workdir "${stage:?}"
   ```

4. **Reference preflight**, read-only. It lists the rows whose URL seems to name
   an upload or a copy in a form that the database cannot resolve.

   ```sql
   -- reference preflight
   select 'submissions_assets' as source, asset.id
   from public.submissions_assets as asset
   where public.is_ambiguous_managed_image_url(asset.url)
   union all
   select 'media', media.id
   from public.media
   where public.is_ambiguous_managed_image_url(media.url);
   ```

   It must return no row before section 2. Until then the cleanup destroys
   nothing: its reference check fails, and each run is incomplete. For a pending
   submission, replace the photo as in step 13. For any other row stop: it needs
   its own reviewed change. Never delete or edit a row only to pass.
5. Prepare the synthetic evidence **with the functions still deployed**, whose
   signing contract cannot be obtained later. `USER_ACCESS_TOKEN` belongs to a
   test user and `TEST_CITY` is an existing city.

   ```sh
   # synthetic photos
   functions="${SUPABASE_URL:?}/functions/v1"
   headers=(-H "apikey: ${SUPABASE_PUBLISHABLE_KEY:?}"
     -H "Authorization: Bearer ${USER_ACCESS_TOKEN:?}" -H 'Content-Type: application/json')
   prepare() { # a new photo with personal metadata, and its signature
     local hash
     rm -f "${evidence:?}/$1".* &&
       exiftool -q -Comment="$(uuidgen)" -o "$evidence/$1.jpg" \
         supabase/tools/fixtures/image_metadata/jpeg_small.jpg &&
       hash="$(sha256sum "$evidence/$1.jpg")" &&
       curl -fsS "${headers[@]}" "$functions/prepare-cloudinary-upload" \
         -d "{\"content_sha256\":\"${hash%% *}\"}" > "$evidence/$1.prepared.json" &&
       jq -er 'select(.outcome == "authorized") |
         .outcome, (.fields.timestamp | tonumber + 3300 | todate)' "$evidence/$1.prepared.json"
   }
   upload() {
     local fields=() key value
     while IFS=$'\t' read -r key value; do fields+=(--form-string "$key=$value"); done \
       < <(jq -r '.fields | to_entries[] | [.key, .value] | @tsv' "${evidence:?}/$1.prepared.json")
     curl -fsS "${fields[@]}" -F "file=@$evidence/$1.jpg" \
       "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME:?}/image/upload" \
       > "$evidence/$1.uploaded.json"
   }
   submit() { # the same name again is a replay
     [ -s "${evidence:?}/$1.id" ] || uuidgen | tr A-F a-f > "$evidence/$1.id"
     jq -e --arg id "$(cat "$evidence/$1.id")" --arg city "${TEST_CITY:?}" '{
       client_submission_id: $id, city: $city, name: "Prova igiene immagini",
       latitude: 41.56, longitude: 14.66,
       assets: [{url: .secure_url, width, height}]
     }' "$evidence/$1.uploaded.json" > "$evidence/$1.request.json" &&
       curl -fsS "${headers[@]}" "$functions/submit-content" -d "@$evidence/$1.request.json"
   }
   ```

   ```sh
   prepare staged && upload staged && submit staged && prepare late
   ```

   - `staged` becomes a pending submission that references an upload.
   - `late` is only signed: do not upload it yet. Cloudinary accepts a signature
     for one hour. `prepare` prints `authorized` and the time, 55 minutes later,
     by which `late` must be uploaded in step 8. If that time passes before step
     7, run `prepare late` again.
6. In the Cloudinary content preset, set the incoming transformation to
   `fl_force_strip,f_webp` and the allowed formats to `jpg,png,webp,heic,gif`.
7. Together, deploy `prepare-cloudinary-upload`, `submit-content`,
   `admin-content-submissions` and `import-external-events`, and release the
   Admin app of the same version. `submit-content` and
   `admin-content-submissions` now also read `CLOUDINARY_CLOUD_NAME`,
   `CLOUDINARY_API_KEY` and `CLOUDINARY_API_SECRET`, already set for the other
   two. An older Admin app refuses the copies that the new functions return.
   Record the time at which the last function was deployed.
8. **Check an upload signed before the rollout and made after it.** Within the
   time of step 5:

   ```sh
   # late upload
   jq -e '(.fields.transformation // "") | contains("fl_force_strip") | not' \
     "${evidence:?}/late.prepared.json" && upload late && submit late && submit late
   ```

   The first command answers `true` for a signature of the old contract. The
   `created_at` of `late.uploaded.json` must be later than the time of step 7.
   Check that the new submission stores a copy under `submissions/`, clean for
   the `audit` command of step 12 on a list with that URL alone, and that the
   second answer is a replay with the same identifier. The upload itself now has
   no reference, so it is the sample of section 3.

   **If `late` was not uploaded in time, or was uploaded before step 7 ended,
   this check is not verified**, and nothing replaces it. A signature made now
   follows the new contract, and the old functions are not deployed again to
   obtain another. `staged` is not equivalent: it was uploaded before the
   rollout, so it can only show that a historical upload is copied clean.
   - Record `old signature: not verified`.
   - Check the copy and the replay with a new photo, whose upload becomes the
     sample of section 3: `prepare fresh && upload fresh && submit fresh && submit fresh`.
   - Go on with the next steps, which do not depend on it. Task 5.1 stays open
     and section 2 does not start, until a reviewed change to that task either
     accepts the missing evidence with its reason or defines another test. The
     operator does not decide it alone during the rollout.
9. Check that promotion refuses an upload, **while `staged` still references
   one**. The transaction is rolled back, and without a category a missing
   refusal would answer `category_required` instead of publishing.

   ```sql
   begin;
   select outcome from public.promote_content_submission(
     <staged submission id>, 'place', '<moderator user id>'
   );
   rollback;
   ```

   The outcome must be `asset_not_sanitized`. Check the same refusal in the
   Admin app, and only then reject that synthetic submission.
10. Resume the importer's cron: the statement of step 2 with `active := true`.
11. **End the old write contract.** At least 400 seconds after the time of step
    7, so that no invocation of the old functions is left, apply
    `20261227110000_refuse_upload_image_references.sql`:
    `supabase db push --skip-vault --remote="${release_project_ref:?}"` from the
    checkout, after the same with `--dry-run` lists only this migration. A
    transaction that was already running can still store an upload, so read
    `select clock_timestamp()` after the migration and check that none is left:

    ```sql
    -- old transactions
    select
      pg_has_role(current_user, 'pg_read_all_stats', 'usage') as sees_every_session,
      (select count(*) from pg_prepared_xacts) as prepared,
      count(*) filter (
        where xact_start <= '<time after the migration>'::timestamptz
      ) as still_running
    from pg_stat_activity
    where pid <> pg_backend_pid();
    ```

    Repeat it until `sees_every_session` is true and both counts are zero. A
    statement of a request ends within the 8 seconds of its `statement_timeout`;
    if something stays, find out what it is and do not go on. Record the result:
    section 3 needs it.
12. Audit the images of every pending submission, whatever their host or URL
    form: a filter here could leave one out. Set `expected` to the count, and save
    the export as `pending-urls.csv` in the `evidence` folder.

    ```sql
    -- audit population
    select count(distinct asset.url) as expected
    from public.submissions_assets as asset
    join public.content_submissions as submission
      on submission.id = asset.content_submission_id
    where submission.status = 'pending';
    ```

    ```sql
    -- audit export
    select distinct asset.url
    from public.submissions_assets as asset
    join public.content_submissions as submission
      on submission.id = asset.content_submission_id
    where submission.status = 'pending';
    ```

    ```sh
    # audit gate
    audit() { # <private list of URLs> <private report> <expected>
      deno run --allow-read --allow-write --allow-net=res.cloudinary.com --allow-run=exiftool \
        supabase/tools/audit_image_metadata.ts "${1:?}" "${2:?}" | tee /dev/stderr |
        jq -e --argjson expected "${3:?}" \
          '$expected > 0 and .total == $expected and (.verified or .in_scope == 0)'
    }
    ```

    ```sh
    audit "$evidence/pending-urls.csv" "$evidence/pending-report.json" "${expected:?}"
    ```

    The audit is accepted only when the last line is `true`. The tool counts
    every URL in one status, and `total` is their sum:
    - `clean` is a Cloudinary image whose stored original was inspected.
      `personal`, `unavailable`, `unverified` and `error` block the audit. So
      does a Cloudinary URL whose original cannot be told for certain, which is
      `unverified`, and an invalid URL.
    - `out_of_scope` is an image hotlinked from another site, which this change
      does not cover. It is never downloaded and never counted as clean. The
      private report lists each one: check that its host is really another site.

    The tool cannot know that the list is short: the dashboard's SQL editor, for
    one, limits the rows of a result. With another `total`, repeat count, export
    and audit.

    When every image is out of scope, `in_scope` is zero, `verified` is false
    and the gate still answers `true`: record that no image was in scope, not
    that the audit was clean. With `expected` at zero there is nothing to audit:
    check that the export is empty too, record `expected 0`, and do not run the
    tool. An empty export with any other `expected` is a failed export.
13. Repair each photo that blocks the audit, and each one whose promotion is
    refused with `asset_not_sanitized`:
    - normally, add the photo again in the Admin app, check that the new one is
      on the submission, and only then delete the old one;
    - at the five-photo limit, first save the original file and open an entry in
      the private checklist (submission, original asset, where the file is
      saved). Then delete, add and check. Close the entry only when the new
      photo is on that submission.

    After an interruption, reconcile the open entries before anything else.
    Never promote a submission with an open entry: promotion accepts a
    submission without photos and nothing else reports the missing one. Then
    repeat all of step 12.
14. Check that an Admin association returns a copy, and that its replay returns
    the same one. Then reject the synthetic submissions still pending.
15. **Finish the section.** Only when the last audit is accepted, the preflight
    of step 4 returns no row and no repair entry is open, lift the hold of
    step 1. The section is complete only if step 8 is verified too, or its
    missing evidence was settled by a reviewed change. Record in the PR the outcomes of steps 4, 8, 9, 11, 12 and 14.

## 2. Dry run (task 5.2)

Only after section 1 is complete.

1. Generate a new random secret, different from the importer's. Set it as the
   function secret `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET` and as the Vault
   secret `cleanup_submission_images_cron_secret`. Set the function's URL as the
   Vault secret `cleanup_submission_images_function_url`.
2. Deploy `cleanup-submission-images`, with JWT verification off as in
   `config.toml`.
3. Run it dry. A request without `"dry_run": false` never destroys.

   ```sql
   -- dry run
   select net.http_post(
     url := (
       select decrypted_secret from vault.decrypted_secrets
       where name = 'cleanup_submission_images_function_url'
     ),
     headers := jsonb_build_object(
       'Content-Type', 'application/json',
       'x-cleanup-secret', (
         select decrypted_secret from vault.decrypted_secrets
         where name = 'cleanup_submission_images_cron_secret'
       )
     ),
     body := jsonb_build_object('dry_run', true),
     timeout_milliseconds := 150000
   ) as request_id;
   ```

4. Read the run. A complete run proves only that both prefixes were listed and
   every reference was checked, so `result` tells the cases apart. Images that
   no longer existed count as destroyed, and in a dry run the candidates count
   as undestroyed.

   ```sql
   -- run result
   select *,
     case
       when ended_at is null or not complete then 'incomplete scan'
       when candidates = 0 then 'complete scan, no eligible image'
       when dry_run then 'complete scan, eligible images found'
       when destroyed < candidates then 'complete scan, images left undestroyed'
       else 'complete scan, no eligible image left: confirm the sample'
     end as result
   from (
     select *,
       uploads_destroyed + copies_destroyed as destroyed,
       uploads_destroyed + copies_destroyed
         + uploads_undestroyed + copies_undestroyed as candidates
     from public.submission_image_cleanup_runs
   ) as run
   order by id desc
   limit 5;
   ```

   After an incomplete scan, read the function's log. `reference_check` can be
   an ambiguous reference: repeat the preflight of step 1.4.
5. Record in the PR the counts per prefix, `listing_ms / listing_pages` from the
   function's summary log, and that the destroyed counts are zero and the images
   are still in the Cloudinary console. The listing has 60 seconds: if 100 pages
   at the measured time do not fit, lower `MAX_LISTING_PAGES` and repeat.
6. Compare the candidates with what is expected before going on. An unexpectedly
   high count is a reason to stop.

## 3. Enable destruction (task 5.3)

Only after a satisfactory dry run and an explicit authorization. **The first
destructive run makes the release forward-only**, see Rollback. It is also the
only proof that destruction works, so do not send it without an image to prove
it on.

1. Take the sample: the upload `late` of step 1.8 (or `fresh`), once it is older
   than 48 hours. Its `public_id` and `created_at` are in its `.uploaded.json`.
   Check that it is eligible:

   ```sql
   -- sample eligibility
   select public_id from public.unreferenced_submission_images(
     '[{"public_id": "<sample public_id>", "created_at": "<its created_at>"}]'
   );
   ```

   **Without an eligible sample, wait.** If it is missing, run
   `prepare fresh && upload fresh && submit fresh` and start again from the dry
   run after 48 hours. Never lower a
   grace period, change a `created_at` or delete a reference to obtain one. Task
   5.3 stays open and nothing is scheduled meanwhile.
2. Repeat, on the same day as the destructive run, the preflight of step 1.4 (no
   row) and a dry run (complete, with the sample among its candidates). Check
   that step 1.11 is recorded; if it is not, do it now with the current time.
3. Check that the sample exists, and put its CDN copies in place.

   ```sh
   # sample checks
   sample=late # or fresh
   SAMPLE_SECURE_URL="$(jq -er .secure_url "${evidence:?}/$sample.uploaded.json")"
   sample_urls() { # its three delivery forms: versioned, unversioned, transformed
     local form='^(https://res\.cloudinary\.com/[^/]+/image/upload/)v[0-9]+/(content_submissions/[0-9a-f]{64}\.[a-z]+)$'
     [[ "${SAMPLE_SECURE_URL:?}" =~ $form ]] &&
       printf '%s\n' "$SAMPLE_SECURE_URL" "${BASH_REMATCH[1]}${BASH_REMATCH[2]}" \
         "${BASH_REMATCH[1]}w_400/${BASH_REMATCH[2]}"
   }
   http_status() { curl -sS -o /dev/null -w '%{http_code}' "$@"; }
   sample_in_cloudinary() { # the HTTP status of the Admin API
     local id="${SAMPLE_SECURE_URL##*/}"
     http_status -u "${CLOUDINARY_API_KEY:?}:${CLOUDINARY_API_SECRET:?}" \
       "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME:?}/resources/image/upload/content_submissions/${id%.*}"
   }
   sample_present() {
     local url
     sample_urls > "${evidence:?}/sample-urls.txt" || return
     [ "$(sample_in_cloudinary)" = 200 ] || return
     while read -r url; do
       [ "$(http_status "$url")" = 200 ] || return
     done < "$evidence/sample-urls.txt"
     echo present
   }
   sample_gone() {
     sample_urls > "${evidence:?}/sample-urls.txt" || return
     [ "$(sample_in_cloudinary)" = 404 ] || return
     deno run --allow-read --allow-write --allow-net=res.cloudinary.com \
       supabase/tools/audit_image_metadata.ts --retired \
       "$evidence/sample-urls.txt" "$evidence/sample-report.json" | tee /dev/stderr |
       jq -e '.total == 3 and .verified' > /dev/null && echo gone
   }
   ```

   Run `sample_present`. Go on only when it prints `present`: the Admin API and
   all three delivery forms answered 200. Record the time.
4. Send the request of section 2 once with `'dry_run', false`, and read its
   result with the query of step 2.4.
5. Confirm the destruction. All of this is needed:
   - the run is complete, with at least one destroyed image and none
     undestroyed. The count alone proves nothing about the sample: it includes
     images that Cloudinary did not find;
   - `sample_gone` prints `gone`: the Admin API answers 404, and so do the three
     delivery forms (`total` 3 and `verified` true). A redirect, an error or a
     form still served is not a removal. The sample existed just before and
     nothing else destroys images, so this run removed it. The CDN took about 15
     seconds in task 1.7: repeat for a few minutes at most.

   Otherwise the activation is **not verified**: schedule nothing, find the
   cause and send the request again. If the sample is gone without this
   evidence, take a new one as in step 1. The release is forward-only already.
6. Record in the PR the counts, and that the sample was confirmed as removed and
   no longer delivered. Do not record its name.
7. Only after step 5 is confirmed, schedule the daily run. Running this again updates the same job.

   ```sql
   select cron.schedule(
     'cleanup-submission-images',
     '20 3 * * *',
     $cleanup_command$
       select net.http_post(
         url := (
           select decrypted_secret from vault.decrypted_secrets
           where name = 'cleanup_submission_images_function_url'
         ),
         headers := jsonb_build_object(
           'Content-Type', 'application/json',
           'x-cleanup-secret', (
             select decrypted_secret from vault.decrypted_secrets
             where name = 'cleanup_submission_images_cron_secret'
           )
         ),
         body := jsonb_build_object('dry_run', false),
         timeout_milliseconds := 150000
       ) as request_id;
     $cleanup_command$
   );
   ```

8. Check the next day that a complete run was recorded. Then a day without
   eligible images is normal: `complete scan, no eligible image`.

## Status check, at least weekly

It reads the run table, so it also finds a job that no longer runs. Dry runs do
not count.

```sql
with runs as (
  select *, uploads_undestroyed + copies_undestroyed as undestroyed
  from public.submission_image_cleanup_runs
  where not dry_run
)
select
  not exists (
    select 1 from runs
    where complete and started_at > now() - interval '3 days'
  ) as no_complete_run_in_three_days,
  (
    select count(*) = 2 and bool_and(undestroyed > 0)
    from (select undestroyed from runs where complete order by id desc limit 2) as latest
  ) as undestroyed_in_two_complete_runs,
  coalesce((
    select (uploads_listed + copies_listed) * 2 > listing_capacity
    from runs order by id desc limit 1
  ), false) as over_half_of_listing_cap;
```

Each `true` is an incident:

- **No complete run in three days**, or **undestroyed images in two consecutive
  complete runs:** find the cause in the function's log, the cron history
  (`cron.job_run_details`) and Cloudinary's status. A row without `ended_at` is
  a run that was interrupted; `reference_check` in the log can be a new
  ambiguous reference, found by the preflight of step 1.4. Then send the
  destructive request by hand until a complete run leaves nothing undestroyed.
  Repeated and overlapping runs are safe.
- **Over half of the listing cap:** plan the split of both prefixes by first
  hexadecimal digit, described in the design, before the cap is reached.

## Rollback

- **The cleanup** can be stopped at any time and leaves nothing to reconcile:

  ```sql
  select cron.unschedule(jobid)
  from cron.job
  where jobname = 'cleanup-submission-images';
  ```

- **Before the first destructive run**, the second migration can still be
  reverted, by a new migration that restores `add_submission_assets` as the
  first one defines it.
- **After it, never.** Do not accept uploads again, not even for a moment and
  not even with the cleanup stopped: a destroy already sent can still take
  effect and reach an image that a new row references. For the same reason, do
  not redeploy the functions from before this change. Fix a faulty copy step
  forward; until the fix, submissions with photos fail without losing data.
- Never restore an image with personal metadata.
