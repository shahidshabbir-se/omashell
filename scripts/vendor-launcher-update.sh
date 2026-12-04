#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
vendor_rel=modules/launcher/vendor
vendor=$repo/$vendor_rel
manifest=$vendor/UPSTREAM
raw_base=https://raw.githubusercontent.com

usage() {
  printf '%s\n' \
    'Usage: ./scripts/vendor-launcher-update.sh --commit SHA [--dry-run] [--yes]' \
    '' \
    'Re-vendors the launcher ranking files from a specific oma-cast commit.' \
    'Downloads the pinned manifest file list, prints hash changes and a unified' \
    'diff, then writes the new bytes and manifest only after confirmation.' \
    'It never commits and never follows a branch or tag; pass a full SHA.' \
    '' \
    '  --commit SHA  full 40-character lowercase commit to vendor' \
    '  --dry-run     show hashes and diff, write nothing' \
    '  --yes, -y     apply without the interactive confirmation' \
    '  --help, -h    show this help'
}

commit=
dry_run=false
assume_yes=false

while (($#)); do
  case $1 in
    --commit)
      (($# >= 2)) || { usage >&2; exit 2; }
      commit=$2
      shift 2
      ;;
    --commit=*)
      commit=${1#*=}
      shift
      ;;
    --dry-run) dry_run=true; shift ;;
    --yes|-y) assume_yes=true; shift ;;
    --help|-h) usage; exit 0 ;;
    *)
      printf 'vendor-launcher-update: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z $commit ]]; then
  printf '%s\n' 'vendor-launcher-update: --commit is required.' >&2
  usage >&2
  exit 2
fi
if [[ ! $commit =~ ^[0-9a-f]{40}$ ]]; then
  printf 'vendor-launcher-update: --commit must be a full 40-character lowercase SHA (got: %s)\n' "$commit" >&2
  exit 2
fi
if [[ ! -f $manifest ]]; then
  printf 'vendor-launcher-update: missing manifest: %s\n' "$vendor_rel/UPSTREAM" >&2
  exit 1
fi

for tool in curl sha256sum diff mktemp install; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'vendor-launcher-update: %s is required.\n' "$tool" >&2
    exit 127
  fi
done

source_repo=
pinned_commit=
license_name=
license_file=
upstream_paths=()
vendored_names=()
old_hashes=()

while IFS= read -r line || [[ -n $line ]]; do
  [[ -z $line || $line == '#'* ]] && continue
  read -r key value <<<"$line"
  case $key in
    source) source_repo=$value ;;
    commit) pinned_commit=$value ;;
    license) license_name=$value ;;
    license_file) license_file=$value ;;
    file)
      read -r upstream_path vendored_name old_hash <<<"$value"
      if [[ -z $upstream_path || -z $vendored_name || ! $old_hash =~ ^[0-9a-f]{64}$ ]]; then
        printf 'vendor-launcher-update: malformed manifest file entry: %s\n' "$line" >&2
        exit 1
      fi
      upstream_paths+=("$upstream_path")
      vendored_names+=("$vendored_name")
      old_hashes+=("$old_hash")
      ;;
    *)
      printf 'vendor-launcher-update: unknown manifest key: %s\n' "$key" >&2
      exit 1
      ;;
  esac
done <"$manifest"

if [[ -z $source_repo || -z $pinned_commit || -z $license_name || -z $license_file ]]; then
  printf '%s\n' 'vendor-launcher-update: manifest is missing source, commit, license, or license_file.' >&2
  exit 1
fi
if ((${#vendored_names[@]} == 0)); then
  printf '%s\n' 'vendor-launcher-update: manifest lists no files.' >&2
  exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-vendor.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p -- "$work/new"

new_hashes=()
for index in "${!upstream_paths[@]}"; do
  url="$raw_base/$source_repo/$commit/${upstream_paths[index]}"
  if ! curl -fsSL --proto '=https' --tlsv1.2 --max-time 60 -o "$work/new/$index" -- "$url"; then
    printf 'vendor-launcher-update: could not download %s from commit %s\n' "${upstream_paths[index]}" "$commit" >&2
    exit 1
  fi
  if [[ ! -s $work/new/$index ]]; then
    printf 'vendor-launcher-update: downloaded an empty file for %s\n' "${upstream_paths[index]}" >&2
    exit 1
  fi
  read -r new_hash _ < <(sha256sum -- "$work/new/$index")
  new_hashes+=("$new_hash")
done

changed=false
for index in "${!vendored_names[@]}"; do
  if [[ ${new_hashes[index]} != "${old_hashes[index]}" ]]; then changed=true; fi
done
pin_changed=false
if [[ $commit != "$pinned_commit" ]]; then pin_changed=true; fi

if [[ $changed == false && $pin_changed == false ]]; then
  printf 'vendor-launcher-update: already vendored %s@%s; nothing to do.\n' "$source_repo" "$commit"
  exit 0
fi

printf 'source: https://github.com/%s\n' "$source_repo"
printf 'pinned: %s\n' "$pinned_commit"
printf 'target: %s\n\n' "$commit"
for index in "${!vendored_names[@]}"; do
  state=unchanged
  if [[ ${new_hashes[index]} != "${old_hashes[index]}" ]]; then state=changed; fi
  printf '  %-32s -> %-16s %s\n' "${upstream_paths[index]}" "${vendored_names[index]}" "$state"
  printf '    %s\n' "${old_hashes[index]}"
  printf '    %s\n' "${new_hashes[index]}"
done

for index in "${!vendored_names[@]}"; do
  [[ ${new_hashes[index]} == "${old_hashes[index]}" ]] && continue
  printf '\n--- %s/%s vs %s@%s:%s\n' "$vendor_rel" "${vendored_names[index]}" "$source_repo" "$commit" "${upstream_paths[index]}"
  diff -u \
    --label "a/$vendor_rel/${vendored_names[index]}" \
    --label "b/$vendor_rel/${vendored_names[index]}" \
    "$vendor/${vendored_names[index]}" "$work/new/$index" || true
done

if [[ $changed == false ]]; then
  printf '\nThe bytes are unchanged; only the pinned commit moves.\n'
fi

if [[ $dry_run == true ]]; then
  printf '\nDry run: no files written.\n'
  exit 0
fi

if [[ $assume_yes == false ]]; then
  if [[ ! -t 0 ]]; then
    printf '%s\n' 'vendor-launcher-update: refusing to write without --yes when stdin is not a terminal.' >&2
    exit 1
  fi
  printf '\nApply these changes to %s? [y/N] ' "$vendor_rel"
  read -r reply || reply=
  if [[ ! $reply =~ ^[Yy]$ ]]; then
    printf 'Aborted; no files written.\n'
    exit 1
  fi
fi

for index in "${!vendored_names[@]}"; do
  install -m644 -- "$work/new/$index" "$vendor/${vendored_names[index]}"
done

new_manifest=$work/UPSTREAM
{
  printf '%s\n' \
    '# Provenance for the byte-identical launcher files vendored in this directory.' \
    '# Machine-readable; scripts/vendor-launcher-verify.sh reads it offline and' \
    '# scripts/vendor-launcher-update.sh rewrites it. Do not edit by hand.' \
    '#' \
    '# Keys: `source` (owner/repo), `commit` (full 40-character SHA), `license`,' \
    '# `license_file` (repo-relative notice), and one `file` line per vendored file:' \
    '# upstream path, vendored name, SHA256 of the exact bytes.'
  printf 'source %s\n' "$source_repo"
  printf 'commit %s\n' "$commit"
  printf 'license %s\n' "$license_name"
  printf 'license_file %s\n' "$license_file"
  for index in "${!vendored_names[@]}"; do
    printf 'file %s %s %s\n' "${upstream_paths[index]}" "${vendored_names[index]}" "${new_hashes[index]}"
  done
} >"$new_manifest"
mv -- "$new_manifest" "$manifest"

printf '\nUpdated %s to %s.\n' "$vendor_rel" "$commit"
"$repo/scripts/vendor-launcher-verify.sh"
printf '\nNext: review the diff, re-check upstream licensing in %s, run the launcher tests, and commit separately.\n' "$license_file"
