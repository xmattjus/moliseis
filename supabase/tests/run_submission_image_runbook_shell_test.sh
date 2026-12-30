#!/usr/bin/env bash
# Runs the shell blocks of the image hygiene runbook against stubs: no request
# leaves this machine. The SQL of the runbook is covered by the hygiene DB test.
set -euo pipefail
repository_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repository_root"
runbook=supabase/tools/submission_image_hygiene_runbook.md
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

check() { # <name> <expected> <actual>
  if [[ "$2" == "$3" ]]; then echo "ok - $1"; else
    echo "FAILED - $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}

# Every shell block, without the indentation of its list item.
awk -v dir="$work" '
  !inside && /^ *```sh$/ { inside = 1; match($0, /^ */); indent = RLENGTH; file = dir "/block" ++n; next }
  inside && /^ *```$/ { inside = 0; close(file); next }
  inside { print substr($0, indent + 1) > file }
' "$runbook"
for block in "$work"/block*; do
  check "syntax of: $(head -n 1 "$block")" ok "$(bash -n "$block" 2>&1 && echo ok)"
  # A placeholder in angle brackets would be a redirection.
  check "no placeholder in: $(head -n 1 "$block")" "" "$(grep -vE '^ *#|\(\) \{ #' "$block" | grep -E '<[a-z][^>]*>' || true)"
done
block() { # the file of the only block that holds this comment
  local found
  found="$(grep -lxF "# $1" "$work"/block*)" || return 1
  [[ -n "$found" && "$(wc -l <<< "$found")" -eq 1 ]] && echo "$found"
}

# Stubs. curl answers from files, deno prints the audit summary it is given.
mkdir "$work/bin" "$work/evidence"
REAL_DENO="$(command -v deno)"
export REAL_DENO
cat > "$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB/requests"
url="$(grep -oE 'https://[^ ]+' <<< "$*" | tail -n 1)"
case "$url" in
  */prepare-cloudinary-upload) [[ ! -e "$STUB/fail_prepare" ]] || exit 22
    jq -n --arg t "$(cat "$STUB/transformation")" --arg o "$(cat "$STUB/outcome")" \
      '{outcome: $o, fields: {timestamp: "1766000000", context: "a=b+c|d=%2C", transformation: $t}}' ;;
  */auth/v1/token*) [[ "$(jq -r .password)" == right ]] || exit 22
    echo '{"access_token":"secret-token"}' ;;
  */submit-content) echo '{"ok":true}' ;;
  */image/upload/v1/x) ;; # a stored original, saved with -o
  */ping) printf 'HTTP/2 200\r\nx-featureratelimit-limit: 500\r\nset-cookie: x\r\n' ;;
  */resources/image/upload) # a listing of two pages
    [[ ! -e "$STUB/fail_listing" ]] || exit 22
    cat "$STUB/page$([[ "$*" == *next_cursor=* ]] && echo 2 || echo 1)" ;;
  *) if [[ "$*" == *http_code* ]]; then
      while [[ "$1" != -o ]]; do shift; done
      [[ "$url" != https://api.* || "$2" == /dev/null ]] || cp "$STUB/admin" "$2"
      grep -F "$url " "$STUB/status" | cut -d' ' -f2 || true
    else
      jq -n '{secure_url: "https://res.cloudinary.com/c/image/upload/v1/x.jpg", width: 1, height: 1}'
    fi ;;
esac
STUB
cat > "$work/bin/deno" <<'STUB'
#!/usr/bin/env bash
[[ "$*" != *repair_submission_images.ts* ]] || exec "$REAL_DENO" "$@"
for last; do list="${report:-}"; report="$last"; done
cp "$list" "$STUB/list"
cat "$STUB/summary"
STUB
printf '#!/usr/bin/env bash\nfor last; do :; done\n[[ ! -e "$STUB/fail_exiftool" ]] || exit 1\n[[ " $* " == *" -o "* ]] || exec cat "$STUB/stored_type"\nwhile [[ "$1" != -o ]]; do shift; done\ncp "$last" "$2"\n' > "$work/bin/exiftool"
cat > "$work/bin/supabase" <<'STUB'
#!/usr/bin/env bash
[[ "$1 $2" == "functions download" && ! -e "$STUB/fail_download" ]] || exit 1
target="${*: -1}/supabase/functions"
mkdir -p "$target/_shared"
[[ -e "$STUB/no_index" ]] || cp -r "supabase/functions/$3" "$target/"
cp supabase/functions/_shared/cloudinary.ts "$target/_shared/"
[[ "$3" != "$(cat "$STUB/stale" 2> /dev/null)" ]] || echo "// older" >> "$target/_shared/cloudinary.ts"
STUB
chmod +x "$work/bin/"*
export STUB="$work" PATH="$work/bin:$PATH" evidence="$work/evidence"
export SUPABASE_URL=https://project.test SUPABASE_PUBLISHABLE_KEY=key USER_ACCESS_TOKEN=token
export TEST_CITY=Campobasso CLOUDINARY_CLOUD_NAME=c CLOUDINARY_API_KEY=key CLOUDINARY_API_SECRET=secret
run() { # <comment of the block> <commands>: their output, or "refused"
  bash -c "source '$(block "$1")'; $2" 2> "$work/stderr" || echo refused
}

# Synthetic photos: a failed step stops the chain.
echo w_1,h_1,c_limit > "$work/transformation"
echo authorized > "$work/outcome"
check "prepare prints the outcome and the last useful time" \
  "authorized 2025-12-17T20:28:20Z" "$(run "synthetic photos" "prepare late" | xargs)"
check "a photo is uploaded, submitted and replayed" '{"ok":true} {"ok":true}' \
  "$(run "synthetic photos" "upload late && submit late && submit late" | paste -sd ' ' -)"
check "a signature can be prepared again" 1 \
  "$(run "synthetic photos" "prepare late" > /dev/null; find "$evidence" -name 'late.p*' | wc -l | xargs)"
late() { # the last block runs with the functions of the first one
  bash -c "source '$(block "synthetic photos")'; source '$(block "late upload")'" 2> /dev/null || echo refused
}
check "an upload with the old signature is checked" 'true {"ok":true} {"ok":true}' "$(late | paste -sd ' ' -)"
echo w_1,h_1,c_limit,fl_force_strip,f_webp > "$work/transformation"
run "synthetic photos" "prepare late" > /dev/null
: > "$work/requests"
check "a signature of the new contract is refused" "false refused" "$(late | xargs)"
check "and nothing is uploaded with it" "" "$(cat "$work/requests")"
echo duplicate > "$work/outcome"
check "a photo that is already uploaded is refused" refused "$(run "synthetic photos" "prepare late")"
echo authorized > "$work/outcome"
run "synthetic photos" "prepare moving gif_animated.gif" > /dev/null
: > "$work/requests"
check "a GIF is prepared and uploaded as a GIF" 1 \
  "$(run "synthetic photos" "upload moving"; grep -c "file=@$evidence/moving.gif" "$work/requests")"
touch "$work/fail_prepare"
check "a failed preparation is refused" refused "$(run "synthetic photos" "prepare late")"
rm "$work/fail_prepare"
touch "$work/fail_exiftool"
check "a missing photo is refused" refused "$(run "synthetic photos" "prepare late")"
rm "$work/fail_exiftool"

# Release audit: the total must match, whatever the statuses say.
audit() { # <summary> <expected>
  echo "$1" > "$work/summary"
  : > "$evidence/urls"
  run "audit gate" "audit '$evidence/urls' '$evidence/report' $2" | xargs
}
clean='{"total":3,"in_scope":2,"verified":true}'
check "a complete clean audit is accepted" true "$(audit "$clean" 3)"
check "a short export is rejected" "false refused" "$(audit "$clean" 4)"
check "an image that is not verified is rejected" "false refused" \
  "$(audit '{"total":3,"in_scope":2,"verified":false}' 3)"
check "only images out of scope are accepted" true \
  "$(audit '{"total":3,"in_scope":0,"verified":false}' 3)"
check "an empty list is rejected" "false refused" \
  "$(audit '{"total":0,"in_scope":0,"verified":false}' 0)"
check "a tool that fails is rejected" refused "$(audit "" 3)"

# Check of the preset: the stored original must be clean, and only then has a type.
printf 'image/webp\n0.6\n' > "$work/stored_type"
stored() { # <summary of the audit>
  echo "$1" > "$work/summary"
  bash -c "source '$(block "audit gate")'; source '$(block "stored images")'
    stored https://res.cloudinary.com/c/image/upload/v1/x.webp gif" 2> /dev/null || echo refused
}
: > "$work/requests"
check "a clean stored image has a type and a duration" "image/webp 0.6" \
  "$(stored '{"total":1,"in_scope":1,"verified":true}' | xargs)"
check "read from the original, without an extension" 1 "$(grep -c 'upload/v1/x$' "$work/requests")"
check "a stored image with metadata is refused" refused "$(stored '{"total":1,"in_scope":1,"verified":false}')"
signed() {
  jq -n --arg t "$1" '{fields: {transformation: $t}}' > "$evidence/gif.prepared.json"
  run "stored images" "signs_stripping gif" | xargs
}
check "the present signature is recognized" true "$(signed w_1,h_1,c_limit,fl_force_strip.awebp,f_webp)"
check "a signature from before the correction is not" "false refused" "$(signed w_1,h_1,c_limit,fl_force_strip,f_webp)"

# Deployed functions.
export release_project_ref=abcdefghijklmnopqrst
deployed() { run "deployed source" true | grep -E ': (same|differs)$' | xargs; }
same="prepare-cloudinary-upload: same submit-content: same admin-content-submissions: same import-external-events: same"
check "the source of this checkout is recognized" "$same" "$(deployed)"
echo import-external-events > "$work/stale"
check "a function with an older shared file is not" "${same%same}differs" "$(deployed)"
rm "$work/stale"
touch "$work/no_index"
check "nor one without its entry point" "${same//: same/: differs}" "$(deployed)"
rm "$work/no_index"
touch "$work/fail_download"
check "a failed download proves nothing" "" "$(deployed)"
rm "$work/fail_download"

# Repair batch: the real tool, on a population without images to repair, so
# that no request is made. Its tests cover the repairs.
login() { run "repair commands" "admin_login <<< \$'admin@example.test\n$1' && echo \"\${#ADMIN_ACCESS_TOKEN}\"" | xargs; }
: > "$work/requests"
check "an Admin logs in" "logged in 12" "$(login right)"
check "with the authorized project" 1 "$(grep -c "https://$release_project_ref.supabase.co/auth/v1/token" "$work/requests")"
check "without the password in a command line" "" "$(grep right "$work/requests" || true)"
check "a wrong password is refused" refused "$(login wrong)"
check "the tool receives a key that the shell did not export" "logged in key 12" "$(
  export -n SUPABASE_PUBLISHABLE_KEY
  bash -c "SUPABASE_PUBLISHABLE_KEY=key; source '$(block "repair commands")'
    admin_login <<< \$'admin@example.test\nright' &&
      bash -c 'echo \"\$SUPABASE_PUBLISHABLE_KEY \${#ADMIN_ACCESS_TOKEN}\"'" 2> /dev/null | xargs
)"
{
  echo submission_id,asset_id,associations,exported_at,url
  echo "7,1,1,$(date +%s),\"https://example.test/photo.jpg\""
} > "$evidence/pending-associations.csv"
repair() { # <block or command>: its answer in one line
  run "repair commands" "$1" | tr -d ' \n'
}
planned="$(repair "$(grep -h '^repair plan ' "$work"/block*)")"
check "the plan reads the export" '{"associations":1,"urls":1}' "$(jq -c .population <<< "$planned")"
check "and leaves out an image of another site" 0 "$(jq .to_repair.associations <<< "$planned")"
check "the workspace is private" 700 "$(stat -c %a "$evidence/repair" 2> /dev/null || stat -f %Lp "$evidence/repair")"
check "a plan is not replaced" refused "$(repair "$(grep -h '^repair plan ' "$work"/block*)")"
check "a run is dry" true "$(repair 'repair run --limit 25' | jq .dry_run)"
check "unless it is told otherwise" false "$(repair "$(grep -h '^repair run --limit 10 --execute' "$work"/block*)" | jq .dry_run)"
check "the pilot command is accepted" 0 \
  "$(repair "pilot_submission=7; $(grep -h '^repair run --submission.*--limit 5' "$work"/block*)" | jq .selected)"
mkdir -p "$evidence/repair/originals"
repair 'open_entries' > /dev/null
check "a comparison that nobody made is refused" refused "$(repair "compared=1; $(grep -h '^ *repair accept' "$work"/block*)")"
check "for that reason" "stopped: count_mismatch" "$(cat "$work/stderr")"
for command in contest 'save .*_photo:[?]}"$' 'save .*--file' 'settle .*--replacement' 'settle .*--removed'; do
  check "accepted by the tool: repair ${command%% *}" "refused stopped: entry_not_found" \
    "$(repair "submission=7 old_photo=1 new_photo=2 original_file='$evidence/a b.png' decision='owner: twice'
      $(grep -hE "^ *repair $command" "$work"/block*)") $(cat "$work/stderr")"
done
check "the open entries are written" 0 "$(repair 'open_entries && wc -l < "$evidence/open-entries.tsv"')"
check "the final check answers" true "$(repair 'repair check' | jq .accepted)"
# The pilot that failed: only --retry selects its entry.
cp "$evidence/repair/manifest.json" "$work/manifest"
failed='{submission_id: 7, asset_id: 1, url: "https://res.cloudinary.com/c/image/upload/v1/a.png",
  state: "uploaded", problem: "asset_copy_unavailable", known_ids: [1]}'
fail_entries() { # <entries>: a manifest with its digest
  body="$(jq -c ".body.entries = [$1] | .body" "$work/manifest")"
  jq -n --argjson body "$body" --arg sha "$(printf %s "$body" | sha256sum | cut -d' ' -f1)" \
    --argjson version "$(jq .version "$work/manifest")" \
    '{version: $version, sha256: $sha, body: $body}' > "$evidence/repair/manifest.json"
}
retry() { # <block>: its commands after the login, with the requests stubbed out
  repair "admin_login() { :; }; repair() { echo \"\$*\"; }; pilot_submission=7; $(cat "$(block "$1")")"
}
fail_entries "$failed"
check "the failed entry is found and retried alone" "run--submission7--retry--limit1" "$(retry "pilot retry")"
check "and executed only when asked" "run--submission7--retry--limit1--execute" "$(retry "pilot retry, for real")"
check "without --retry nothing is selected" 0 "$(repair 'repair run --submission 7 --limit 1' | jq .selected)"
check "with it the entry is, and needs credentials" "refused stopped: credentials_missing" \
  "$(repair 'repair run --submission 7 --retry --limit 1') $(cat "$work/stderr")"
fail_entries "$failed, $failed"
check "two failed entries are not a pilot" refused "$(retry "pilot retry")"
# The copy refused for its colour profile.
refused='{submission_id: 8, asset_id: 2, url: "https://res.cloudinary.com/c/image/upload/v1/b.png",
  state: "associated", problem: "replacement_not_clean", known_ids: [2],
  replacement: {id: 3, url: "https://res.cloudinary.com/c/image/upload/v1/submissions/copy.webp"}}'
planned='{submission_id: 9, asset_id: 4, url: "https://res.cloudinary.com/c/image/upload/v1/c.png",
  state: "planned", problem: null, known_ids: [4]}'
uploaded='{submission_id: 9, asset_id: 5, url: "https://res.cloudinary.com/c/image/upload/v1/content_submissions/d.png",
  state: "planned", problem: null, known_ids: [5]}'
refused_copy() { # <commands>: after the block, with the audit stubbed out
  repair "audit() { cat \"\$1\"; echo \" \$3\"; }; exiftool() { cat; }
    curl() { [[ \"\$2\" == */v1/c ]] && printf %s \"\$2\"; }; incident_evidence='$evidence/incident-a'; $(cat "$(block "$1")") ${2:-}"
}
fail_entries "$refused, $planned, $planned, $uploaded"
check "an incident has its own private folder" 700 \
  "$(repair "incident=a; $(cat "$(block "incident folder")") && stat -c %a \"\$incident_evidence\" 2> /dev/null || stat -f %Lp \"\$incident_evidence\"")"
check "which never replaces another" refused "$(repair "incident=a; $(cat "$(block "incident folder")")")"
check "the refused copy is audited alone, from the manifest" \
  "https://res.cloudinary.com/c/image/upload/v1/submissions/copy.webp18" \
  "$(refused_copy "refused copy" '&& echo "$refused_submission"')"
check "the planned photos without an upload name are counted once" \
  "https://res.cloudinary.com/c/image/upload/v1/c.png1" "$(refused_copy "planned photos that are clean now")"
# Each photo is its own profile here, and the last one cannot be downloaded.
profiles="$(refused_copy "profiles of the planned photos" | tr -d ' ')"
check "the profiles of the planned photos are counted without their URLs" 0 "$(grep -c https <<< "$profiles" || true)"
check "from the stored originals" \
  "$(printf %s https://res.cloudinary.com/c/image/upload/v1/c | sha256sum | cut -d' ' -f1) unread" \
  "$(cut -f1 "$evidence/incident-a/planned-profiles.tsv" | sort | xargs)"
# The first photo has a verified profile, or none. Then an unknown one, or no answer.
before_unknown() { # <profile of c> <profile of d>
  printf '%s\t%s\n' "$1" https://res.cloudinary.com/c/image/upload/v1/c.png \
    "$2" https://res.cloudinary.com/c/image/upload/v1/content_submissions/d.png > "$evidence/incident-a/planned-profiles.tsv"
  refused_copy "planned photos before an unknown profile"
}
none="$(sha256sum < /dev/null | cut -d' ' -f1)"
chromium=12afb4d9953adee0607d347daee5b78b18d6b3cab2d572b88970703f5edb37bc
unknown="$(printf 'b%.0s' {1..64})"
fail_entries "$refused, $planned, $uploaded"
check "the next batch ends before an unknown profile" 1 "$(before_unknown "$chromium" "$unknown")"
check "or before one that could not be read" 1 "$(before_unknown "$none" unread)"
check "which can be the first" 0 "$(before_unknown "$unknown" "$none")"
check "and takes all the photos when each profile is verified" 2 "$(before_unknown "$none" "$chromium")"
# The comparison is recorded only for the pairs of the list.
compared_pair() { # <new photo in the manifest>
  fail_entries '{submission_id: 8, asset_id: 2, url: "https://res.cloudinary.com/c/image/upload/v1/b.png", state: "done",
    problem: null, known_ids: [2], replacement: {id: '"$1"', url: "https://res.cloudinary.com/c/image/upload/v1/submissions/copy.webp"},
    original: {file: "originals/8-2.png", sha256: "'"$(echo original | sha256sum | cut -d' ' -f1)"'", look_at: ["orientation"]}}'
}
echo original > "$evidence/repair/originals/8-2.png"
accept_pair() { repair "compared=1; $(grep -h '^ *repair accept' "$work"/block*)" | grep -o '"accepted":1\|refused' | xargs; }
compared_pair 3
repair 'open_entries' > /dev/null
compared_pair 4
check "a copy that changed after the list is refused" "refused stopped: pairs_mismatch" "$(accept_pair) $(cat "$work/stderr")"
repair 'open_entries' > /dev/null
check "and accepted after a new list" accepted:1 "$(accept_pair)"
repair "submission=8 old_photo=2; $(grep -h '^ *repair contest' "$work"/block*)" > /dev/null
repair 'open_entries' > /dev/null
check "a contested pair stays in the list, and is no longer done" "8 2 contested" \
  "$(cut -f1-3 "$evidence/open-entries.tsv" | xargs)"
refused_retry() { # <block>
  repair "admin_login() { :; }; repair() { echo \"\$*\"; }; refused_submission=8; $(cat "$(block "$1")")"
}
check "its retry is a dry run" "run--submission8--retry--limit1" "$(refused_retry "refused copy retry")"
check "and executed only when asked" "run--submission8--retry--limit1--execute" \
  "$(refused_retry "refused copy retry, for real")"
# The saved original, before the retry.
original="$evidence/repair/originals/8-2.png"
echo original > "$original"
saved_original() {
  repair "refused='{\"original\": {\"file\": \"originals/8-2.png\", \"sha256\": \"$(echo original | sha256sum | cut -d' ' -f1)\"}}'
    $(cat "$(block "saved original of the refused copy")")"
}
check "the saved original is checked before the retry" savedoriginalintact "$(saved_original)"
echo damaged > "$original"
check "a damaged one stops it" STOP:savedoriginalmissingordamaged "$(saved_original)"
rm "$original"
check "and so does a missing one" STOP:savedoriginalmissingordamaged "$(saved_original)"
fail_entries "$refused, $refused"
check "two refused copies are not this case" refused "$(refused_copy "refused copy")"
fail_entries "$(sed 's/replacement_not_clean/size_changed/' <<< "$refused")"
check "nor is another problem" refused "$(refused_copy "refused copy")"
cp "$work/manifest" "$evidence/repair/manifest.json"
check "another project is refused" refused "$(repair 'release_project_ref=zzzzzzzzzzzzzzzzzzzz; repair check')"

# The two ways to save an original by hand.
save_original() { # <block> <variables>
  repair "repair() { echo \"\$*\"; }; submission=8; old_photo=2; $2 $(cat "$(block "$1")")"
}
check "an original is saved without a local file" "save--submission8--asset2" "$(save_original "save the original" "")"
check "or from one, which must be named" refused "$(save_original "save the original from a local file" "")"
check "and only then is it used" "save--submission8--asset2--file/o.png" \
  "$(save_original "save the original from a local file" "original_file=/o.png;")"

# Usage conditions: files without a known extension, and originals that nobody saved.
mv "$work/bin/exiftool" "$work/exiftool" # the stub
hash -r
if command -v exiftool > /dev/null; then
  fixtures=supabase/tools/fixtures/image_metadata
  cp "$fixtures/png_meta.png" "$evidence/repair/originals/7-1.bin"
  cp "$fixtures/jpeg_small.jpg" "$evidence/repair/originals/7-2.jpg"
  exiftool -q -overwrite_original -all= "$evidence/repair/originals/7-2.jpg"
  cp "$evidence/repair/manifest.json" "$work/manifest"
  entry() { echo "{submission_id: 7, asset_id: $1, state: \"$2\", problem: null, original: $3}"; }
  jq ".body.entries = [$(entry 1 removed '{file: "originals/7-1.bin"}'), $(entry 2 accepted '{file: "originals/7-2.jpg"}'),
    $(entry 3 accepted null), $(entry 4 rejected null), $(entry 5 done '{file: "originals/7-5.png", sha256: "'$unknown'", look_at: ["orientation"]}'),
    $(entry 6 removed null) + {without_original: \"owner\"}, $(entry 8 removed '{file: "originals/7-8.png"}') + {without_original: \"owner\"}]" \
    "$work/manifest" > "$evidence/repair/manifest.json"
  # What the tool recorded when it saved each file, and then a damaged file that is still read.
  cp "$fixtures/png_meta.png" "$evidence/repair/originals/7-8.png"
  for file in 7-1.bin 7-2.jpg 7-8.png; do
    jq --arg file "originals/$file" --arg digest "$(sha256sum < "$evidence/repair/originals/$file" | cut -d' ' -f1)" \
      '(.body.entries[] | select(.original.file == $file) | .original.sha256) = $digest' \
      "$evidence/repair/manifest.json" > "$work/digests" && cp "$work/digests" "$evidence/repair/manifest.json"
  done
  exiftool -q -overwrite_original -Artist=other "$evidence/repair/originals/7-8.png"
  usage() { (export repair_workspace="$evidence/repair"; run "usage conditions" true) | xargs; }
  check "the decisions of the owner are counted apart from the missing files" "without original: 2 missing: 2" "$(usage)"
  check "by their names, also with a damaged file that is still read" "7 6 7 8 / 7-3 originals/7-5.png" \
    "$(xargs < "$evidence/usage-without-original.txt") / $(xargs < "$evidence/usage-missing.txt")"
  check "which has a row" 1 "$(grep -c '/originals/7-8' "$evidence/usage-conditions.csv")"
  exiftool -q -overwrite_original -Artist=other "$evidence/repair/originals/7-1.bin"
  check "a damaged file without a decision is missing, although it has a row" "without original: 2 missing: 3 1" \
    "$(usage) $(grep -c '/originals/7-1' "$evidence/usage-conditions.csv")"
  check "an unknown extension is read, and so is a file without metadata" 2 \
    "$(grep -c '/originals/7-[12]' "$evidence/usage-conditions.csv")"
  check "with what it says" 1 "$(grep -c '7-1.bin.*SENTINEL copyright' "$evidence/usage-conditions.csv")"
  repair open_entries > /dev/null
  check "a pair to compare is listed" "7 5 done orientation" "$(xargs < "$evidence/open-entries.tsv")"
  cp "$work/manifest" "$evidence/repair/manifest.json"
else
  echo "skipped - usage conditions: exiftool is not installed"
fi
mv "$work/exiftool" "$work/bin/exiftool"
hash -r

# Sample of the first destructive run.
hash="$(printf 'a%.0s' {1..64})"
cdn=https://res.cloudinary.com/c/image/upload
admin="https://api.cloudinary.com/v1_1/c/resources/image/upload/content_submissions/$hash"
forms=("$cdn/v12/content_submissions/$hash.webp" "$cdn/content_submissions/$hash.webp" "$cdn/w_400/content_submissions/$hash.webp")
old="$(jq -nr 'now - 49 * 3600 | todate')"
image() { # <jq changes>: what Cloudinary says of the sample
  jq -n --arg id "content_submissions/$hash" --arg url "${sample_url:-${forms[0]}}" --arg old "$old" \
    "{asset_id: \"a1\", public_id: \$id, version: 12, created_at: \$old, secure_url: \$url} | ${1:-.}"
}
sample() { # <commands> <secure_url>
  sample_url="$2" image > "$evidence/late.uploaded.json"
  run "sample checks" "$1"
}
answers() { # <admin> <versioned> <unversioned> <transformed>
  printf '%s %s\n' "$admin" "$1" "${forms[0]}" "$2" "${forms[1]}" "$3" "${forms[2]}" "$4" > "$work/status"
}
check "the three delivery forms are derived" "$(printf '%s\n' "${forms[@]}")" "$(sample sample_urls "${forms[0]}")"
for url in "${forms[1]}" "${forms[2]}" "$cdn/v12/random.webp" "https://example.test/v12/content_submissions/$hash.webp"; do
  check "not a sample: ${url#https://}" refused "$(sample sample_urls "$url")"
done
answers 200 200 200 200
image > "$work/admin"
check "a sample served in every form is present" present "$(sample sample_present "${forms[0]}")"
check "and its time is kept" 1 "$(grep -c '^20..-..-..T' "$evidence/sample-present.txt")"
for statuses in "404 200 200 200" "200 404 200 200" "200 200 302 200" "200 200 200 500"; do
  # shellcheck disable=SC2086
  answers $statuses
  check "a sample with $statuses is not present" refused "$(sample sample_present "${forms[0]}")"
done
check "nor does an earlier proof stay" "" "$(cat "$evidence/sample-present.txt" 2> /dev/null || true)"

# The image that Cloudinary has now, not the one of the upload.
answers 200 200 200 200
check "the eligibility reads the current image" "[{\"public_id\":\"content_submissions/$hash\",\"created_at\":\"$old\"}]" \
  "$(sample sample_images "${forms[0]}")"
digest="$(printf 'content_submissions/%s' "$hash" | sha256sum | cut -d' ' -f1)"
for dry in true false; do
  check "the request names it by its digest: $dry" \
    "{\"dry_run\":$dry,\"sample\":{\"created_at\":\"$old\",\"public_id_sha256\":\"$digest\"}}" \
    "$(sample "sample_request $dry" "${forms[0]}")"
done
for change in '.asset_id = "a2"' '.version = 13' '.created_at = (now - 72 * 3600 | todate)' '.public_id += "b"' \
  'del(.asset_id)' 'del(.created_at)' '.secure_url |= sub("/c/"; "/other/")' '{}'; do
  image "$change" > "$work/admin"
  for use in sample_images "sample_request true" sample_present; do
    check "$use refuses another image: $change" refused "$(sample "$use" "${forms[0]}")"
  done
done
echo '<html>' > "$work/admin"
check "an answer that is not JSON is refused" refused "$(sample sample_images "${forms[0]}")"
settled="$old"
old="$(jq -nr 'now - 47 * 3600 | todate')"
image > "$work/admin"
check "a sample uploaded again within 48 hours is refused" refused "$(sample sample_images "${forms[0]}")"
old="$settled"
image > "$work/admin"

gone() { # <admin status> <summary of the audit tool>
  answers 200 200 200 200
  sample sample_present "${forms[0]}" > /dev/null
  answers "$1" 404 404 404
  echo "$2" > "$work/summary"
  sample sample_gone "${forms[0]}"
}
check "three forms not served are gone" gone "$(gone 404 '{"total":3,"verified":true}')"
check "all three forms are checked" "$(printf '%s\n' "${forms[@]}")" "$(cat "$work/list")"
check "two forms do not prove it" refused "$(gone 404 '{"total":2,"verified":true}')"
check "one form does not prove it" refused "$(gone 404 '{"total":1,"verified":true}')"
check "a form still served, redirected or failed does not" refused "$(gone 404 '{"total":3,"verified":false}')"
check "a sample that Cloudinary still has is not gone" refused "$(gone 200 '{"total":3,"verified":true}')"
check "an Admin API error does not prove it" refused "$(gone 401 '{"total":3,"verified":true}')"
rm -f "$evidence/sample-present.txt"
answers 404 404 404 404
echo '{"total":3,"verified":true}' > "$work/summary"
check "nor does the absence of a sample never seen" refused "$(sample sample_gone "${forms[0]}")"

# Release of the corrections.
check "the hourly allowance is read from the headers" "x-featureratelimit-limit: 500" \
  "$(run "admin api allowance" admin_api_allowance)"
page() { # <next cursor> <name, date>...
  local cursor="$1" && shift
  printf '%s\n' "$@" | jq -Rn --arg cursor "$cursor" '{resources: [inputs | split(" ") | {public_id: .[0], created_at: .[1]}]} +
    if $cursor == "" then {} else {next_cursor: $cursor} end'
}
page more "early 2026-12-20T00:00:00Z" "submissions/x 2026-12-28T00:00:00Z" "content_submissions/x 2026-12-28T00:00:00Z" > "$work/page1"
page "" "import 2026-12-28T00:00:00Z" "folder/image 2026-12-28T00:00:01Z" > "$work/page2"
roots() { run "imports without a record" 'root_images 2026-12-27T18:00:00Z && root_names' | xargs; }
check "images outside the two folders are listed from every page" '2 [import,folder/image]' "$(roots)"
echo '{"error":{}}' > "$work/page2"
check "an incomplete listing is refused" refused "$(roots)"
touch "$work/fail_listing"
check "and so is a failed one" refused "$(roots)"

exit "$((failures > 0))"
