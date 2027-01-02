# Historical image replacement runbook

One session of the operator, for the tasks 5 to 9 of the
[`replace-historical-images`](../../openspec/changes/archive/2026-12-31-replace-historical-images/tasks.md)
change: copy each historical photo without its metadata, move the rows to the
copy, then destroy the original. The
[design](../../openspec/changes/archive/2026-12-31-replace-historical-images/design.md) says why.

**A destroyed original cannot be recovered.** Every command with `--execute`
changes production and needs its own authorization by the owner:

- the authorization to replace the last reference of an **upload** is also the
  consent to its destruction: the scheduled cleanup destroys an upload that no
  row uses, without asking the tool;
- the authorization to replace is not one to `retire`.

Never commit or paste in an issue or a PR an image, a URL, an image name, a row
ID, a credit, the manifest, the extract or a secret. Counts, codes, times and
the plan ID are enough, and are all that the tool prints.

## Requirements

- `bash`, `deno`, `exiftool`, `convert` of ImageMagick 6 with HEIC, `jq` and
  `psql`, on a machine that stays on for the session.
- A checkout of the commit that was reviewed, without local changes.
- Two private folders **on different volumes**, both outside every repository
  and every synchronized folder. They hold the only copies of the originals
  once they are destroyed.
- The database connection of the owner of the tables, and the Cloudinary
  credentials of the environment. Read them from the password manager into the
  shell: never write them in a file or on a command line.

All commands run in one `bash` session, from the root of the repository. In a
new session, run this block again:

```sh
# historical commands
first="${first:?set a private folder on one volume}"
second="${second:?set a private folder on another volume}"
project="${project:?set the project ref of production}"
for folder in "$first" "$second"; do
  mkdir -p "$folder" && chmod 700 "$folder"
  ! git -C "$folder" rev-parse 2> /dev/null || echo "choose a folder outside every repository"
done
[ "$(stat -c %d "$first")" != "$(stat -c %d "$second")" ] || echo "choose two different volumes"
for tool in convert deno exiftool jq psql; do
  command -v "$tool" > /dev/null || echo "missing: $tool"
done
convert -list format | grep -q 'HEIC.* r' || echo "missing: HEIC in ImageMagick"
for name in SUPABASE_DB_URL CLOUDINARY_CLOUD_NAME CLOUDINARY_API_KEY CLOUDINARY_API_SECRET; do
  [ -n "${!name:-}" ] || { read -rsp "$name: " "${name?}" && echo; }
  export "${name?}"
done
historical() { # a command, then its options
  TMPDIR="$first" deno run --no-prompt --allow-env --allow-sys=osRelease \
    --allow-read --allow-write="$first,$second" --allow-run=exiftool,convert \
    --allow-net="$(historical_hosts)" \
    supabase/tools/replace_historical_images.ts "${1:?}" "$first" "$second" \
    --project "$project" "${@:2}"
}
historical_hosts() { # Cloudinary, its networks and the host of the database
  local database="${SUPABASE_DB_URL##*@}"
  echo "api.cloudinary.com,res.cloudinary.com,resa.cloudinary.com,resc.cloudinary.com,resf.cloudinary.com,${database%%[/?]*}"
}
open_entries() { # private: entry, holder, rows, problem and reason to look, of what still has its original
  jq -r '.body.originals[] | . as $original | .holders[] |
    select([.rows[] | select(.removed | not) | .new_url] | any(. == null)) |
    [.entry, .key, (.rows | map(.table) | join(",")), .problem,
      ($original.blocked + $original.look_at | join(","))] | @tsv' "$first/manifest.json"
}
```

`SUPABASE_DB_URL` is the direct or the session pooler connection of the project,
as `postgresql://…`. The tool refuses the connection of another project.

Every command prints JSON on success. A command that stops prints
`stopped: <code>` and ends with 1; [What to do for each stop](#what-to-do-for-each-stop)
has every code. `plan`, `accept` and `check` change nothing outside the two
folders. `replace` and `retire` only report without `--execute`.

## 1. Preflight (task 5.1)

1. Record the commit and the versions of the tools, and that backups are still
   disabled or, if they are not, until when one from before the session is kept.
2. Read the [status check](submission_image_hygiene_runbook.md#status-check-at-least-weekly)
   of change 2A: each answer must be `false`.
3. Read the window. The tool reads it by itself before every replacement and
   every destroy; this tells how much time is left:

   ```sql
   -- cleanup window
   with job as (
     select active,
       regexp_match(schedule, '^([0-9]{1,2}) ([0-9]{1,2}) \* \* \*$')::int[] as at,
       coalesce(current_setting('cron.timezone', true), 'GMT') in ('GMT', 'UTC') as utc
     from cron.job where jobname = 'cleanup-submission-images'
   ), today as (
     select active and utc and at is not null as daily,
       (date_trunc('day', now() at time zone 'UTC')
         + make_interval(hours => at[2], mins => at[1])) at time zone 'UTC' as start
     from job
   ), schedule as (
     select daily,
       case when start <= now() then start else start - interval '1 day' end as last_start,
       case when start <= now() then start + interval '1 day' else start end as next_start
     from today
   ), last_run as (
     select id, started_at, complete and ended_at is not null as ended
     from public.submission_image_cleanup_runs
     where mode = 'scheduled' and not dry_run
     order by id desc limit 1
   ), verdict as (
     select schedule.next_start,
       case
         when schedule.daily is not true then 'job_not_active'
         when last_run.ended is not true or last_run.started_at < schedule.last_start
           then 'last_run_not_complete'
         when exists (
           select 1 from public.submission_image_cleanup_runs as run
           where run.id <> last_run.id and run.started_at > now() - interval '10 minutes'
         ) then 'other_run_recent'
         when schedule.next_start < now() + interval '30 minutes' then 'next_start_close'
         else 'open'
       end as reason
     from (select 1) as always
     left join schedule on true
     left join last_run on true
   )
   select reason = 'open' as open, reason, next_start from verdict;
   ```

   `open` means: the job is active every day, its last scheduled run is complete,
   no other run started in the last 10 minutes, and the next one starts in more
   than 30. Start after the run of the day, at 03:20 UTC, to have about 22 hours.
   Never send a cleanup by hand during the session, and do not change its job.
4. Check the delivery networks, or no retired URL can be closed for certain.
   - The DNS of `res.cloudinary.com`, asked for several countries (for example
     through the public resolvers of different regions), must name only Akamai,
     Cloudflare and Fastly.
   - Each network must share its cache with its own host name. Use the public
     sample image, never one of ours, with a transformation that nobody used:

     ```sh
     # delivery networks
     shared_cache() { # resa, resc or resf
       local host="${1:?}.cloudinary.com" path i
       path="demo/image/upload/w_$((RANDOM % 900 + 100)),h_$((RANDOM % 900 + 100)),c_fill/sample.jpg"
       curl -fsS -o /dev/null "https://$host/$path" && sleep 2
       for i in 1 2; do
         curl -fsS -o /dev/null -D - --connect-to "res.cloudinary.com:443:$host:443" \
           "https://res.cloudinary.com/$path" | grep -i '^server-timing'
       done
     }
     for network in resa resc resf; do echo "$network"; shared_cache "$network"; done
     ```

     Each answer must begin with the `cld-` metric of its own network and say
     `hit`. The tool expects `cld-akam…` for `resa`, `cld-cloudflare` for `resc`
     and `cld-fastly` for `resf`. **The name for Akamai comes from the
     documentation and was never seen from Europe:** if it is another, every URL
     stays open, and the tool has to be corrected first.
   - With any other network, stop: the tool has to learn to ask it.

## 2. Plan (tasks 5.2 and 5.3)

```sh
historical plan
```

It reads every row, lists the whole account, downloads each referenced image
once, and saves the originals. It changes nothing remote.

1. Compare the counts with those of the design and explain each difference:
   `references` = `hotlinks` + `in_scope`; `rows` are those to replace, in
   `holders` groups, on `originals` images.
2. Read `blocked`. Those originals and their rows stay as they are, and keep the
   change open: find the cause now. `text` and `import` can be solved in the
   database, and a new `plan` clears them; the others need a decision of the owner.
   `new_hotlinks` are URLs of other sites that no earlier `plan` had. Read them in
   `hotlinks` of `manifest.json`, privately: `check` accepts them after this plan.
3. Read `plan_used_percent`: the session needs the bandwidth of a few thousand
   requests and up to one transformation for each copy.
4. **Record `plan_id` and the counts in #69, before any `--execute`.** `check`
   accepts only this ID. It is the only protection against the
   [loss of both folders](#loss-of-both-folders).
5. Check that both folders have the same files, and that the extract has every
   original:

   ```sh
   digests() { (cd "${1:?}" && find . -type f ! -name lock ! -name compare.tsv ! -name exceptions.json \
     -exec sha256sum {} + | sort -k2); }
   diff <(digests "$first") <(digests "$second") && echo "same files" &&
     jq '.originals | length' "$second/provenance.json"
   ```

`plan` can run again at any time. Then it is a **refresh**: it keeps the ID, adds
new rows and originals, and never drops one.

## 3. Replace (tasks 6.1 to 6.4)

`historical replace` reports how many entries are `open`, `replaced`, `removed`,
`changed`, `refused` or `blocked`. An entry is one submission, or the catalogue,
for one original.

1. **One entry first.** Choose one with published media, and then one of a
   rejected submission, from the private list of `open_entries`:

   ```sh
   open_entries | less
   historical replace --execute --entry <entry>
   ```

   Look at the rows, and at the photo in the app after a Sync, on a device that
   had the old one.
2. **All that need no person**, one at a time, until nothing more is `open`
   except what waits:

   ```sh
   historical replace --execute
   ```

3. **The pairs for a person.** With `to_compare` above 0, the same command has
   stopped at a group of at most five, and makes nothing else until you decide.
   Their copies can be used for 55 minutes. `compare.tsv` in the first folder has
   a line for each pair, with why it needs you and its two files:

   ```sh
   cat "$first/compare.tsv"
   ```

   Open each `original_file` and `copy_file` side by side, at full size, in a
   viewer that applies colour profiles. Look at skin, sky and saturated colours,
   clipped highlights, orientation, transparency, every frame of an animation,
   and that it is the same photo.
   - **Delete the line** of each pair that is wrong. Change nothing else.
   - Then accept the lines that are left, with their number, which can be 0:

     ```sh
     historical accept --compared "$first/compare.tsv" --count <lines left, without the first>
     historical replace --execute
     ```

   The pairs whose line is missing are refused: their rows keep the original, and
   the entry stays open. The second command writes the accepted ones and prepares
   the next group. Repeat until `to_compare` is 0. A copy that got too old is
   made again, and you compare the new one.
4. **Refresh**, and replace what is new, such as the media of a promotion made in
   the meantime:

   ```sh
   historical plan
   historical replace --execute
   ```

   Every entry must be `replaced` or `removed`, or have a recorded reason.

A `refused` entry is tried again only by `replace --execute --entry <entry>`,
after its cause is known. Without that, it stays on its original and the change
stays open.

**Do not start the next section while an entry can still be replaced.** The
photos stay visible to every app that synchronizes; an app that does not, shows a
missing photo from the destroy to its next Sync, at most three days. Record how
many `media` rows changed.

## 4. Retire (tasks 7.1 to 7.3)

```sh
historical retire
```

It reports, for each original, `ready` or what its gate still lacks.

1. **The pilot**, with the authorization to destroy:

   ```sh
   historical retire --execute
   ```

   Until the pilot is closed, a run sends the destroy of **one root image and one
   upload only**, then stops. If it ends with `pilot_open`, run it again later: it
   only looks and asks again. If a URL of the pilot does not close within a few
   hours, stop here: no row uses the originals any more, so nothing breaks. See
   [An open URL](#an-open-url).
2. **The others**, with `"pilot_closed": true` and their own authorization: the
   same command destroys all the originals that are `ready`, in batches of 20.
3. **The last pass.** The same command, again, only asks for the URLs still open.

`pilot_open` with `named_in_text`, `holders_open` or another point of the gate
means that no original of one kind is ready: solve that first.

## 5. Check and dispose (tasks 8 and 9)

```sh
historical check --plan-id <the ID recorded in #69>
```

It trusts nothing that was recorded: it reads the rows, the account, every
retired URL and every referenced image again. **Only `"accepted": true` satisfies
invariant 19.** Otherwise `exceptions` has the codes, and `exceptions.json` in the
first folder what each is about. The change then stays open. Record the counts
and the codes, never that file.

On the day on which `check` accepts:

```sh
# dispose of the private files
for folder in "$first" "$second"; do
  rm -rf "${folder:?}"/{originals,copies} "$folder"/{manifest.json,compare.tsv,exceptions.json,lock}
  ls -A "$folder"
done
```

Only `provenance.json` must be left. If an exception stays open instead, keep both
folders whole until it is closed.

`provenance.json` is personal data. The owner keeps it privately, and deletes it
when change 3 has decided on those rows and no database backup from before the
closure is left, **by 31 March 2027 at the latest** unless a recorded review sets
another date. Until then a deletion request covers it too. A field in it, or no
field, is not a permission.

## Interruption and resuming

The tool can stop at any point: with Ctrl-C, a crash, a lost connection or an
empty allowance. **Run the same command again.** It reads the rows and the account
first and never repeats a destroy blindly:

- a copy that was not used within 55 minutes is abandoned. No row uses it, and
  the cleanup destroys it after 24 hours;
- after a lost answer of the database, the rows say whether it was committed;
- after a lost answer of a destroy, the name is looked up for five minutes. Only
  if the same image is still there, and the whole gate holds again, one new
  destroy is sent.

If the session ends before the next cleanup and entries are left, nothing is
lost: go on another day, after its run. Keep both folders.

## What to do for each stop

| Code | What it means and what to do |
|---|---|
| `usage` | A wrong option: nothing ran |
| `missing_…`, `database_of_another_project`, `wrong_target` | The credentials, the project and the folders are not of the same environment |
| `workspace_missing`, `workspace_not_private`, `folders_not_separate` | Both folders must exist with mode 700, and neither can be in the other |
| `workspace_in_use` | Another command is running on these folders. A crash frees them |
| `folder_incomplete`, `manifest_missing` | One folder lost its files: check that the right volumes are mounted, then `plan` restores it from the other. If neither has them, see [Loss of both folders](#loss-of-both-folders) |
| `saved_file_missing`, `saved_file_damaged` | A saved original is lost in one folder: `plan` restores it from the other. If it is lost in both, `plan` blocks that original as `saved_file`: it must not be destroyed |
| `folders_not_empty` | No manifest is left, but other files are: they can be the only copies. Never delete them for a new plan. See [Loss of both folders](#loss-of-both-folders), and use two new folders. Only if no `plan_id` was ever recorded in #69 **and** neither folder has `copies` or `provenance.json`, they are of a first `plan` that did not end: nothing was changed, so delete `originals` in both and repeat |
| `folders_differ` | The folders differ by more than one write: one is an old copy. Find out which has the later `counter` and why; move the other away as a whole, then `plan`. The same if a folder is of another plan. Never mix their files |
| `manifest_corrupt`, `manifest_incompatible`, `manifest_unreadable` | Move that manifest away, never edit it, then `plan` restores it from the other folder |
| `counts_differ` | The rows and their counts do not agree. Repeat; if it stays, stop |
| `reference_ambiguous`, `reference_to_another_account` | A row has a URL that does not tell its image. Find it with the preflight of step 1.4 of the 2A runbook, and solve it before anything else |
| `reference_not_stored` | A row names an image that does not exist. Find out what removed it |
| `version_differs`, `identity_changed` | The image behind a name is not the one of its URL, or not the one planned. Somebody changed it: stop, and find out who |
| `copy_not_clean` | A copy of change 2A is not clean: a defect of 2A, to report before going on |
| `original_not_read`, `copy_not_read` | A download failed. Repeat |
| `cleanup_window_…` | Not in the window. The code says why and `next_start` when the cleanup starts. `next_start_close`: go on after that run. `other_run_recent`: wait 10 minutes. The others: handle the cleanup first, with the 2A runbook |
| `allowance_low`, `allowance_used` | The Admin API calls of this hour are used up, or fewer than this step needs plus 200 for the app. Repeat after `renews_at` |
| `cloudinary_…`, `copy_…` | Cloudinary refused or did not answer. Repeat; for a repeated `http_401` check the credentials, for others the status page of Cloudinary |
| `entry_missing`, `entry_not_replaced` | The number is not an entry, or it has no copy to correct |
| `copy_missing` | The copy to correct is not on Cloudinary any more: stop, a row names it |
| `list_missing`, `list_not_recognized`, `count_mismatch`, `pairs_mismatch` | Nothing was accepted. `replace` without options does not write the list: run `replace --execute` for a new one, and compare again |
| `… network_not_saved` | After the reason of the stop: an answer also named a delivery network that the tool does not know, and that could not be recorded. Before you repeat the command, repair the folders if they are damaged, and do the check of the delivery networks of [section 1](#1-preflight-task-51) again: a network that is not `resa`, `resc` or `resf` stops the session until the tool knows it |
| `unexpected …` | Not foreseen, and nothing private is printed. After `PostgresError` comes the code of the database: `42501` is a missing permission, and nothing was written. The same command can run again, but understand it before a second attempt with `--execute` |

Among the `outcomes` of `replace` and `retire`:

| Code | What to do |
|---|---|
| `references_changed` | A promotion, an Admin or another text changed the references. Nothing was written: `plan`, then `replace`. In a correction `plan`, then the same `--correct` again: a plain `replace` never moves its rows |
| `copy_too_old`, `copy_already_used`, `copy_name_refused` | The copy was not used. Repeat for a new one |
| `copy_not_clean`, `size_changed`, `frames_changed`, `refused_by_person` | The copy is not the same photo. Its entry stays open: `--entry` makes another |
| `outcome_unknown` | No answer, or a lock held for too long: the next run reads the rows |
| `needs_person` | It goes with the next group |
| `holders_open`, `referenced`, `named_in_text`, `blocked`, `urls_missing`, `saved_file`, `cleanup_window` | The original is not ready, and is not destroyed |
| `copy_too_recent` | A superseded copy: repeat one hour after it was made |
| `identity` | Its name holds another image or version: it is never destroyed. Find out who changed it |
| `destroy_refused`, `still_stored` | The original still exists. Find the cause, then repeat |

`database_…` is a rule of the database that refused the new values of that entry:
it stays open, and `--entry` tries again after the cause is known.

`never_served` of `retire` counts the URLs that already did not answer with the
image before the destroy: for them a 404 proves less. Record it with the counts.

Among the `exceptions` of `check`:

| Code | What to do |
|---|---|
| `plan_id_differs` | Not the plan of #69. Stop: see [Loss of both folders](#loss-of-both-folders) |
| `inventory_…`, `audit_total` | The rows cannot be read as a whole: the code is the one of the first table. Repeat if it can be a change in between |
| `rows_not_replaced`, `extract_url_missing` | A row has another image than the recorded one: `plan`, then `replace` |
| `copy_refused`, `copy_not_accepted` | A row has a copy that is wrong or that nobody accepted: [A wrong copy](#a-wrong-copy-after-its-replacement) |
| `upload_referenced`, `reference_not_stored` | A new row has the name of an upload, or of no image. Find out who wrote it |
| `original_stored`, `original_referenced`, `original_named_in_text`, `url_open` | Not retired yet: `retire`, and [An open URL](#an-open-url) |
| `blocked_…` | The reason of section 2, step 2 |
| `network_unknown` | See `unknown_networks` in [An open URL](#an-open-url) |
| `saved_file_missing`, `extract_missing` | A folder lost a file: `plan` restores it from the other |
| `audit_…` | A referenced image is not clean or could not be read. Repeat. If a copy stays not clean, it is [wrong](#a-wrong-copy-after-its-replacement); another image is new, and `plan` finds it |
| `hotlink_not_reviewed` | A new URL of another site: `plan`, then look at it as in section 2 |

## An open URL

A retired URL closes only with a 404, or a proven reuse, on every network. While
one is open:

- run `retire --execute` again after some hours. No second destroy is sent for
  it, because nothing is left to destroy;
- an upload name that is used again and cannot be proved ends by itself: nothing
  can reference the new image, so the cleanup destroys it after 48 hours;
- if it is still served after a day, ask Cloudinary's support to invalidate that
  exact URL, privately;
- `unknown_networks` above 0 means that a network answered that the tool cannot
  ask. No URL closes, not even later, until the tool knows it.

## A wrong copy after its replacement

Never write an old URL back. Before the first destroy the original still exists,
and after it the saved file is the only source, but the way is the same.

**If you did not see the end of a second run of `--correct`, look at the entry in
`manifest.json` before any of these commands**: when its rows already have the new
copy as `new_url`, it is done, and another `--correct` would refuse the good copy.

```sh
historical plan
historical replace --correct <entry> --execute
# compare the new pair and accept it, as in section 3
historical replace --correct <entry> --execute
```

The first run makes a new copy from the saved file and changes no row. The second
one moves every row of the wrong copy, also the media of a later promotion, which
`plan` finds. The wrong copy was
already delivered, so `retire --execute` destroys
it like an original, one hour after it was made, and `check` stays open until its
URLs are closed. `manifest.json` has the entry of a row: search it by its URL.

## Loss of both folders

This is an incident that a new plan **cannot** close: the rows then show only
clean copies, while an original can still be public, and nothing tells it from the
other images of the account. `check` refuses the new ID.

1. Stop, and record in #69 that the private record is lost, with the time.
2. Look for the files first: a detached volume, a copy of the disk.
3. Otherwise rebuild the list of the lost entries from an independent source, such
   as a database backup from before the session: old URLs, row IDs and names.
   Compare it with the counts recorded in #69.
4. A new `plan`, in two new folders, can still replace the references that are left. For each rebuilt
   entry, every old URL must answer 404 on each network, and its name must be
   absent from a complete listing.
5. Record as lost the rights evidence and the derived URLs that nobody can
   rebuild. What cannot be rebuilt keeps the change open. Never destroy an image
   only because no row references it.

## Database restored from an old backup

A backup from before the closure brings back URLs of destroyed images. It also
leaves the copies without a reference, so **the next cleanup would destroy them**.
Follow these steps in order, with `provenance.json`, also long after the closure.

1. **Stop the cleanup and the importer at their functions, before any restore.**
   The restore brings their jobs back, and a restore to a new project starts them
   there at once, with the address and the secret of production. In the dashboard
   of production change the function secrets
   `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET` and `IMPORT_EXTERNAL_EVENTS_CRON_SECRET`
   to new random values. Do not put them in Vault yet. Wait 400 seconds, then:

   ```sql
   -- restored database: no run is open
   select count(*) = 0 as stopped
   from public.submission_image_cleanup_runs
   where started_at > now() - interval '400 seconds';
   ```

   If a restored database does not have this table, it cannot have an open run.
   It is also from before the check of step 2: isolate it as that step says, then
   follow what it says without `can_recover`.

   The importer has no such table: with its secret changed no run can start, and
   400 seconds are the longest that a function runs.

2. **Isolate.** Restore to a **separate** database, repair it there, and bring only
   repaired rows to production. The separate one never replaces production,
   because the installed apps have its address built in. If production itself
   must be restored in place, this is the first thing to run on it, and no Admin
   works until step 6:

   ```sql
   -- restored database: close to clients
   revoke select on public.media from anon, authenticated;
   ```

   Between the start of the database and this statement, clients can read rows
   with old URLs. Report that time, do not deny it.

   Then check that the restored database can run steps 3 to 5. They use two
   functions and a column that `20261227100000_add_submission_image_copies.sql`
   creates, and the schema is brought up to date only in step 6:

   ```sql
   -- restored database: image support
   select to_regprocedure('public.managed_image_public_id(text)') is not null
     and to_regprocedure('public.is_ambiguous_managed_image_url(text)') is not null
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'submissions_assets'
         and column_name = 'source_receipt'
     ) as can_recover;
   ```

   **Without `can_recover`, stop.** This runbook does not recover a backup from
   before that migration, and nobody has tried to apply its migrations before
   step 4. Keep the database isolated, the two function secrets changed, and the
   Admin closed. The owner must first rehearse the recovery on an isolated copy,
   or choose a later backup.
3. **Find.** List the account, then connect to the restored database:

   ```sh
   # restored database: data
   deno run --no-prompt --allow-env --allow-net=api.cloudinary.com --allow-read="$first" \
     - "$first/provenance.json" > "$first/restore.json" <<'TS'
   import { listAllCloudinaryImages } from "./supabase/functions/_shared/cloudinary.ts";
   const env = (name: string) => Deno.env.get(`CLOUDINARY_${name}`)!;
   const { images } = await listAllCloudinaryImages({
     config: { cloudName: env("CLOUD_NAME"), apiKey: env("API_KEY"), apiSecret: env("API_SECRET") },
   });
   const extract = JSON.parse(await Deno.readTextFile(Deno.args[0]));
   if (extract.cloud !== env("CLOUD_NAME")) throw new Error("another account");
   console.log(JSON.stringify({ images, extract }));
   TS
   : "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGDATABASE:?}" "${PGPASSWORD:?}" &&
     cd "$first" && psql
   ```

   Before it, set `PGHOST`, `PGPORT`, `PGUSER`, `PGDATABASE` and `PGPASSWORD` of the
   restored database like the other credentials: a password in the command is
   visible to the other processes.

   Do steps 3 to 5 in that one `psql` session. If the extract is lost, use
   `{"cloud": "<cloud>", "originals": []}`: every photo is then reported as not
   in the mapping.

   ```
   \set ON_ERROR_STOP on
   \set restore `cat restore.json`
   ```

   ```sql
   -- restored database: load
   create temporary table restore_input as select :'restore'::jsonb as input;
   create temporary table stored as
   select image."publicId" as name, image."assetId" as asset_id, image.width, image.height
   from restore_input, jsonb_to_recordset(input -> 'images')
     as image("publicId" text, "assetId" text, width integer, height integer);
   -- With an empty listing every image would look gone.
   do $$ begin
     if not exists (select 1 from stored) then raise exception 'empty_listing'; end if;
   end $$;
   create temporary table planned as
   select original.*
   from restore_input, jsonb_to_recordset(input -> 'extract' -> 'originals')
     as original(name text, asset_id text, destroy_requested boolean);
   create temporary table mapping as
   select planned."table", planned.id, planned.new_url,
     jsonb_build_array(planned.url) || (holder -> 'wrong_copies') as old_urls,
     holder -> 'wrong_copies' as wrong_copies,
     -- The end of its correction was never recorded.
     coalesce(holder -> 'wrong_copies' ? planned.new_url, false) as refused
   from restore_input, jsonb_array_elements(input -> 'extract' -> 'originals') as original,
     jsonb_array_elements(original -> 'holders') as holder,
     jsonb_to_recordset(holder -> 'rows') as planned("table" text, id bigint, url text, new_url text);

   -- Every row of the live tables, and what became of the image that it names.
   create temporary view restored_rows as
   with live as (
     select 'media' as "table", id, url, false as pending from public.media
     union all
     select 'submissions_assets', asset.id, asset.url, parent.status = 'pending'
     from public.submissions_assets as asset
     join public.content_submissions as parent on parent.id = asset.content_submission_id
   ), located as (
     select live.*,
       public.managed_image_public_id(url) like 'content\_submissions/%' as upload,
       case when starts_with(url, prefix) then (
         select convert_from(string_agg(
           case when part[1] ~ '^%[0-9a-fA-F]{2}$' then decode(substr(part[1], 2), 'hex')
             else convert_to(part[1], 'UTF8') end, '' order by position), 'UTF8')
         from regexp_matches(split_part(split_part(substr(url, length(prefix) + 1), '?', 1), '#', 1),
           '%[0-9a-fA-F]{2}|[^%]+|%', 'g') with ordinality as piece(part, position)
       ) end as path
     from live, (
       select 'https://res.cloudinary.com/' || (input -> 'extract' ->> 'cloud') || '/image/upload/' as prefix
       from restore_input
     ) as account
   ), named as (
     select located.*, path ~ '(^|/)v[0-9]+/' as versioned,
       regexp_replace(path, '^(.*?/)??v[0-9]+/', '') as rest
     from located
   )
   select named."table", named.id, named.url, named.pending,
     case
       when path is null then
         case when upload or public.is_ambiguous_managed_image_url(url) or url ~* 'cloudinary\.com'
           then 'not recognized' else 'other site' end
       when image.name is null then 'gone'
       -- Also if it still exists.
       when exists (
         select 1 from mapping
         where mapping."table" = named."table" and mapping.id = named.id
           and mapping.wrong_copies ? named.url
       ) then 'gone'
       when original.name is not null then
         case when original.asset_id = image.asset_id and not original.destroy_requested
           then 'kept' else 'gone' end
       when upload then 'gone'
       else 'kept'
     end as state,
     image.name
   from named
   -- The name is what follows the version, with or without an extension.
   left join lateral (
     select stored.name, stored.asset_id from stored
     where stored.name in (rest, regexp_replace(rest, '\.[^./]+$', ''))
       or not versioned and (
         right('/' || rest, length(stored.name) + 1) = '/' || stored.name
         or right('/' || regexp_replace(rest, '\.[^./]+$', ''), length(stored.name) + 1) = '/' || stored.name
       )
     order by length(stored.name) desc limit 1
   ) as image on true
   left join planned as original on original.name = image.name;

   -- The rows whose only new image is one that a person refused.
   create temporary view not_reconciled as
   select restored."table", restored.id, restored.url
   from restored_rows as restored
   join mapping on mapping."table" = restored."table" and mapping.id = restored.id
     and mapping.old_urls ? restored.url
   where restored.state = 'gone'
   group by 1, 2, 3
   having bool_or(mapping.refused) and not bool_or(mapping.new_url is not null and not mapping.refused)
   union
   -- A row that no plan saw, for example of a promotion, with a refused copy that still exists.
   select restored."table", restored.id, restored.url
   from restored_rows as restored
   where restored.state = 'kept'
     and exists (select 1 from mapping where mapping.wrong_copies ? restored.url);

   -- restored database: find
   select state, "table", count(*) from restored_rows group by 1, 2 order by 1, 2;
   select * from not_reconciled;
   ```

   `kept` are images that still exist. Before the closure these include an
   original that was never sent a destroy: the session goes on from it. `gone` are
   images that no longer exist and wrong copies. They
   are repaired in the next step. They must be about as many as the rows of the
   extract: many more means that the listing is not the one of this account, and
   that the repair would take good photos out of the rows. With a
   `not recognized`, stop and read those rows privately: no step below touches
   them.

   The second list must be empty, or the repair refuses with `not_reconciled` and
   changes nothing. It has the photos whose correction did not end, or whose end
   nobody recorded: the extract still names the refused copy. It also has the rows
   with a refused copy that no `plan` saw. Keep the database isolated and reconcile
   them:

   - if production still has its rows, run `historical plan`, which records the copy
     that they really have, and start again from step 3;
   - if production was restored in place, or its rows still have the refused copy,
     look in `manifest.json` for the last entry of `copies` of that
     holder. If it has `state` `checked` and `accepted` `true`, write its `url` in
     `restore.json`, as `new_url` of the rows of that holder. If not, write
     `null`: the photo is removed, as in step 4. Then start again from `psql`;
   - if a row is still in the list, the extract does not have it. In `restore.json`
     add it to the `rows` of the holder whose `wrong_copies` has its URL, with its
     `table`, `id` and `url`, and the `new_url` of the other rows of that holder, or
     `null` to remove the photo. Then start again from `psql`.
4. **Repair**, in one transaction that keeps every other writer out:

   ```sql
   -- restored database: repair
   begin;
   set local lock_timeout = '10s';
   lock table public.content_submissions, public.submissions_assets, public.media in exclusive mode;
   do $$ begin
     if exists (select 1 from not_reconciled) then raise exception 'not_reconciled'; end if;
   end $$;
   create temporary table image_repair as
   select restored."table", restored.id, restored.url as old_url, restored.pending,
     found.new_url, found.width, found.height,
     case
       when found.width is not null then 'recovered'
       when found.new_url is not null then 'its copy does not exist'
       else 'not in the mapping'
     end as result
   from restored_rows as restored
   left join lateral (
     -- By row and by URL: a restore can give the ID to another photo.
     select mapping.new_url, stored.width, stored.height
     from mapping
     left join stored on stored.name = public.managed_image_public_id(mapping.new_url)
     where mapping."table" = restored."table" and mapping.id = restored.id
       and mapping.old_urls ? restored.url and mapping.new_url is not null
       and not mapping.refused
     order by stored.width is null limit 1
   ) as found on true
   where restored.state = 'gone';

   update public.submissions_assets as asset
   set source_receipt = case
         when asset.source_receipt is null
           and public.managed_image_public_id(asset.url) like 'content\_submissions/%'
         then jsonb_build_object('url', asset.url, 'width', asset.width, 'height', asset.height,
           'mime_type', asset.mime_type, 'duration_seconds', asset.duration_seconds)
         else asset.source_receipt
       end,
       url = repair.new_url, width = repair.width, height = repair.height, mime_type = 'image/webp'
   from image_repair as repair
   where repair."table" = 'submissions_assets' and repair.id = asset.id and repair.result = 'recovered';
   update public.media
   set url = repair.new_url, width = repair.width, height = repair.height
   from image_repair as repair
   where repair."table" = 'media' and repair.id = media.id and repair.result = 'recovered';

   -- Its old name can show the photo of another person: no row keeps it.
   delete from public.submissions_assets as asset
   using image_repair as repair
   where repair."table" = 'submissions_assets' and repair.id = asset.id
     and repair.result <> 'recovered' and repair.pending;
   update public.submissions_assets as asset
   set url = 'https://image-removed.invalid/'
   from image_repair as repair
   where repair."table" = 'submissions_assets' and repair.id = asset.id
     and repair.result <> 'recovered' and not repair.pending;
   update public.media
   set url = 'https://image-removed.invalid/', deleted_at = coalesce(deleted_at, now())
   from image_repair as repair
   where repair."table" = 'media' and repair.id = media.id and repair.result <> 'recovered';
   commit;
   ```

   A pending submission can then be promoted without the photo that is lost.
   Never clear `deleted_at` on a media row with `image-removed.invalid`: it shows
   a missing image. A photo comes back only as a new one.
5. **Verify**, and keep the private report of every photo that was not recovered:

   ```sql
   -- restored database: verify
   select
     (select count(*) = 0 from restored_rows where state in ('gone', 'not recognized')) as may_open,
     count(*) filter (where result = 'recovered') as recovered,
     count(*) filter (where result <> 'recovered') as not_recovered,
     count(*) filter (where result = 'not in the mapping') as not_in_the_mapping,
     count(*) filter (where result = 'not in the mapping') = 0 as cleanup_may_resume
   from image_repair;
   ```

   ```
   \copy (select "table", id, old_url, result from image_repair where result <> 'recovered') to 'not-recovered.csv' csv header
   ```

   Only with `may_open` bring the repaired rows to production. After a restore in
   place, open it again:

   ```sql
   -- restored database: open to clients
   grant select on public.media to anon, authenticated;
   ```

6. **Bring the schema up to date**, when production itself was restored and the
   backup is older than `20261231100000_propose_external_events_once.sql`. The
   functions online need it: until then the Admin and the importer only fail. Do it
   here, after the images are recovered and before the Admin is used and the
   importer gets its new secret, with the first block and then steps 3 to 5 of
   [its release](README.md#release-of-the-import-that-proposes-once), which also
   say why it can stop. Here the list of step 4 can also hold earlier migrations
   that the backup did not have, all later than the one of the check in step 2:
   they are applied first, by the same command. It can also hold later ones, such
   as `20270102100000_promote_reviewed_photos.sql`, without which the Admin cannot
   publish: the same command applies them last. If only later ones are missing,
   `supabase db push` is enough, without the export. A
   separate database that only gives back its rows does not need it.
7. **Resume the cleanup** only with `cleanup_may_resume`. Otherwise the copy of a
   photo can still exist without a reference, and the cleanup would destroy it:
   **the recovery is incomplete, and the function keeps refusing its job** until
   the owner has decided on each of those photos. Then remove the jobs of the
   separate database, put the two new secrets in Vault as
   `cleanup_submission_images_cron_secret` and `import_external_events_cron_secret`,
   and read the status check after the next run.

Delete `restore.json` and, when each photo is decided, `not-recovered.csv`.
