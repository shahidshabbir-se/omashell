#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
vendor=$repo/modules/launcher/vendor
manifest=$vendor/UPSTREAM
problems=0

fail() {
  printf 'vendor-launcher-verify: %s\n' "$*" >&2
  problems=1
}

if [[ ! -f $manifest ]]; then
  printf 'vendor-launcher-verify: missing manifest: %s\n' "$manifest" >&2
  exit 1
fi

command -v sha256sum >/dev/null 2>&1 || {
  printf '%s\n' 'vendor-launcher-verify: sha256sum is required.' >&2
  exit 127
}

source_repo=
pinned_commit=
license_name=
license_file=
upstream_paths=()
vendored_names=()
expected_hashes=()

while IFS= read -r line || [[ -n $line ]]; do
  [[ -z $line || $line == '#'* ]] && continue
  read -r key value <<<"$line"
  case $key in
    source) source_repo=$value ;;
    commit) pinned_commit=$value ;;
    license) license_name=$value ;;
    license_file) license_file=$value ;;
    file)
      read -r upstream_path vendored_name expected_hash <<<"$value"
      if [[ -z $upstream_path || -z $vendored_name || ! $expected_hash =~ ^[0-9a-f]{64}$ ]]; then
        fail "malformed file entry: $line"
      else
        upstream_paths+=("$upstream_path")
        vendored_names+=("$vendored_name")
        expected_hashes+=("$expected_hash")
      fi
      ;;
    *) fail "unknown manifest key: $key" ;;
  esac
done <"$manifest"

[[ -n $source_repo ]] || fail 'manifest is missing source'
[[ $pinned_commit =~ ^[0-9a-f]{40}$ ]] || fail "manifest commit is not a full 40-character SHA: ${pinned_commit:-<empty>}"
[[ -n $license_name ]] || fail 'manifest is missing license'
[[ -n $license_file ]] || fail 'manifest is missing license_file'
((${#vendored_names[@]})) || fail 'manifest lists no files'

for index in "${!vendored_names[@]}"; do
  name=${vendored_names[index]}
  expected=${expected_hashes[index]}
  path=$vendor/$name
  if [[ ! -f $path ]]; then
    fail "missing vendored file: modules/launcher/vendor/$name"
    continue
  fi
  read -r actual _ < <(sha256sum -- "$path")
  if [[ $actual != "$expected" ]]; then
    fail "checksum mismatch for modules/launcher/vendor/$name (expected $expected, got $actual)"
    continue
  fi
  if command -v node >/dev/null 2>&1; then
    if ! node --check "$path" >/dev/null 2>&1; then
      fail "node --check failed for modules/launcher/vendor/$name"
    fi
  fi
  printf 'ok %s %s\n' "$name" "$actual"
done

# The manifest is the complete list of vendored JavaScript; stray files would
# be unverified code shipped with the launcher.
shopt -s nullglob
for path in "$vendor"/*.js; do
  name=$(basename -- "$path")
  found=false
  for declared in "${vendored_names[@]}"; do
    if [[ $name == "$declared" ]]; then
      found=true
      break
    fi
  done
  if [[ $found == false ]]; then
    fail "unlisted vendored file: modules/launcher/vendor/$name"
  fi
done
shopt -u nullglob

if [[ -n $license_file ]]; then
  notice=$repo/$license_file
  if [[ ! -f $notice ]]; then
    fail "missing license notice: $license_file"
  elif ! grep -Fq "$license_name License" "$notice"; then
    fail "license notice $license_file does not mention the $license_name License"
  fi
fi

if ((problems)); then
  printf '%s\n' 'vendor-launcher-verify: FAILED' >&2
  exit 1
fi

printf 'vendor-launcher-verify: %d file(s) match %s@%s\n' "${#vendored_names[@]}" "$source_repo" "$pinned_commit"
