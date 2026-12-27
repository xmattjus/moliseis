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
  found="$(grep -lxF "# $1" "$work"/block*)"
  [[ "$(wc -l <<< "$found")" == 1 ]] && echo "$found"
}

# Stubs. curl answers from files, deno prints the audit summary it is given.
mkdir "$work/bin" "$work/evidence"
cat > "$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB/requests"
url="$(grep -oE 'https://[^ ]+' <<< "$*" | tail -n 1)"
case "$url" in
  */prepare-cloudinary-upload) [[ ! -e "$STUB/fail_prepare" ]] || exit 22
    jq -n --arg t "$(cat "$STUB/transformation")" --arg o "$(cat "$STUB/outcome")" \
      '{outcome: $o, fields: {timestamp: "1766000000", context: "a=b+c|d=%2C", transformation: $t}}' ;;
  */submit-content) echo '{"ok":true}' ;;
  *) if [[ "$*" == *http_code* ]]; then
      grep -F "$url " "$STUB/status" | cut -d' ' -f2 || true
    else
      jq -n '{secure_url: "https://res.cloudinary.com/c/image/upload/v1/x.jpg", width: 1, height: 1}'
    fi ;;
esac
STUB
cat > "$work/bin/deno" <<'STUB'
#!/usr/bin/env bash
for last; do list="${report:-}"; report="$last"; done
cp "$list" "$STUB/list"
cat "$STUB/summary"
STUB
printf '#!/usr/bin/env bash\nfor last; do :; done\n[[ ! -e "$STUB/fail_exiftool" ]] || exit 1\nwhile [[ "$1" != -o ]]; do shift; done\ncp "$last" "$2"\n' > "$work/bin/exiftool"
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
  "$(run "synthetic photos" "upload late && submit late && submit late" | paste -sd ' ')"
check "a signature can be prepared again" 1 \
  "$(run "synthetic photos" "prepare late" > /dev/null; find "$evidence" -name 'late.p*' | wc -l | xargs)"
late() { # the last block runs with the functions of the first one
  bash -c "source '$(block "synthetic photos")'; source '$(block "late upload")'" 2> /dev/null || echo refused
}
check "an upload with the old signature is checked" 'true {"ok":true} {"ok":true}' "$(late | paste -sd ' ')"
echo w_1,h_1,c_limit,fl_force_strip,f_webp > "$work/transformation"
run "synthetic photos" "prepare late" > /dev/null
: > "$work/requests"
check "a signature of the new contract is refused" "false refused" "$(late | xargs)"
check "and nothing is uploaded with it" "" "$(cat "$work/requests")"
echo duplicate > "$work/outcome"
check "a photo that is already uploaded is refused" refused "$(run "synthetic photos" "prepare late")"
touch "$work/fail_prepare"
check "a failed preparation is refused" refused "$(run "synthetic photos" "prepare late")"
rm "$work/fail_prepare"
touch "$work/fail_exiftool"
check "a missing photo is refused" refused "$(run "synthetic photos" "prepare late")"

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

# Sample of the first destructive run.
hash="$(printf 'a%.0s' {1..64})"
cdn=https://res.cloudinary.com/c/image/upload
admin="https://api.cloudinary.com/v1_1/c/resources/image/upload/content_submissions/$hash"
forms=("$cdn/v12/content_submissions/$hash.webp" "$cdn/content_submissions/$hash.webp" "$cdn/w_400/content_submissions/$hash.webp")
sample() { # <function> <secure_url>
  jq -n --arg url "$2" '{secure_url: $url}' > "$evidence/late.uploaded.json"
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
check "a sample served in every form is present" present "$(sample sample_present "${forms[0]}")"
for statuses in "404 200 200 200" "200 404 200 200" "200 200 302 200" "200 200 200 500"; do
  # shellcheck disable=SC2086
  answers $statuses
  check "a sample with $statuses is not present" refused "$(sample sample_present "${forms[0]}")"
done
gone() { # <admin status> <summary of the audit tool>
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

exit "$((failures > 0))"
