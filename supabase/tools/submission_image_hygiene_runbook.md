# Submission image hygiene runbook

Release and operation of the
[`submission-image-hygiene`](../../openspec/changes/submission-image-hygiene/tasks.md)
change (tasks 5.1 to 5.3). Every step here changes production and needs its own
explicit go-ahead. Run the steps in order; when one fails, stop there.

Never commit or paste in a PR image URLs, submission identities, image files,
the audit report, the repair checklist or a secret. Evidence recorded in a PR is
counts, times and outcomes only.

## 1. Release copies and stripping (task 5.1)

1. Suspend the importer's cron, so that no old importer attaches an unstripped
   image after the audit below. Check that `active` is false.

   ```sql
   select cron.alter_job(jobid, active := false)
   from cron.job
   where jobname = 'import-external-events-eventimolise-provenance';
   ```

2. Wait at least 400 seconds, the longest that an Edge Function runs.
3. Apply only `20261227100000_add_submission_image_copies.sql`.
   `supabase db push` applies every pending migration, so the second one must
   not be in the checkout it runs from. Do not go on with both applied: the
   deployed functions still store uploads and every submission with photos would
   fail.
4. In the Cloudinary content preset, set the incoming transformation to
   `fl_force_strip,f_webp` and the allowed formats to `jpg,png,webp,heic,gif`.
5. Together, deploy `prepare-cloudinary-upload`, `submit-content`,
   `admin-content-submissions` and `import-external-events`, and release the
   Admin app of the same version. `submit-content` and
   `admin-content-submissions` now also read `CLOUDINARY_CLOUD_NAME`,
   `CLOUDINARY_API_KEY` and `CLOUDINARY_API_SECRET`, already set for the other
   two. An older Admin app refuses the copies that the new functions return.
6. Resume the importer's cron: the statement of step 1 with `active := true`.
7. Apply `20261227110000_refuse_upload_image_references.sql`.
8. Audit the Cloudinary images of every pending submission. Until this step and
   the next are finished, **promote no import from before the rollout**. Export
   the URLs to a private file outside the repository:

   ```sql
   select asset.url
   from public.submissions_assets as asset
   join public.content_submissions as submission
     on submission.id = asset.content_submission_id
   where submission.status = 'pending'
     and asset.url like 'https://res.cloudinary.com/%';
   ```

   ```sh
   deno run --allow-read --allow-write --allow-net=res.cloudinary.com --allow-run=exiftool \
     supabase/tools/audit_image_metadata.ts <private-urls.csv> <private-report.json>
   ```

9. Repair each photo that is not clean, and each one whose promotion is refused
   with `asset_not_sanitized`:
   - normally, add the photo again in the Admin app, check that the new one is
     on the submission, and only then delete the old one;
   - at the five-photo limit, first save the original file and open an entry in
     a private checklist outside the repository (submission, original asset,
     where the file is saved). Then delete, add and check. Close the entry only
     when the new photo is on that submission.

   After an interruption, reconcile the open entries before anything else. Never
   promote a submission with an open entry: promotion accepts a submission
   without photos and nothing else reports the missing one. Then repeat the
   export and the audit. The step is finished when the audit is clean and no
   entry is open.
10. Check, and record in the PR, that:
    - a new Public submission stores a copy under `submissions/`, clean for the
      audit tool, and sending the same payload again is a replay;
    - an Admin association returns a copy, and its replay returns the same one;
    - promoting a pending submission that still has an upload
      (`content_submissions/`) is refused with `asset_not_sanitized`;
    - an upload signed before step 5 and used after it ends as a clean copy.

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

4. Read the run. In a dry run the images it would destroy count as undestroyed.

   ```sql
   select * from public.submission_image_cleanup_runs order by id desc limit 5;
   ```

5. Record in the PR the counts per prefix, `listing_ms / listing_pages` from the
   function's summary log, and that the destroyed counts are zero and the images
   are still in the Cloudinary console. The listing has 60 seconds: if 100 pages
   at the measured time do not fit, lower `MAX_LISTING_PAGES` and repeat.
6. Compare the candidates with what is expected before going on. An unexpectedly
   high count is a reason to stop.

## 3. Enable destruction (task 5.3)

Only after a satisfactory dry run and an explicit authorization. **The first
destructive run makes the release forward-only**, see Rollback.

1. Send the request of section 2 once with `'dry_run', false`. Check that the
   run is complete, and record its counts in the PR.
2. Schedule the daily run, with that same request as its command:

   ```sql
   select cron.schedule(
     'cleanup-submission-images',
     '20 3 * * *',
     $cleanup_command$
       -- the net.http_post statement of section 2, with 'dry_run', false
     $cleanup_command$
   );
   ```

3. Check the next day that a complete run was recorded.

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
  a run that was interrupted. Then send the destructive request by hand until a
  complete run leaves nothing undestroyed. Repeated and overlapping runs are
  safe.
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
