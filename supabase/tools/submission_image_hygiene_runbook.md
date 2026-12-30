# Submission image hygiene runbook

Release and operation of the
[`submission-image-hygiene`](../../openspec/changes/archive/2026-12-30-submission-image-hygiene/tasks.md)
change (tasks 5.1 to 5.4). Every step here changes production and needs its own
explicit go-ahead. Run the steps in order; when one fails, stop there. Record
the outcome and the time of each step privately as you finish it.

**The rollout is finished.** The operator reported section 1 on 2026-12-28, and
the release of the corrections and sections 2 and 3 by 2026-12-30. They stay here
as its record: do not repeat them. These parts are still in use:

- the [status check](#status-check-at-least-weekly), at least weekly, with what
  to do for each incident. It refers to queries and requests of the earlier
  sections;
- the query of step 5 of the
  [release of the corrections](#release-of-the-corrections-task-54), for the
  import images still open, and `admin_api_allowance` in its step 1;
- the [rollback](#rollback), which is now forward-only.

The photos from before this change have
[a runbook of their own](historical_image_replacement_runbook.md). Follow its
last section also **before any restore of the database** from a backup.

Section 3 is finished, so the private `evidence` folder has to be deleted, with
the repair workspace and its original photos. That deletion is not recorded yet.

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
from the first step without evidence. If the repair stopped with
`asset_copy_unavailable`, follow
[Resume after the image correction](#resume-after-the-image-correction) instead.
If it stopped with `replacement_not_clean`, only two cases have a procedure: the
[text of a colour profile](#resume-after-a-copy-refused-for-its-colour-profile)
and an [XMP packet with a digital source code](#resume-after-a-copy-refused-for-its-xmp-packet).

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
- If steps 1.1 to 1.11 are recorded and the audit of step 1.12 was rejected, go
  on from step 1.13. Nothing before it is repeated, as long as the query above
  shows both migrations and an active importer. If the importer is suspended,
  find out why before you resume it: after the image correction it has a gate.

### Resume after the image correction

For a rollout that stopped in the pilot of step 1.13 because Cloudinary did not
store a copy as WebP (tasks 1.8 and 3.6), with both migrations applied and the
importer suspended. Each step that changes production needs its own go-ahead,
and the hold of step 1.1 stays.

**Do not repeat** the migrations, the release of the Admin app, the plan or the
checks already recorded. The check of step 1.8 keeps the outcome it has: a
signature made now follows another contract and proves nothing about it.

**What expires.**

| | |
| --- | --- |
| Export of associations | One hour, only to make a plan. A valid manifest does not expire. |
| `ADMIN_ACCESS_TOKEN` | About one hour. Then `admin_login` again. |
| Upload signature | One hour from its own signing, whatever is deployed later. |
| Upload receipt in the manifest | Does not expire. It works as long as the upload exists, and nothing destroys uploads before section 3. |
| Server copy | Its first reference must come within an hour. The server copies and associates in one request, so nobody waits for it. |
| Sample of section 3 | 48 hours is its minimum age, not a deadline. |
| Audit of step 1.12 | Ends the repair only if repeated after it, on a new count and a new complete export. |

1. **Restore the session.** Check out the reviewed commit of the PR, with nothing
   changed under `supabase/functions`: `git status` in step 2 lists nothing. Set the variables again, `evidence` and
   `repair_workspace` as they were, and define the functions of steps 1.5, 1.12
   and 1.13, and of [the check of the preset](#check-of-the-content-preset-task-19).
   The query above must show both migrations, a suspended importer and no
   cleanup. Never create, copy or edit the manifest.
2. **Compare the deployed functions** with the checkout. It reads only:

   ```sh
   # deployed source
   deployed() { # <function>: whether each of its files is the one of this checkout
     local copy file
     copy="$(mktemp -d)" && mkdir "$copy/supabase" && cp supabase/config.toml "$copy/supabase/" &&
       supabase functions download "${1:?}" --use-api \
         --remote="${release_project_ref:?}" --workdir "$copy" > /dev/null || return
     [ -s "$copy/supabase/functions/$1/index.ts" ] &&
       (cd "$copy" && find supabase/functions -type f) | while IFS= read -r file; do
         cmp "$copy/$file" "$file" || exit 1
       done && echo "$1: same" || { echo "$1: differs" && return 1; }
   }
   git rev-parse HEAD && git status --short supabase/functions
   for name in prepare-cloudinary-upload submit-content admin-content-submissions import-external-events; do
     deployed "$name"
   done
   ```

   Deploy only those that do not answer `same`, always by name: without names
   the command would deploy the cleanup function too. Then compare again until
   all four are the same, and record the commit and the time of the last deploy.

   ```sh
   supabase functions deploy "${changed_function:?}" --remote="${release_project_ref:?}"
   ```

3. **Wait at least 400 seconds** after that time, so that no invocation of the
   earlier functions is left. An upload signed by them can still arrive for one
   hour, and an animated GIF among these can keep its metadata. It is only an
   upload: never take it for sanitized, whatever its date. No row can reference
   it, a submission gets its copy, and it stays until the cleanup of section 3.
   Those functions cannot sign again, so if nobody tested such a signature
   record `signature before the correction: not verified`.
4. **Align the content preset** and check it as in
   [Check of the content preset](#check-of-the-content-preset-task-19). Do not go
   on without it.
5. **Retry the pilot.** Its failed entry is still `uploaded`, with a recorded
   problem, and a run without `--retry` leaves it out: `selected` 0 does not mean
   that it is repaired. Read its submission from the manifest, without printing
   it, and make a dry run:

   ```sh
   # pilot retry
   pilot_submission="$(jq -er '[.body.entries[] | select(.problem == "asset_copy_unavailable") | .submission_id] |
     if length == 1 then .[0] else error("not exactly one failed entry") end' "${repair_workspace:?}/manifest.json")" &&
     admin_login && repair run --submission "$pilot_submission" --retry --limit 1
   ```

   It must answer `selected` 1, `by_state.uploaded` 1, and no entry in the states
   `replacing`, `associated` or `verified`. Those may lack a photo, so they come
   first whatever `--submission` says, and the run would be about another photo.
   `actions` must be `add_then_delete`, or for five photos `delete_then_add` or
   `undetermined`. Then, only with the go-ahead of the owner:

   ```sh
   # pilot retry, for real
   repair run --submission "${pilot_submission:?}" --retry --limit 1 --execute
   ```

   `selected` and `completed` must be 1, `stopped` `null`, and
   `asset_copy_unavailable` gone from `problems`. The tool has then audited the
   stored copy and deleted the old photo. Do the checks of step 5 of the repair,
   compare the pair and accept it as in step 6 of the repair, with `compared=1`.
   If it stops again, do not insist: read the reason in the log of
   `admin-content-submissions`.
6. **Resume the importer** with the statement of step 1.10, only when all of
   this is recorded: `import-external-events` answers `same`, 400 seconds have
   passed, the check of the preset is passed, the pilot is repaired and
   compared, and the owner agrees. After its first run with new events, read
   `assets_failed` and `errors` in its answer, which `net._http_response` keeps
   for six hours. `Stored image format refused` names what Cloudinary stored
   instead of a JPEG or a WebP: the image was not associated, and is added by
   hand if it is needed. If `cleanup` is `unconfirmed`, the image can still be
   public: the next runs of the importer destroy it, as in
   [Release of the corrections](#release-of-the-corrections-task-54). An
   importer from before them keeps no record, and its images are found by step 6
   there. If refusals repeat, suspend the importer again and find out why.
7. **Go back to the ordinary sequence** at step 5 of the repair, with the pilot
   submission that is missing, then its step 6. From here the importer is active
   as described there. The final audit of all the pending images includes what
   it adds.

### Resume after a copy refused for its colour profile

For a batch of step 1.13 that stopped with `replacement_not_clean` on a copy
whose only finding is the text of a colour profile that the reviewed commit has added to
the [verified ones](README.md#verified-icc-profiles) (tasks 3.7 and 3.8). It says
nothing about other profiles: each needs that review first. The gate does not
change: any other cause still stops everything, and the owner decides after an
independent review of the corrected audit. Until point 6 nothing changes
remotely or in the manifest. Never create, copy or edit the manifest, and keep
the hold, the importer suspended and the cleanup unscheduled.

1. **Check out the reviewed commit** and see what it changes from the one that
   ran the batch, `operational_commit`, and from the one of the functions in
   production, `deployed_commit`. This machine only:

   ```sh
   # changes since the batch
   git status --short supabase
   git diff --name-only "${operational_commit:?}" HEAD -- supabase
   git diff --name-only "${deployed_commit:?}" HEAD -- supabase/functions supabase/migrations
   ```

   The first command lists nothing, and the second only what was reviewed. The
   third may list only files of `import-external-events`, which the repair never
   calls: do not deploy it here, it has its own gate in
   [Resume after the image correction](#resume-after-the-image-correction).
   Any other file needs a decision first.

   If the second list has `repair_submission_images.ts`, read what changed in it,
   commit by commit:

   ```sh
   # changes of the repair tool
   git log --oneline "${operational_commit:?}..HEAD" -- supabase/tools/repair_submission_images.ts
   git diff "$operational_commit" HEAD -- supabase/tools/repair_submission_images.ts
   git diff "$operational_commit" HEAD -- supabase/tools/repair_submission_images.ts |
     grep -E '^[-+].*(VERSION|saveManifest|loadManifest)' || echo "same format of the manifest"
   ```

   For this retry only one change matters: in `repairEntry`, from `verified`, the
   call to `readOriginal` right before the one to `deleteOriginal` (task 3.10).
   The changes of `settle`, `accept`, `check` and the usage text belong to the
   repairs by hand (task 3.11), and this retry does not use them.
   The last line must be `same format of the manifest`: only then the manifest is
   read as before. Anything else needs a decision first.

   Then set the variables again,
   `evidence` and `repair_workspace` as they were, and define the functions of
   steps 1.12 and 1.13. Each incident has its own folder, named by you, so that
   it never replaces the evidence of another:

   ```sh
   # incident folder
   incident_evidence="${evidence:?}/incident-${incident:?a name never used before}" &&
     mkdir -m 700 "$incident_evidence"
   ```
2. **Audit the stored copy again.** It reads its URL from the manifest without
   printing it:

   ```sh
   # refused copy
   refused="$(jq -ec '[.body.entries[] | select(.state == "replacing" or .state == "associated" or .state == "verified")] |
     if length == 1 and .[0].problem == "replacement_not_clean" and .[0].state == "associated" then .[0]
     else error("not exactly one refused copy") end' "${repair_workspace:?}/manifest.json")" &&
     jq -r .replacement.url <<< "$refused" > "${incident_evidence:?}/refused-copy-url.txt" &&
     refused_submission="$(jq .submission_id <<< "$refused")" &&
     audit "$incident_evidence/refused-copy-url.txt" "$incident_evidence/refused-copy-report.json" 1
   ```

   `by_status` must be exactly `{"clean": 1}` and `verified` true. With anything else stop here: the
   correction does not cover this copy.
3. **Count the photos that are clean now.** The plan can hold a photo that only
   this finding blocked. If its name is not the one of an upload, the batch stops
   on it with `original_already_clean`, before it changes the submission:

   ```sh
   # planned photos that are clean now
   jq -r '[.body.entries[] | select(.state == "planned") | .url | select(contains("/content_submissions/") | not)] |
     unique[]' "${repair_workspace:?}/manifest.json" > "${incident_evidence:?}/planned-urls.txt" &&
     audit "$incident_evidence/planned-urls.txt" "$incident_evidence/planned-report.json" \
       "$(wc -l < "$incident_evidence/planned-urls.txt")"
   ```

   The last line is `false` as long as photos wait for their repair: read only
   `by_status.clean`. If it is missing nothing changes. Otherwise the owner
   decides before the next batch, not before this retry, whether those photos are
   repaired by hand or the tool needs another reviewed change.

   When a profile stopped a batch, the copy had the same one as its original,
   byte for byte. So look now for the profiles that would stop the next batches, and
   review them together. This prints only digests and how many photos have each:

   ```sh
   # profiles of the planned photos
   jq -r '[.body.entries[] | select(.state == "planned") | .url] | unique[]' "${repair_workspace:?}/manifest.json" |
     while IFS= read -r url; do
       digest=unread
       if [[ "$url" =~ ^https://res\.cloudinary\.com/[^/]+/image/upload/v[0-9]+/[^.]+ ]]; then
         digest="$(set -o pipefail
           curl -fsS "${BASH_REMATCH[0]}" | exiftool -a -b -ICC_Profile - | sha256sum | cut -d' ' -f1)" || digest=unread
       fi
       printf '%s\t%s\n' "$digest" "$url"
     done > "${incident_evidence:?}/planned-profiles.tsv"
   cut -f1 "$incident_evidence/planned-profiles.tsv" | sort | uniq -c
   ```

   `e3b0c442…b855` is no profile, and the digests of the README are verified. Any
   other will probably stop a batch: it does not block this retry, but review it
   before the next one, as the README says. `unread` says nothing about a photo.
   This is a forecast, not an audit: only the audit of each stored copy decides.
   It says nothing about XMP, which is written again in the copy.
4. **Read the submission** in the SQL editor, with the ID in `refused_submission`:

   ```sql
   -- refused submission
   select submission.status, asset.id, asset.url
   from public.content_submissions as submission
   join public.submissions_assets as asset
     on asset.content_submission_id = submission.id
   where submission.id = <refused_submission>
   order by asset.id;
   ```

   It must be `pending`, with the `asset_id` and `url` of the entry and the `id`
   and `url` of its `replacement`. In the Admin app the original is the cover. Any
   difference is a reason to stop.

   Then check the original saved on this machine, in the shell of point 2:

   ```sh
   # saved original of the refused copy
   # The sha256sum of uutils prints a missing file on stdout despite --status.
   jq -r '"\(.original.sha256)  \(.original.file)"' <<< "${refused:?}" |
     (cd "${repair_workspace:?}" && sha256sum --status -c - > /dev/null) &&
     echo "saved original intact" || echo "STOP: saved original missing or damaged"
   ```

   If it is not intact, do not retry. The server still has the original, so
   `repair save`, as in step 8 of the repair, downloads it again and refuses any
   other file. Then repeat this check.
5. **Dry run** of that entry only:

   ```sh
   # refused copy retry
   admin_login && repair run --submission "${refused_submission:?}" --retry --limit 1
   ```

   It must answer `selected` 1, `actions` `{"verify_then_delete": 1}`,
   `by_state.associated` 1, `problems` `{"replacement_not_clean": 1}` and the
   other counts of the checkpoint. An entry in this state comes first whatever
   `--submission` and `--retry` say, so **from here no `--execute` is harmless**:
   an ordinary batch would start with it too.
6. **Retry, only with the explicit go-ahead of the owner** on the answers above:

   ```sh
   # refused copy retry, for real
   repair run --submission "${refused_submission:?}" --retry --limit 1 --execute
   ```

   It audits the stored copy again, saves it in `copies`, checks the digest of
   the saved original, and only then deletes the one on the server. It uploads and adds nothing. `selected` and `completed` must be
   1, `stopped` `null` and `problems` `{}`, with one more `done` and no
   `associated`. If it stops, the entry stays where it is: do not insist.
7. **Compare before accepting.** `repair check` must answer `"inconsistent": 0`
   and `originals.missing` 0. Copy `open-entries.tsv` to the incident folder, then
   `open_entries` rewrites it with every pair still `done`, the ones of the
   interrupted batch included: compare each. In the Admin app the
   submission is still pending, with the copy as its only photo and an acceptable
   cover. Only then record the pairs with `repair accept`, as in step 6 of the
   repair.
8. **Go on with the batches** only with another go-ahead. They upload, so with
   the preset checked as in
   [Check of the content preset](#check-of-the-content-preset-task-19), and after
   the decisions of point 3. The limit of a batch is at most the number of
   planned photos before the first one whose profile is unknown or `unread`:

   ```sh
   # planned photos before an unknown profile
   { grep -oE '[0-9a-f]{64}' supabase/tools/audit_image_metadata.ts; sha256sum < /dev/null | cut -d' ' -f1; } |
     jq -Rn --rawfile profiles "${incident_evidence:?}/planned-profiles.tsv" \
       --slurpfile manifest "${repair_workspace:?}/manifest.json" '
       [inputs] as $known |
       ($profiles | split("\n") | map(select(. != "") | split("\t") | {(.[1]): .[0]}) | add) as $digests |
       [$manifest[0].body.entries[] | select(.state == "planned" and .problem == null) |
         $digests[.url] // "unread" | IN($known[])] | index(false) // length'
   ```

   Run it again before each batch, on the manifest as it is then. The planned
   photos go in the order of the manifest, after the entries already started,
   which take places of the limit too. `--retry` adds the refused ones, so leave
   it out. To go past that photo the owner has to decide it explicitly.

### Resume after a copy refused for its XMP packet

For a batch of step 1.13 that stopped with `replacement_not_clean` on a copy
whose only findings are `XMP-iptcExt:DigitalSourceType` and `XMP-x:XMPToolkit`,
in the packet that the reviewed commit has added as the
[verified one](README.md#verified-xmp-packet) (task 3.9). It is not the case of
the colour profile: here the copy has no text of a profile, and its original held
another packet, so nothing in the original tells which copies will be refused.

Do not decide from the two values: a packet with other text can show the same
ones. Only the new audit of the stored copy, in point 2, says that its bytes are
the verified ones. Follow the
[eight points above](#resume-after-a-copy-refused-for-its-colour-profile), with
a new `incident` name. They do not depend on the cause, and neither do the gates:
nothing changes before the go-ahead of point 6, and the original is deleted only
after the copy passes.

Another code of IPTC, another program or another field stops the batch again.
That is right: stop, and have that packet reviewed first.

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
   prepare() { # <name> [fixture]: a new photo with personal metadata, and its signature
     local hash fixture="${2:-jpeg_small.jpg}"
     local photo="${evidence:?}/$1.${fixture##*.}"
     rm -f "$evidence/$1".* &&
       exiftool -q -Comment="$(uuidgen)" -o "$photo" \
         "supabase/tools/fixtures/image_metadata/$fixture" &&
       hash="$(sha256sum "$photo")" &&
       curl -fsS "${headers[@]}" "$functions/prepare-cloudinary-upload" \
         -d "{\"content_sha256\":\"${hash%% *}\"}" > "$evidence/$1.prepared.json" &&
       jq -er 'select(.outcome == "authorized") |
         .outcome, (.fields.timestamp | tonumber + 3300 | todate)' "$evidence/$1.prepared.json"
   }
   upload() {
     local fields=() key value photo="${evidence:?}/$1.jpg"
     [ -e "$photo" ] || photo="$evidence/$1.gif"
     while IFS=$'\t' read -r key value; do fields+=(--form-string "$key=$value"); done \
       < <(jq -r '.fields | to_entries[] | [.key, .value] | @tsv' "${evidence:?}/$1.prepared.json")
     curl -fsS "${fields[@]}" -F "file=@$photo" \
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
   `fl_force_strip.awebp,f_webp`, the same that the functions sign, and the
   allowed formats to `jpg,png,webp,heic,gif`. Change nothing else, save, and read
   the preset again.
7. Together, deploy `prepare-cloudinary-upload`, `submit-content`,
   `admin-content-submissions` and `import-external-events`, and release the
   Admin app of the same version. `submit-content` and
   `admin-content-submissions` now also read `CLOUDINARY_CLOUD_NAME`,
   `CLOUDINARY_API_KEY` and `CLOUDINARY_API_SECRET`, already set for the other
   two. An older Admin app refuses the copies that the new functions return.
   Record the time at which the last function was deployed. Then step 8, whose
   time is limited, and right after it the
   [check of the content preset](#check-of-the-content-preset-task-19).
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
    is complete only if the check of the preset is passed, and step 8 is
    verified too or its missing evidence was settled by a reviewed change. Record in the PR the outcomes of steps 4, 8,
    9, 11, 12, 13 and 14: of step 13, only the counts.

### Check of the content preset (task 1.9)

A signed upload gets both the transformation of the preset and the signed one:
Cloudinary [merges them](https://cloudinary.com/documentation/upload_presets#upload_preset_precedence).
Task 1.8 verified the signed one with a preset of `fl_force_strip,f_webp`, not
with the aligned preset, and an accepted upload does not say what was stored. So
right after the preset has the transformation of step 1.6 and the functions of
step 1.7 are deployed, inspect the stored originals of a synthetic JPEG and of an
animated GIF, both with author and location. It needs the functions of steps 1.5
and 1.12:

```sh
# stored images
stored() { # <Cloudinary URL> <private name>: its type and, if animated, the seconds it lasts
  printf '%s\n' "${1:?}" > "${evidence:?}/${2:?}.url" &&
    audit "$evidence/$2.url" "$evidence/$2.report.json" 1 > /dev/null &&
    curl -fsS -o "$evidence/$2.stored" "${1%.*}" &&
    exiftool -s3 -n -MIMEType -Duration "$evidence/$2.stored"
}
stored_upload() { stored "$(jq -er .secure_url "${evidence:?}/${1:?}.uploaded.json")" "$1.original"; }
signs_stripping() {
  jq -e '.fields.transformation | endswith("fl_force_strip.awebp,f_webp")' "${evidence:?}/${1:?}.prepared.json"
}
```

```sh
prepare preset_jpeg && signs_stripping preset_jpeg && upload preset_jpeg && stored_upload preset_jpeg
prepare preset_gif gif_animated.gif && signs_stripping preset_gif && upload preset_gif && stored_upload preset_gif
```

`stored` prints the type only if the audit finds the original clean. The JPEG
must be `image/webp` or `image/jpeg`. The GIF must be `image/webp` and last about
0.6 seconds: without a duration it is one still frame. Then `submit preset_gif`,
read the URL of its copy in `submissions_assets`, and run
`stored "$copy_url" preset_gif_copy`: also `image/webp`, clean and of the same
duration. Open the `.stored` files: they must show the pictures of the
fixtures, and the GIF its three frames. Reject that submission, and record in
the PR only the types, the durations and `clean`.

If anything differs, **put `fl_force_strip,f_webp` back in the preset**, the value
verified with the present signature, record the failure and stop. Task 1.9 and
section 1 stay open.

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
- the importer stays active, except while you
  [resume after the image correction](#resume-after-the-image-correction), until
  the gate described there. It never touches the photos of a pending submission
  that has some. At worst it adds its own photo to a submission whose only photo
  is being replaced, and nothing is lost.

1. Define the commands. `evidence` must be an absolute path, `release_project_ref`
   is the project that every command is limited to, and `SUPABASE_PUBLISHABLE_KEY`
   and `CLOUDINARY_CLOUD_NAME` are those of step 5. The block exports the key,
   which the tool reads from its environment.

   ```sh
   # repair commands
   ! git -C "${evidence:?}" rev-parse 2> /dev/null || echo "choose a folder outside every repository"
   repair_workspace="${repair_workspace:-$evidence/repair}"
   mkdir -p "$repair_workspace" && chmod 700 "$repair_workspace"
   export SUPABASE_PUBLISHABLE_KEY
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
   open_entries() { # private: submission, photo, state, problem, what to compare and new photo
     jq -r '.body.entries[] |
       select(.state != "accepted" and .state != "removed" and .state != "rejected") |
       [.submission_id, .asset_id, .state, .problem, (.original.look_at // [] | join(" ")), .replacement.id] |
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
   submission and photo in their name in `originals` and `copies`: they must
   show the same picture. The fifth column says what to look at with care. If
   one is wrong, contest it, and repair it by hand below:

   ```sh
   repair contest --submission "${submission:?}" --asset "${old_photo:?}"
   ```

   Then record that all the others are right. If you contested one, run
   `open_entries` first and check that it is no longer `done`: it stays in the
   list as `contested`, and `repair accept` ignores it. The number is the one of
   the pairs that are `done`, all compared, and they must be those of the list:
   another number, or a copy that changed meanwhile, is refused. After
   `pairs_mismatch`, run `open_entries` and compare again.

   ```sh
   repair accept --compared "$evidence/open-entries.tsv" --count "${compared:?}"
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
   | `authentication_refused`, `credentials_missing` | `admin_login`, then the same command. If credentials are still missing, set `SUPABASE_PUBLISHABLE_KEY` and repeat step 1. |
   | `outcome_unknown`, `original_not_deleted`, `replacement_not_inspected` | The same command: it reads the real state before it goes on. After the third time, stop. |
   | `download_failed`, `upload_not_prepared`, `upload_refused`, `asset_unavailable`, `asset_copy_unavailable` | The entry waits and the others go on: try it again later with `--retry`. If its photo may already be missing, every batch starts with it instead, until it succeeds. |
   | `place_taken` | Someone added a photo. Agree with them which one goes, then the same command. |
   | `photo_not_new` | The server answered with a photo that was already there, or of another repair. It does **not** mean that the two show the same picture: delete nothing for this reason. Find out what happened, then `--retry`, or repair by hand. |
   | `unsupported_reference`, `original_unavailable`, `original_not_an_image`, `unsupported_format`, `size_changed`, `original_missing`, `original_changed`, `original_differs`, `original_already_clean`, `asset_metadata_conflict` | Repair by hand, below. |
   | `saved_original_damaged` | Nothing was deleted. Find out what changed the file, then `repair save` (step 8) downloads it again, and the same command goes on. If it cannot be downloaded, stop. |
   | `replacement_missing`, `replacement_not_a_copy`, `submission_missing` | Another session or a disk changed something. Find out what before you go on, then repair by hand. |
   | `replacement_not_clean`, `submission_not_pending` | **Stop everything.** The sanitization does not work as verified, or a submission was accepted during the hold. The owner decides. Only for the text of a [colour profile](#resume-after-a-copy-refused-for-its-colour-profile) or a [verified XMP packet](#resume-after-a-copy-refused-for-its-xmp-packet) there is a procedure. |

   For `asset_copy_unavailable`, the log of `admin-content-submissions` says why
   after the code. `stored_format` does not pass by itself: do not go on with
   `--retry`, find out why Cloudinary did not store a WebP.

   The other answers (`manifest_corrupt`, `project_mismatch`, `workspace_in_use`,
   `export_stale` and the like) come before any change.
8. **By hand**, for the entries that the tool leaves open and those that you
   contested. `old_photo` is always the photo of the entry, even if it is gone.

   1. Save the original first, however many photos the submission has. This
      downloads it, also after its photo was deleted, and does nothing if the
      file is already saved:

      ```sh
      # save the original
      repair save --submission "${submission:?}" --asset "${old_photo:?}"
      ```

      **Only if that fails** and you have the original yourself, put it in
      `evidence`, set `original_file` to its path, and use this command instead:

      ```sh
      # save the original from a local file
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
   server removes. Here `original_file` is the one in `originals`:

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
     owner decides whether the content may be published. That decision says
     nothing about what a copy shows, and without the original nobody can compare
     it. So the photo is left out: delete also any copy of it, and add
     `--without-original "$decision"` to the `settle` command with `--removed`.
     With `--replacement` the tool refuses it (`original_needed_to_compare`), and
     the entry stays open.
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
   jq -r '.body.entries[] | select(.state == "removed" and .without_original != null) |
     "\(.submission_id) \(.asset_id)"' "$repair_workspace/manifest.json" > "$evidence/usage-without-original.txt"
   jq -r '.body.entries[] | select(.state != "rejected" and (.state != "removed" or .without_original == null)) |
     "\(.original.sha256 // "none") \(.original.file // "\(.submission_id)-\(.asset_id)")"' \
     "$repair_workspace/manifest.json" |
     while read -r digest file; do
       sha256sum --status -c - > /dev/null 2>&1 <<< "$digest  $repair_workspace/$file" &&
         grep -qF "/$file" "$evidence/usage-conditions.csv" || echo "$file"
     done > "$evidence/usage-missing.txt"
   echo "without original: $(wc -l < "$evidence/usage-without-original.txt" | tr -d ' ')"
   echo "missing: $(wc -l < "$evidence/usage-missing.txt" | tr -d ' ')"
   ```

   `without original` must be the number of the decisions of the owner to go
   without one, and `missing` 0: these are files that should be there and are
   lost, damaged or not read, listed in `usage-missing.txt`. Both must agree with
   `originals` of `repair check`. A damaged file can still have a row, which
   says nothing about the original. A person reads each row, manual repairs and photos left out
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
    or, for a photo left out, was given up by the owner. `by_state.removed` and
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

## Release of the corrections (task 5.4)

Before section 2. It records each import before its upload, limits the copies of
failed submissions and tells the cleanup runs apart. The migration comes first:
the functions already deployed work with it, but the new ones fail without it.
The app does not change.

1. **The Admin API allowance and the sign-ins: already recorded.** On 2026-12-29
   the operator read a limit of 500 calls per hour, the minimum for this release,
   and the owner took the decisions under Open Questions in the design. Nothing
   here has to be measured again: go on with step 2. This call reads the
   allowance when it is needed later:

   ```sh
   # admin api allowance
   admin_api_allowance() {
     curl -fsS -o /dev/null -D - -u "${CLOUDINARY_API_KEY:?}:${CLOUDINARY_API_SECRET:?}" \
       "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME:?}/ping" |
       tr -d '\r' | grep -i '^x-featureratelimit-'
   }
   ```

   The limits of this change assume at least 500 calls per hour: 100 for a
   cleanup run, 150 for failed copies, and the rest for signing uploads and for
   the Admin app. If the limit is ever lower, stop: the numbers need a reviewed
   change first.

   **The limit is not what is available.** `prepare-cloudinary-upload` makes one
   call for each photo, before any limit of this change, and every new attempt
   of a submission makes them again. The 499 calls left on 2026-12-29 were those
   of that moment. Nothing reserves the 100 calls of the largest scan: uploads,
   new attempts and any other user of the account can take them. The owner
   accepted this risk. A shared limit on those calls is a separate change
   ([#91](https://github.com/xmattjus/moliseis/issues/91)), and no step here
   waits for it.

   **Do not change Supabase Auth.** Production allows 30 anonymous sign-ins per
   hour for each IP address, and the CAPTCHA is off, as the operator reported on
   2026-12-29. These controls slow down new accounts, not a user who is already
   signed in. Do not turn the CAPTCHA on: the installed apps send no token and
   could not sign in.

   If the allowance is used up later: read the calls left and the time of the
   renewal with `admin_api_allowance`, and wait for the renewal. Uploads go on
   meanwhile, without the search for duplicates. Then send the cleanup again
   until it is complete. `prepare-cloudinary-upload` does not log who calls it,
   so who used the calls can be found only if the logs of the platform show it.
2. Suspend the importer with the statement of step 1.2 and wait 400 seconds. An
   old importer would leave records without an image, and images without a
   record.
3. Apply `20261228100000_recover_image_operations.sql`, with
   `supabase db push --skip-vault --remote="${release_project_ref:?}"` from the
   checkout, after the same with `--dry-run` lists only this migration.
4. Deploy by name `import-external-events`, `submit-content`,
   `admin-content-submissions`, `prepare-cloudinary-upload` and
   `cleanup-submission-images`, also when an earlier version of the last one is
   already deployed. Each must answer `same` to `deployed`, in
   [Resume after the image correction](#resume-after-the-image-correction). If
   one cannot be deployed, stop with the importer suspended: every mix of
   versions after the migration is safe, except an old importer.
5. Wait 400 seconds after the last deploy, then resume the importer as in step
   1.10, and record the time of `select clock_timestamp()` right after it. The
   check needs the run that the cron itself starts at the next midnight in Rome.
   A run sent by hand never replaces it. Read the database from three minutes
   after that midnight, and within six hours, because `pg_net` then deletes the
   answer:

   ```sql
   -- open import images
   with job as (
     select count(*) as jobs, min(jobid) as jobid, bool_and(active) as active
     from cron.job
     where jobname = 'import-external-events-eventimolise-provenance'
   ), start as (
     -- The start at the last midnight in Rome, whatever its hour in UTC. The job
     -- also starts an hour before or after it, and that run is only skipped.
     select details.runid, details.jobid, details.status, details.start_time,
       details.start_time + interval '160 seconds' as answered_by
     from cron.job_run_details as details
     join job on job.jobid = details.jobid
     where details.start_time > '<time of the resume>'::timestamptz
       and date_trunc('hour', details.start_time at time zone 'Europe/Rome')
         = date_trunc('day', now() at time zone 'Europe/Rome')
     order by details.runid desc
     limit 1
   ), answer as (
     select response.status_code,
       case
         when pg_input_is_valid(response.content, 'jsonb')
           and response.content is json object then response.content::jsonb
       end as body
     from net._http_response as response
     -- pg_net records the time of the request, or in other versions of the answer.
     join start on response.created between start.start_time and start.answered_by
   ), report as (
     -- Everything that can be the answer to that start, before any choice.
     select count(*) filter (where scheduled) as reports,
       count(*) filter (where failed) as failures,
       (array_agg(body) filter (where scheduled))[1] as body
     from (
       select body,
         status_code = 200 and body ? 'observations_processed'
           and body @> '{"mode": "scheduled", "dry_run": false}' as scheduled,
         status_code is distinct from 200 or body is null or body ? 'skipped' as failed
       from answer
     ) as answers
   ), upload as (
     select uploads.*, exists (
         select 1 from public.submissions_assets
         where strpos(lower(url), uploads.public_id::text) > 0
       ) or exists (
         select 1 from public.media where strpos(lower(url), uploads.public_id::text) > 0
       ) as in_use
     from public.external_event_image_uploads as uploads
     where uploads.state in ('refused', 'started')
   ), unsettled as (
     select public_id, content_submission_id, claimed_at,
       case
         when state = 'refused' and in_use then 'refused, but a row uses it'
         when state = 'refused' then 'refused'
         when claimed_at < now() - interval '24 hours' then 'uncertain, due'
         else 'uncertain, within 24 hours'
       end as situation
     from upload
     where state = 'refused' or not in_use
   )
   select
     case
       when job.jobs <> 1 then 'not verified: not exactly one importer job'
       when not job.active then 'not verified: the job is not active'
       when start.runid is null
         then 'not verified: the cron has not started at this midnight, after the resume'
       when start.status is distinct from 'succeeded'
         then 'not verified: the cron statement failed'
       when now() <= start.answered_by then 'not verified: the run may still be going'
       when exists (
         select 1 from cron.job_run_details as other
         where other.jobid <> start.jobid
           and other.command like '%import_external_events_function_url%'
           and other.start_time between start.start_time - interval '160 seconds'
             and start.answered_by
       ) then 'not verified: another job called the importer'
       when report.reports = 0 and report.failures = 0
         then 'not verified: no report of the run, or it expired'
       when report.reports = 0 then 'not verified: a request of that time failed'
       when report.reports > 1 or report.failures > 0
         then 'not verified: more than one answer can be of that run'
       -- Whole numbers that agree, in a batch of at most 10. Anything missing or of
       -- another type makes the answer null, and never an error.
       when (report.body @@ 'strict
         $.images_destroyed_in_batch.floor() == $.images_destroyed_in_batch &&
         $.images_failed_in_batch.floor() == $.images_failed_in_batch &&
         $.images_unrecorded_in_batch.floor() == $.images_unrecorded_in_batch &&
         $.images_failed_in_batch >= 0 && $.images_unrecorded_in_batch >= 0 &&
         $.images_unrecorded_in_batch <= $.images_destroyed_in_batch &&
         $.images_destroyed_in_batch + $.images_failed_in_batch <= 10
       ') is not true then 'not verified: the counts of the report are not valid'
       when unsettled.public_id is not null then 'open'
       when report.body @@ '$.images_failed_in_batch > 0 || $.images_unrecorded_in_batch > 0'
         then 'open: the batch was partial'
       else 'recovery verified'
     end as result,
     start.start_time as cron_started_at, unsettled.*,
     report.body -> 'images_destroyed_in_batch' as destroyed_in_batch,
     report.body -> 'images_failed_in_batch' as failed_in_batch,
     report.body -> 'images_unrecorded_in_batch' as unrecorded_in_batch
   from job
   cross join report
   left join start on true
   left join unsettled on true
   order by unsettled.claimed_at;
   ```

   **Only `recovery verified` closes this step**, and it is always a single row.
   The counts of the report never do: they are of one batch of at most 10
   images, so 0 failures can leave an eleventh one, and the same run can refuse
   a new image after its recovery. Otherwise the query has one row for each
   image that is still open, with its situation:
   - `refused`: certainly not used, and the next run tries again;
   - `uncertain, due`: nobody knows whether it was stored, and no row uses it.
     The next run tries it too;
   - `uncertain, within 24 hours`: no run touches it before 24 hours from its
     `claimed_at`. The first run after that settles it;
   - `refused, but a row uses it`: nothing destroys it. Find out who added it.

   `unrecorded_in_batch` counts images that Cloudinary confirmed as gone and the
   database did not record: the next run finds them absent and closes them.

   With `not verified` nothing is known about that night, also when an earlier
   run or one sent by hand succeeded, and when no image is open. Task 5.4 stays
   open: find the cause, wait for the next midnight and read again. Do not settle
   a row by hand.
   - `succeeded` in `cron.job_run_details` is only the statement that queues the
     request. The proof is the report, with `"mode": "scheduled"`. An earlier
     version of the importer reports no mode, so it is never verified.
   - `pg_cron` does not keep the `request_id`: its `return_message` is only
     `1 row`. So the report is matched by its mode and by its time, from the
     start of the job to 160 seconds later: the request has 120 to answer. Any
     other failed, unreadable or skipped answer of that time makes it
     **ambiguous**, also when it belongs to another function.
   - The match rests on one rule: only the cron sends `"mode": "scheduled"`. By
     hand, send `manual` or no mode, and nothing at all in those three minutes.
     The database cannot tell a request that breaks the rule from the one of the
     cron if the answer of the cron was lost.
   - A role sees only its own jobs: run it as the one that schedules them.
6. **Look for images of earlier imports**, which have no record. A refused image
   whose destroy failed, or an image of the run that ended with
   `WORKER_RESOURCE_LIMIT`, can still be public. This only reads, and uses one
   Admin API call for each 500 images:

   ```sh
   # imports without a record
   root_images() { # <since, as 2026-12-27T18:00:00Z>: how many images no app upload or copy explains
     local cursor="" page next=()
     : > "${evidence:?}/root-images.tsv"
     while :; do
       [ -z "$cursor" ] || next=(--data-urlencode "next_cursor=$cursor")
       page="$(curl -fsS -G -u "${CLOUDINARY_API_KEY:?}:${CLOUDINARY_API_SECRET:?}" -d max_results=500 "${next[@]}" \
         "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME:?}/resources/image/upload")" &&
         jq -r --arg since "${1:?}" '.resources[] | select(.created_at >= $since and
           (.public_id | test("^(content_submissions|submissions)/") | not)) |
           [.public_id, .created_at] | @tsv' <<< "$page" >> "$evidence/root-images.tsv" || return
       cursor="$(jq -r '.next_cursor // ""' <<< "$page")"
       [ -n "$cursor" ] || break
     done
     wc -l < "$evidence/root-images.tsv"
   }
   root_names() { cut -f1 "${evidence:?}/root-images.tsv" | jq -Rnc '[inputs]'; }
   ```

   `root_images` takes the time of step 1.7. If it answers an error the list is
   incomplete: repeat it. Then paste the line of `root_names`:

   ```sql
   -- imports without a reference
   select name
   from jsonb_array_elements_text('<output of root_names>') as name
   where not exists (
       select 1 from public.submissions_assets
       where strpos(lower(url), lower(name)) > 0
     )
     and not exists (
       select 1 from public.media where strpos(lower(url), lower(name)) > 0
     )
     and not exists (
       select 1 from public.external_event_image_uploads
       where public_id::text = lower(name)
     );
   ```

   A name in the answer is an image that no row uses, not proof that nobody
   does: the site or a person may. The owner looks at each one in the Cloudinary
   console and decides. Delete by hand only what the owner recognizes as a
   refused or interrupted import, and record in the PR only how many.

**From here every import is found in the database**, also after a lost answer.
Each run of the importer first destroys what earlier runs left: at once a
refused image, after 24 hours one whose outcome was never known, and never one
that a row references. The query of step 5 lists what is still open, privately,
also later: its situations are always valid, and only its `result` needs the
answer of the last midnight. An image that is still `refused` or
`uncertain, due` after two runs is an incident: read the function's log and
Cloudinary's status. Never delete an uncertain one by hand.

## 2. Dry run (task 5.2)

Only after section 1 and the release of the corrections are complete.

1. Generate a new random secret, different from the importer's. Set it as the
   function secret `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET` and as the Vault
   secret `cleanup_submission_images_cron_secret`. Set the function's URL as the
   Vault secret `cleanup_submission_images_function_url`.
2. Check that the deployed `cleanup-submission-images` is the one of this
   checkout, with `deployed`, and that JWT verification is off as in
   `config.toml`. A function that was deployed is not a dry run that was done.
3. Run it dry. A request without `"dry_run": false` never destroys. **Keep the
   `request_id`** of the answer: it is the only link to its run.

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
     body := '{"dry_run": true}'::jsonb,
     timeout_milliseconds := 150000
   ) as request_id;
   ```

4. Read the run of that request, within six hours: `pg_net` deletes the answers
   after that. Never read the latest row instead, which can be of another run.

   ```sql
   -- run of a request
   with request as (
     select <request_id>::bigint as request_id
   ), answer as (
     select response.*,
       case
         when response.status_code = 200 and response.content is json object
         then response.content::jsonb
       end as body
     from net._http_response as response
   )
   select request.request_id, answer.created as recorded_at, run.*,
     answer.body ->> 'sample' as sample,
     case
       when answer.id is null then 'not verified: no answer yet, or expired'
       when answer.timed_out then 'not verified: timeout'
       when answer.status_code is distinct from 200
         then 'not verified: HTTP ' || coalesce(answer.status_code::text, 'error')
       when run.id is null then 'not verified: no run for this answer'
       when same.run is not true then 'not verified: the run differs from its answer'
       when run.blocked then 'blocked, nothing destroyed: ' || case
         when run.complete then 'the sample is ' || (answer.body ->> 'sample')
         else 'incomplete scan'
       end
       when not run.complete then 'incomplete scan'
       when run.candidates = 0 then 'complete scan, no eligible image'
       when run.dry_run then 'complete scan, eligible images found'
       when run.undestroyed > 0 then 'complete scan, images left undestroyed'
       else 'complete scan, no eligible image left: confirm the sample'
     end as result,
     twice.upload_pages <= capacity.upload_pages
       and twice.copy_pages <= capacity.copy_pages as room_to_double,
     capacity.upload_pages * 500 as uploads_per_run,
     capacity.copy_pages * 500 as copies_per_run
   from request
   left join answer on answer.id = request.request_id
   left join lateral (
     select runs.*, counts.*
     from public.submission_image_cleanup_runs as runs
     cross join lateral (
       select runs.uploads_undestroyed + runs.copies_undestroyed as undestroyed,
         runs.uploads_destroyed + runs.copies_destroyed
           + runs.uploads_undestroyed + runs.copies_undestroyed as candidates
     ) as counts
     where runs.id = (answer.body ->> 'run_id')::bigint
   ) as run on true
   left join lateral (
     select run.ended_at is not null
       -- pg_net records the time of the request, or in other versions of the answer.
       and run.started_at between answer.created - interval '160 seconds'
         and answer.created + interval '160 seconds'
       and answer.body @> (
         to_jsonb(run) - array['id', 'started_at', 'ended_at', 'listing_capacity',
           'candidates', 'undestroyed']
       ) as run
   ) as same on true
   -- The times of this scan, and the pages of one with twice the images. No row
   -- when a time is missing or impossible: then there is no estimate.
   left join lateral (
     select start_ms,
       uploads_ms / uploads_pages as upload_page_ms,
       copies_ms / copies_pages as copy_page_ms,
       greatest(ceil(run.uploads_listed * 2 / 500.0), uploads_pages * 2 - 1) as upload_pages,
       greatest(ceil(run.copies_listed * 2 / 500.0), copies_pages * 2 - 1) as copy_pages
     from jsonb_to_record(answer.body) as scan(
       start_ms numeric, uploads_pages numeric, uploads_ms numeric,
       copies_pages numeric, copies_ms numeric, duration_ms numeric
     )
     where same.run and run.complete
       and start_ms >= 0 and uploads_ms > 0 and copies_ms > 0
       and start_ms + uploads_ms + copies_ms <= duration_ms
       and uploads_pages between greatest(1, ceil(run.uploads_listed / 500.0)) and 50
       and copies_pages between greatest(1, ceil(run.copies_listed / 500.0)) and 50
   ) as twice on true
   -- The function starts a page of uploads only in the first 30 seconds of the
   -- run, and one of copies, which come after, only in the first 60.
   left join lateral (
     select least(50, greatest(0,
         ceil((30000 - twice.start_ms) / twice.upload_page_ms)
       ))::integer as upload_pages,
       least(50, greatest(0, ceil((60000 - twice.start_ms
         - twice.upload_pages * twice.upload_page_ms) / twice.copy_page_ms
       )))::integer as copy_pages
     where twice.start_ms is not null
   ) as capacity on true;
   ```

   - **`not verified` says nothing about the images**, also when an earlier or a
     concurrent run succeeded: the request may have been refused, or its run may
     still be going. `HTTP 401` is a secret that differs between the function
     and Vault. Wait 150 seconds, find the cause and send another request.
   - `blocked, nothing destroyed`, followed by the reason, is a destructive
     request that sent no destroy,
     because its scan was not complete or its sample was not a candidate. The
     scan itself can be complete: `complete` is about the coverage, `blocked`
     about the authorization. It never allows step 3.7.
   - `incomplete scan` is not coverage: images that it did not list are not in
     the counts. Read the function's log. `reference_check` can be an ambiguous
     reference: repeat the preflight of step 1.4.
   - A complete scan proves that both prefixes were listed and every reference
     was checked. It never proves that an image was destroyed. Images that no
     longer existed count as destroyed, and in a dry run the candidates count as
     undestroyed.
5. Record in the PR the result, the counts per prefix, `uploads_per_run`,
   `copies_per_run`, `room_to_double`, and that the destroyed counts are zero and the images are still in the Cloudinary
   console.
6. **`room_to_double` must be true**, with a complete scan. It says whether twice
   the images of today, in whole pages, would still be listed in full: each
   prefix has 50 pages at most, the last page of the uploads must start within 30
   seconds from the start of the run, and the last one of the copies within 60,
   after the start of the function and all the uploads. An empty prefix still
   costs one page. Example: 1,000 uploads in two pages of 10 seconds become four
   pages, and the fourth cannot start: it is false, however fast the copies are.
   - **False:** task 5.3 cannot start. Repeat the dry run at another time if a
     page was slow; otherwise the split of the prefixes described in the design
     comes first. Do not raise the limits: the time and the hourly allowance are
     shared with the rest.
   - **Empty:** not verified. The scan was not complete, or its times are missing
     or impossible, for example from an earlier version of the function. Task 5.3
     cannot start either.

   **It is an estimate, not a guarantee.** It uses the average page of one scan,
   and twice the images is its whole margin: for more images, or for pages that
   get slower. It does not cover the time of the checks and of the destroys, nor
   whether 100 Admin API calls are left at that hour. What protects a later run
   is that a scan that does not fit is recorded as incomplete, and that the status
   check finds it.
7. Compare the candidates with what is expected before going on. An unexpectedly
   high count is a reason to stop.

## 3. Enable destruction (task 5.3)

Only after a satisfactory dry run and an explicit authorization. **The first
destructive run makes the release forward-only**, see Rollback. **It destroys
every candidate, not only the sample**: the sample is only the image on which
the destruction is proved. So do not send it without one.

1. Take the sample: the upload `late` of step 1.8 (or `fresh`), once it is older
   than 48 hours, however much older. Define:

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
   http_status() { curl -sS -o "${2:-/dev/null}" -w '%{http_code}' "${@:3}" "$1"; }
   sample_in_cloudinary() { # <file for the answer>: the HTTP status of the Admin API
     local id="${SAMPLE_SECURE_URL##*/}"
     http_status "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME:?}/resources/image/upload/content_submissions/${id%.*}" \
       "$1" -u "${CLOUDINARY_API_KEY:?}:${CLOUDINARY_API_SECRET:?}"
   }
   sample_current() { # still the image that the test uploaded, in this cloud, and old enough
     rm -f "${evidence:?}/sample-current.json"
     [ "$(sample_in_cloudinary "$evidence/sample-answer.json")" = 200 ] &&
       jq -e --arg cloud "${CLOUDINARY_CLOUD_NAME:?}" --slurpfile uploaded "$evidence/$sample.uploaded.json" '
         def identity: [.asset_id, .public_id, .version, .created_at];
         select((identity | all(. != null)) and identity == ($uploaded[0] | identity) and
           ([., $uploaded[0]] | all(.secure_url | startswith("https://res.cloudinary.com/\($cloud)/"))) and
           (.created_at | fromdate) < now - 48 * 3600) |
         {public_id, created_at}' "$evidence/sample-answer.json" > "$evidence/sample-current.json"
   }
   sample_images() { sample_current && jq -c '[.]' "$evidence/sample-current.json"; } # for the eligibility
   sample_request() { # <dry run, true or false>: the body of the request
     local digest
     sample_current && digest="$(jq -j .public_id "$evidence/sample-current.json" | sha256sum)" &&
       jq -c --argjson dry_run "${1:?}" --arg digest "${digest%% *}" \
         '{dry_run: $dry_run, sample: {created_at, public_id_sha256: $digest}}' "$evidence/sample-current.json"
   }
   sample_present() {
     local url
     rm -f "${evidence:?}/sample-present.txt"
     sample_urls > "$evidence/sample-urls.txt" && sample_current || return
     while read -r url; do
       [ "$(http_status "$url")" = 200 ] || return
     done < "$evidence/sample-urls.txt"
     date -u +%FT%TZ > "$evidence/sample-present.txt" && echo present
   }
   sample_gone() { # only after sample_present: an image never seen proves nothing
     [ -s "${evidence:?}/sample-present.txt" ] && sample_urls > "$evidence/sample-urls.txt" || return
     [ "$(sample_in_cloudinary /dev/null)" = 404 ] || return
     deno run --allow-read --allow-write --allow-net=res.cloudinary.com \
       supabase/tools/audit_image_metadata.ts --retired \
       "$evidence/sample-urls.txt" "$evidence/sample-report.json" | tee /dev/stderr |
       jq -e '.total == 3 and .verified' > /dev/null &&
       date -u +%FT%TZ > "$evidence/sample-gone.txt" && echo gone
   }
   ```

   `sample_images` prints what Cloudinary says now, and only when the image is
   the same instance that the test uploaded: `asset_id`, name, version, date and
   cloud. If it prints nothing, the image is missing, too recent, or was
   uploaded again under the same name. Then check it, with that line:

   ```sql
   -- sample eligibility
   select public_id from public.unreferenced_submission_images(
     '<output of sample_images>'
   );
   ```

   **Without an eligible sample, wait.** If it is missing, run
   `prepare fresh && upload fresh && submit fresh` and start again from the dry
   run after 48 hours. Never lower a grace period, change a `created_at` or
   delete a reference to obtain one. Task 5.3 stays open and nothing is
   scheduled meanwhile.
2. Repeat, on the same day as the destructive run:
   - the preflight of step 1.4, which returns no row;
   - the dry run of step 2.3, with the output of `sample_request true` in place
     of `{"dry_run": true}`, and its result with step 2.4. It must be a complete
     scan with `room_to_double` true, not empty, and **`sample` = `candidate`**.

   The eligibility of step 1 is about one image alone; only `candidate` proves
   that the scan found it. With `not_listed` or `not_candidate`, stop. The run
   compares a digest, so no name reaches the logs. Look at the counts again:
   they are what the next request destroys. Check that step 1.11 is recorded; if
   it is not, do it now with the current time.
3. Run `sample_present`. Go on only when it prints `present`: the Admin API has
   the same image, and all three delivery forms answered 200, which also puts
   them in the CDN.
4. Send the request of step 2.3 once, with the output of `sample_request false`
   as its body, and read its result with step 2.4 and its own `request_id`. The
   function looks for the sample again, before the first destroy. If the result
   starts with `blocked, nothing destroyed`, no destroy was sent, the release is not
   forward-only yet and nothing is scheduled: find the cause and start again
   from step 1.
5. Confirm the destruction. All of this is needed:
   - the run of that request has `dry_run` false, `blocked` false, `sample` =
     `candidate` and the result
     `complete scan, no eligible image left: confirm the sample`. The counts
     alone prove nothing about the sample: they include images that Cloudinary
     did not find;
   - `sample_gone` prints `gone`: the Admin API answers 404, and so do the three
     delivery forms (`total` 3 and `verified` true). A redirect, an error or a
     form still served is not a removal. The sample existed just before and
     nothing else destroys images, so this run removed it. The CDN took about 15
     seconds in task 1.7: repeat for a few minutes at most.

   Otherwise the activation is **not verified**: schedule nothing, find the
   cause and send the request again. If the sample is gone without this
   evidence, take a new one as in step 1. Unless the run was blocked, the release
   is forward-only already.
6. Record in the PR the counts, and that the sample was confirmed as removed and
   no longer delivered. Do not record its name.
7. Only after step 5 is confirmed, schedule the daily run, with the `id` of the
   run of step 4, and record the time of `select clock_timestamp()` right after
   it. **No row in the answer means that nothing was scheduled**: that run was
   dry, blocked, incomplete, or destroyed nothing or not everything. A row does
   not replace step 5, which the database cannot see. Running this again updates
   the same job. Only the cron sends `"mode": "scheduled"`: never do it by hand.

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
         body := '{"dry_run": false, "mode": "scheduled"}'::jsonb,
         timeout_milliseconds := 150000
       ) as request_id;
     $cleanup_command$
   )
   from public.submission_image_cleanup_runs as run
   where run.id = <id of the run>
     and not run.dry_run and not run.blocked
     and run.complete and run.ended_at is not null
     and run.uploads_destroyed > 0
     and run.uploads_undestroyed + run.copies_undestroyed = 0;
   ```

8. The next day, prove that the cron itself ran after that time. The run of step
   4, or any other sent by hand, does not count:

   ```sql
   -- scheduled run
   select start.start_time as cron_started_at, run.*,
     case
       when job.jobid is null then 'not verified: no job'
       when not job.active then 'not verified: the job is not active'
       when start.runid is null then 'not verified: the cron has not started since then'
       when start.status <> 'succeeded' then 'not verified: the cron statement failed'
       when run.id is null then 'not verified: no run recorded for that start'
       when run.ended_at is null or not run.complete then 'incomplete scan'
       when run.uploads_undestroyed + run.copies_undestroyed > 0
         then 'scheduled run verified, images left undestroyed'
       else 'scheduled run verified'
     end as result
   from (select '<time of the activation>'::timestamptz as activated_at) as given
   left join cron.job as job on job.jobname = 'cleanup-submission-images'
   left join lateral (
     select * from cron.job_run_details
     where jobid = job.jobid and start_time > given.activated_at
     order by runid desc
     limit 1
   ) as start on true
   left join lateral (
     select * from public.submission_image_cleanup_runs
     where mode = 'scheduled' and not dry_run
       and started_at between start.start_time and start.start_time + interval '5 minutes'
     order by id
     limit 1
   ) as run on true;
   ```

   `succeeded` there is only the statement that queues the request: without a
   run the function may have refused it, for example for another secret. Task
   5.3 stays open until the result is `scheduled run verified`. Then a day
   without eligible images is normal.

## Status check, at least weekly

It reads the run table, so it also finds a job that no longer runs. Dry and
blocked runs do not count, and neither do runs sent by hand for the first
condition: they would hide a cron that stopped.

```sql
-- status check
with runs as (
  select *, uploads_undestroyed + copies_undestroyed as undestroyed
  from public.submission_image_cleanup_runs
  where not dry_run and not blocked
)
select
  not exists (
    select 1 from runs
    where complete and mode = 'scheduled' and started_at > now() - interval '3 days'
  ) as no_complete_scheduled_run_in_three_days,
  (
    select count(*) = 2 and bool_and(undestroyed > 0)
    from (select undestroyed from runs where complete order by id desc limit 2) as latest
  ) as undestroyed_in_two_complete_runs,
  coalesce((
    select greatest(uploads_listed, copies_listed) * 2 > listing_capacity
    from runs order by id desc limit 1
  ), false) as over_half_of_listing_cap;
```

Each `true` is an incident:

- **No complete scheduled run in three days**, or **undestroyed images in two
  consecutive complete runs:** find the cause in the function's log, the query
  of step 3.8 and Cloudinary's status. A row without `ended_at` is a run that
  was interrupted; `reference_check` in the log can be a new ambiguous
  reference, found by the preflight of step 1.4. Then send the destructive
  request by hand until a complete run leaves nothing undestroyed. The first
  condition ends only with a run of the cron. Repeated and overlapping runs
  never remove an associated photo. They can remove a photo that someone has
  just uploaded again, see
  [What a late destroy can reach](#what-a-late-destroy-can-reach).
- **Over half of the listing cap**, or runs that stay incomplete because a
  prefix does not fit: split both prefixes by first hexadecimal digit, described
  in the design, before the cap is reached. Every run starts again from the
  beginning of each prefix, so repeating it recovers only what the images
  destroyed meanwhile leave free: images that are all kept stay in front, and
  what is after them is never reached.

### What a late destroy can reach

Cloudinary destroys by name, and the name of an upload is the hash of its file.
A destroy whose answer was lost, or of an overlapping run, can take effect after
the same photo was uploaded again. The 48 hours of grace belong to the image
that the run listed, not to the new one.

- **Never at risk:** the photos of submissions and of the site. They are copies,
  whose names are never used twice.
- **At risk:** a new upload, for the seconds until its submission copies it.
  Nothing is saved then, and the answer depends on what is certain:
  - `ASSET_UNAVAILABLE` (409) only when Cloudinary confirmed that the upload does
    not exist. The Public form stays as it is, and the user sends it again,
    which uploads the photo again. The Admin app does it by itself once for each
    photo and Save; after a second refusal it keeps the file and stops, and a
    new Save is needed;
  - `ASSET_COPY_UNAVAILABLE` (503) when that is not certain, for example without
    Admin API calls left. Nothing is lost, and it is sent again later.

  It can happen again on the next attempt, with the same way out.

No check before the destroy can prevent it. Only a destroy bound to one instance
could, and the one that Cloudinary documents, by `asset_id`, failed on this
account in task 1.2.

## Rollback

**The first destructive run took place on 2026-12-29, so the release is
forward-only.** The items about reverting before that run are only a record.

- **The cleanup** can be stopped at any time and leaves nothing to reconcile:

  ```sql
  select cron.unschedule(jobid)
  from cron.job
  where jobname = 'cleanup-submission-images';
  ```

- **Already before the first destructive run**, an Admin association may have
  committed a copy whose answer was lost. Only its replay recovers it, and an
  earlier version cannot read it: the function from before this change demands
  the URL and the size of the upload in the answer, and so does the earlier
  Admin app. So never go below this set, whatever else is reverted:
  - the first migration, `20261227100000`, which finds the copy by its receipt;
  - `admin-content-submissions` with the copy step (task 3.3);
  - the Admin app with task 4.1.

  A redeployed earlier function answers an error to each of these replays, and
  never the photo: put the set back and retry, without adding the photo by hand.
  Public submissions keep their replay with either version.
- **Before the first destructive run**, the second migration can still be
  reverted, by a new migration that restores `add_submission_assets` as the
  first one defines it. It lets uploads be stored again; it does not make the
  earlier functions or apps compatible with the copies already associated.
- **The corrections of task 5.4** can be reverted one function at a time, with
  the migration left in place: it only adds. Suspend the importer first, or its
  images have no record. The earlier cleanup records its runs as `manual`, so
  the scheduled run is not verified with it, and it destroys without checking
  its sample: never send it a destructive request.
- **After it, never.** Do not accept uploads again, not even for a moment and
  not even with the cleanup stopped: a destroy already sent can still take
  effect and reach an image that a new row references. For the same reason, do
  not redeploy the functions from before this change. Fix a faulty copy step
  forward; until the fix, submissions with photos fail without losing data.
- Never restore an image with personal metadata.
