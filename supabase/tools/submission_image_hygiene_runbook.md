# Submission image hygiene runbook

Release and operation of the
[`submission-image-hygiene`](../../openspec/changes/submission-image-hygiene/tasks.md)
change (tasks 5.1 to 5.3). Every step here changes production and needs its own
explicit go-ahead. Run the steps in order; when one fails, stop there. Record
the outcome and the time of each step privately as you finish it.

Never commit or paste in a PR image URLs, submission identities, image files,
the audit report, the repair workspace or a secret. Evidence recorded in a PR is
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
where it stands, finish the open entries of the repair of step 1.13, and go on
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
- If the functions of step 1.7 were deployed before the correction of task 1.8,
  the repair stops with `asset_copy_unavailable` on some photos, and an animated
  GIF is imported with its metadata. Deploy the four functions of step 1.7 again
  from the corrected checkout, then go on. The preset, the migrations, the Admin
  app and the repair workspace do not change: the entry that failed is resumed
  with `--retry`. The audit repeated in step 1.13 covers what was imported in the
  meantime.
- If steps 1.1 to 1.11 are recorded and the audit of step 1.12 was rejected, go
  on from step 1.13. Nothing before it is repeated, as long as the query above
  shows both migrations and an active importer.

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
13. Repair each photo that blocks the audit with the
    [repair batch](#repair-of-the-photos-that-block-the-audit-step-113), and by
    hand each one that it cannot. The batch also takes the clean photos that
    still have an upload name, whose promotion is refused with
    `asset_not_sanitized`. It ends when `repair check` answers
    `"accepted": true` and all of step 12 was repeated and accepted after it.
    Never promote a submission with an open entry: promotion accepts a
    submission without photos and nothing else reports the missing one.
14. Check that an Admin association returns a copy, and that its replay returns
    the same one. Then reject the synthetic submissions still pending.
15. **Finish the section.** Only when the last audit is accepted, the preflight
    of step 4 returns no row, no repair entry is open or still to compare, and
    the usage conditions of every photo replaced or left out were reviewed, lift
    the hold of step 1. A submission with a photo that must not be published
    stays on hold. The section
    is complete only if step 8 is verified too, or its missing evidence was
    settled by a reviewed change. Record in the PR the outcomes of steps 4, 8,
    9, 11, 12, 13 and 14: of step 13, only the counts.

### Repair of the photos that block the audit (step 1.13)

`repair_submission_images.ts` replaces each photo with a sanitized copy through
the deployed Admin and upload functions, one at a time, as an Admin would. It
changes nothing without `--execute`. For each photo it downloads the stored
original into the private folder, uploads it, associates the copy, audits the
copy that was stored, and only then deletes the old photo.

When a submission already has five photos the old one has to go first. The tool
then deletes it only after three things: the original file is saved, the open
repair is recorded, and the server has just copied the same photo and refused it
only for the limit.

The tool can tell that a copy is clean, a WebP and of the right size, not that
it shows the right picture. A person compares each copy with its original, and
the final check is not accepted before.

**Exclusion.** From the plan to the last `repair check`:

- the hold of step 1 covers every submission with an open entry, imported or not;
- one person runs the batch, with one workspace, and nobody else edits photos or
  moderates pending submissions in the Admin app, whose open editors are closed
  first. No server lock covers an
  addition and a deletion together: if another session deleted the new photo in
  that instant, the tool would notice, but only after deleting the old one, and
  the photo would have to come back from the saved file;
- the importer stays active. It never touches the photos of a pending submission
  that has some. At worst it adds its own photo to a submission whose only photo
  is being replaced, and nothing is lost.

1. Define the commands. `evidence` must be an absolute path, `release_project_ref`
   is the project that every command is limited to, and `SUPABASE_PUBLISHABLE_KEY`
   and `CLOUDINARY_CLOUD_NAME` are those of step 5.

   ```sh
   # repair commands
   ! git -C "${evidence:?}" rev-parse 2> /dev/null || echo "choose a folder outside every repository"
   repair_workspace="${repair_workspace:-$evidence/repair}"
   mkdir -p "$repair_workspace" && chmod 700 "$repair_workspace"
   repair() { # a command, then its options
     TMPDIR="$repair_workspace" deno run --no-prompt \
       --allow-read="$evidence" --allow-write="$repair_workspace" --allow-run=exiftool \
       --allow-env=ADMIN_ACCESS_TOKEN,SUPABASE_PUBLISHABLE_KEY \
       --allow-net="res.cloudinary.com,api.cloudinary.com,${release_project_ref:?}.supabase.co" \
       supabase/tools/repair_submission_images.ts "${1:?}" "$repair_workspace" \
       --project "$release_project_ref" "${@:2}"
   }
   admin_login() { # asks for an Admin account, and prints neither password nor token
     local email password token
     read -rp 'Admin email: ' email && read -rsp 'Password: ' password && echo || return 1
     token="$(email="$email" password="$password" jq -n '{email: env.email, password: env.password}' |
       curl -fsS "https://${release_project_ref:?}.supabase.co/auth/v1/token?grant_type=password" \
         -H "apikey: ${SUPABASE_PUBLISHABLE_KEY:?}" -H 'Content-Type: application/json' -d @- |
       jq -er .access_token)" &&
       export ADMIN_ACCESS_TOKEN="$token" && echo "logged in"
   }
   open_entries() { # private: submission, photo, state, problem and what to compare
     jq -r '.body.entries[] |
       select(.state != "accepted" and .state != "removed" and .state != "rejected") |
       [.submission_id, .asset_id, .state, .problem, (.original.look_at // [] | join(" "))] |
       @tsv' "$repair_workspace/manifest.json" > "$evidence/open-entries.tsv"
   }
   ```

   The token stays in this shell and lasts about one hour. Never write it to a
   file. When you finish, `unset ADMIN_ACCESS_TOKEN`.
2. Export the photos of the pending submissions, one row for each association,
   and save the result with its header as `pending-associations.csv` in the
   `evidence` folder. Every row carries the total, so a shortened export is
   refused, and so is one older than an hour.

   ```sql
   -- association export
   select
     submission.id as submission_id,
     asset.id as asset_id,
     count(*) over () as associations,
     extract(epoch from statement_timestamp())::bigint as exported_at,
     asset.url
   from public.submissions_assets as asset
   join public.content_submissions as submission
     on submission.id = asset.content_submission_id
   where submission.status = 'pending'
   order by submission.id, asset.id;
   ```

3. Plan. It audits every photo again, so it needs no earlier report, and changes
   nothing outside the workspace.

   ```sh
   repair plan --cloud "${CLOUDINARY_CLOUD_NAME:?}" --export "$evidence/pending-associations.csv"
   ```

   Check in the answer that `project` is the right one, that
   `population.associations` is the number of rows of the export, and that
   `audit.by_status` is close to the rejected audit. A manifest of an earlier
   version of the tool is refused as `manifest_incompatible`: if nothing was
   executed with it, plan in another folder. `to_repair` counts the
   associations, their distinct URLs, the submissions, those at the five-photo
   limit and those whose photos will be in another order: a new photo goes
   last, and the app shows the first one as the cover. `blocked` counts what
   needs a repair by hand. `audit_incomplete` means that a photo could not be
   downloaded or read: plan again, and if it repeats look for `error` in the
   private report of step 1.12. `open_entries` writes the detail to
   `open-entries.tsv`.
4. Dry run. It reads the submissions as they are now and changes nothing.

   ```sh
   admin_login && repair run --limit 25
   ```

   `actions` says what would happen to each photo, if its submission does not
   change in the meantime:

   | `actions` | What the batch does |
   | --- | --- |
   | `add_then_delete` | Adds the copy, checks it, then deletes the old photo. |
   | `delete_then_add` | The submission has five photos. The old one goes first, and is missing until the copy arrives. |
   | `undetermined` | One of the five photos can be a copy whose answer was lost. If it is, the old photo goes last, otherwise first. |
   | `add_missing_photo` | The old photo is already gone: adds the copy, or finds it. |
   | `verify_then_delete`, `confirm` | The copy is there: checks what is left to check, and deletes the old photo if it is still there. |
   | `original_missing`, `unsupported_reference`, `submission_not_pending` | Nothing. The batch stops there with that reason. |

   A refusal, for example of the format, is known only during the run.
5. **Pilot**, only with the go-ahead of the owner on the plan. Choose from
   `open-entries.tsv` one submission below the limit and one at the limit, and
   repair one after the other:

   ```sh
   repair run --submission "${pilot_submission:?}" --limit 5 --execute
   ```

   `stopped` must be `null` and `completed` equal to `selected`. Then verify,
   for each pilot submission:
   - `repair check` answers `"inconsistent": 0` (`accepted` is still false,
     because other entries are open);
   - the comparison of step 6;
   - in the Admin app the submission has the same number of photos, still
     pending, with an acceptable cover.

   If anything is wrong, stop: do not start the next batch.
6. Go on, a few photos at a time, until `selected` is 0.

   ```sh
   repair run --limit 10 --execute
   ```

   **Compare after each batch.** `open_entries` lists as `done` the photos still
   to compare, `to_compare` in all. For each, open the files with that
   submission and photo in their name in `originals` and `copies`: they must show
   the same picture. The last column says what to look at with care. If one is
   wrong, contest it, and repair it by hand below:

   ```sh
   repair contest --submission "${submission:?}" --asset "${old_photo:?}"
   ```

   Then record that all the others are right. The number is the one of the pairs
   that you compared, and any other is refused:

   ```sh
   repair accept --count "${compared:?}"
   ```

   A pair accepted by mistake can still be contested. If more than one is wrong,
   stop the batches and find out why.

   To stop, wait for the end of a batch, or interrupt it: every change is
   recorded before the next one starts. To resume, run the same command. A photo
   that may be missing or double on its submission always goes first, and nothing
   already done is repeated. In a new shell repeat step 1 and `admin_login`.
   Never copy, edit or delete the workspace while an entry is open. If it is
   lost, stop: compare the Admin app with the last `open-entries.tsv` before you
   plan again.
7. The first failure ends a batch, with its reason in `stopped`:

   | `stopped` | What to do |
   | --- | --- |
   | `authentication_refused`, `credentials_missing` | `admin_login`, then the same command. |
   | `outcome_unknown`, `original_not_deleted`, `replacement_not_inspected` | The same command: it reads the real state before it goes on. After the third time, stop. |
   | `download_failed`, `upload_not_prepared`, `upload_refused`, `asset_unavailable`, `asset_copy_unavailable` | The entry waits and the others go on: try it again later with `--retry`. If its photo may already be missing, every batch starts with it instead, until it succeeds. |
   | `place_taken` | Someone added a photo. Agree with them which one goes, then the same command. |
   | `photo_not_new` | The server answered with a photo that was already there, or of another repair. It does **not** mean that the two show the same picture: delete nothing for this reason. Find out what happened, then `--retry`, or repair by hand. |
   | `unsupported_reference`, `original_unavailable`, `original_not_an_image`, `unsupported_format`, `size_changed`, `original_missing`, `original_changed`, `original_differs`, `original_already_clean`, `asset_metadata_conflict` | Repair by hand, below. |
   | `replacement_missing`, `replacement_not_a_copy`, `submission_missing`, `saved_original_damaged` | Another session or a disk changed something. Find out what before you go on, then repair by hand. |
   | `replacement_not_clean`, `submission_not_pending` | **Stop everything.** The sanitization does not work as verified, or a submission was accepted during the hold. The owner decides. |

   For `asset_copy_unavailable`, the log of `admin-content-submissions` says why
   after the code. `stored_format` does not pass by itself: do not go on with
   `--retry`, find out why Cloudinary did not store a WebP.

   The other answers (`manifest_corrupt`, `project_mismatch`, `workspace_in_use`,
   `export_stale` and the like) come before any change.
8. **By hand**, for the entries that the tool leaves open and those that you
   contested. `old_photo` is always the photo of the entry, even if it is gone.

   1. Save the original first, however many photos the submission has. This
      downloads it, also after its photo was deleted, or takes a file that you
      put in `evidence`. It does nothing if the file is already saved:

      ```sh
      repair save --submission "${submission:?}" --asset "${old_photo:?}"
      repair save --submission "${submission:?}" --asset "${old_photo:?}" --file "${original_file:?}"
      ```

   2. In the Admin app add the file of `originals`, check that the new photo is
      on the submission, and only then delete the old one and any wrong copy. At
      the five-photo limit delete first, then add and check. If no new photo
      appears, the server recognized the file: delete nothing for that, and use
      a file with other bytes, as below.
   3. Close the entry with the ID of the new photo, from a new export of step 2:

      ```sh
      repair settle --submission "${submission:?}" --asset "${old_photo:?}" --replacement "${new_photo:?}"
      ```

      The tool closes it only if the original is saved, the old photo and any
      earlier copy are gone, and the new one was added after the plan and is a
      clean copy.
   4. Compare and accept it as in step 6: `settle` puts the new copy in `copies`.

   If the new photo is wrong again, contest it. The Admin app names an upload
   after its bytes, so the server can have an older one, or a photo, for the same
   file. This makes a file with other bytes and the same picture, whose label the
   server removes:

   ```sh
   exiftool -XMP:Label=again -o "${new_file:?}" "${original_file:?}"
   ```

   Two exceptions need a decision of the owner, written in the command with its
   date and reason, and kept in the manifest:

   - **a photo left out on purpose**, for example because a person saw that the
     submission shows it twice. Delete it in the Admin app, then:

     ```sh
     repair settle --submission "${submission:?}" --asset "${old_photo:?}" --removed "${decision:?}"
     ```

     The final check counts it as `removed`, never as replaced;
   - **an original that cannot be saved**, neither downloaded nor from another
     source. Its usage conditions are unknown, which is not the same as none: the
     owner decides whether the content may be published. Add
     `--without-original "$decision"` to the `settle` command.
9. **Review the usage conditions.** A copy has no author, licence or
   instructions left, and neither a clean audit nor an original without metadata
   is a permission to publish. When no entry is open, this lists those of every
   saved original, named by submission and photo:

   ```sh
   # usage conditions
   exiftool -a -csv -G1 -ext '*' '-*Instructions*' '-*Copyright*' '-*Rights*' \
     '-*Licens*' '-*WebStatement*' '-*Usage*' '-*Credit*' '-*Source*' '-*Creator*' \
     '-*Author*' '-*Artist*' '-*By-line*' '-*Contact*' '-*Description*' '-*Caption*' \
     '-*Comment*' --ICC_Profile:all --System:all \
     "${repair_workspace:?}/originals" > "$evidence/usage-conditions.csv"
   jq -r '.body.entries[] | select(.state != "rejected") |
     .original.file // "without original: \(.submission_id) \(.asset_id)"' \
     "$repair_workspace/manifest.json" |
     while IFS= read -r file; do
       grep -qF "/$file" "$evidence/usage-conditions.csv" || echo "$file"
     done > "$evidence/usage-not-listed.txt"
   echo "not listed: $(wc -l < "$evidence/usage-not-listed.txt" | tr -d ' ')"
   ```

   `not listed` must be the number of the originals that the owner accepted to
   go without. A person reads each row, manual repairs and photos left out
   included, and records the decision in that private file: nothing to keep,
   attribution to add to the content, or not to be published. An empty row says
   that the file records nothing: judge it from the source of the submission.
   Do it before the promotion of that submission. The link to the source and the
   provenance of imported submissions do not change.
10. **Finish.** `repair check` reads every repaired submission again:

    ```sh
    repair check
    ```

    It must answer `"accepted": true`: no entry is open, contested or still to
    compare, every photo is where the manifest says, and every original is saved
    or was given up by the owner. `by_state.removed` and
    `originals.without_original` must be the numbers of the decisions of step 8.
    Then repeat all of step 1.12, with a new count and a new export. **Go on to
    step 1.14 only when both are accepted.** If one is not, the hold stays, task
    5.1 stays open and section 2 does not start. A photo that is not in the plan,
    for example of a later submission, needs a new plan, made after this check
    with `repair_workspace` set to another empty folder inside `evidence`.

Keep the workspace until section 3 is finished, then delete it with the rest of
the `evidence` folder: it holds the original photos and their metadata. The
batch leaves uploads and, at the five-photo limit, one extra copy per photo that
nothing references. The cleanup of section 3 removes them, so expect them in the
counts of section 2.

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
