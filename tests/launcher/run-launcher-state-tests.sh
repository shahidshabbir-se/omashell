#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp_root=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-state-root.XXXXXX")
tmp_state=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-state-state.XXXXXX")

cleanup() {
  rm -rf -- "$tmp_root" "$tmp_state"
}
trap cleanup EXIT

# A disposable Quickshell root: qs.modules points at this checkout while the
# harness stays outside the repository.
ln -s "$repo/modules" "$tmp_root/modules"
cp "$repo/tests/launcher/LauncherStateHarness.qml" "$tmp_root/shell.qml"

export HOME="$tmp_state/home"
export XDG_STATE_HOME="$tmp_state/state"
export XDG_RUNTIME_DIR="$tmp_state/runtime"
mkdir -p "$HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# Never touch the live desktop or live state.
unset WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE || true
export QT_QPA_PLATFORM=offscreen
export NO_COLOR=1

qs_bin=$(command -v quickshell || command -v qs || true)
if [[ -z $qs_bin ]]; then
  printf 'run-launcher-state-tests.sh: quickshell not found in PATH\n' >&2
  exit 127
fi

state_parent="$XDG_STATE_HOME/omashell"
state_dir="$state_parent/launcher"
state_file="$state_dir/launcher.json"
fallback_parent="$HOME/.local/state/omashell"
fallback_dir="$fallback_parent/launcher"
fallback_file="$fallback_dir/launcher.json"

fail() {
  printf 'launcher state test failed: %s\n' "$1" >&2
  exit 1
}

run_phase() {
  local phase=$1
  local log="$tmp_state/$phase.log"
  if ! env OMASHELL_LAUNCHER_STATE_PHASE="$phase" \
    timeout 25 "$qs_bin" -p "$tmp_root/shell.qml" >"$log" 2>&1
  then
    cat "$log"
    fail "phase $phase"
  fi
  if ! grep -Fq 'TEST PASS' "$log"; then
    cat "$log"
    fail "phase $phase did not report TEST PASS"
  fi
  printf 'ok: %s\n' "$phase"
}

run_phase_umask() {
  local phase=$1
  local log="$tmp_state/$phase-umask.log"
  if ! (
    umask 000
    env OMASHELL_LAUNCHER_STATE_PHASE="$phase" \
      timeout 25 "$qs_bin" -p "$tmp_root/shell.qml" >"$log" 2>&1
  )
  then
    cat "$log"
    fail "phase $phase under umask 000"
  fi
  if ! grep -Fq 'TEST PASS' "$log"; then
    cat "$log"
    fail "phase $phase under umask 000 did not report TEST PASS"
  fi
  printf 'ok: %s (umask 000)\n' "$phase"
}

run_phase_without_xdg() {
  local phase=$1
  local log="$tmp_state/$phase.log"
  if ! env -u XDG_STATE_HOME OMASHELL_LAUNCHER_STATE_PHASE="$phase" \
    timeout 25 "$qs_bin" -p "$tmp_root/shell.qml" >"$log" 2>&1
  then
    cat "$log"
    fail "phase $phase"
  fi
  if ! grep -Fq 'TEST PASS' "$log"; then
    cat "$log"
    fail "phase $phase did not report TEST PASS"
  fi
  printf 'ok: %s\n' "$phase"
}

run_phase_without_home() {
  local phase=$1
  local log="$tmp_state/$phase.log"
  if ! env -u XDG_STATE_HOME -u HOME OMASHELL_LAUNCHER_STATE_PHASE="$phase" \
    timeout 25 "$qs_bin" -p "$tmp_root/shell.qml" >"$log" 2>&1
  then
    cat "$log"
    fail "phase $phase"
  fi
  if ! grep -Fq 'TEST PASS' "$log"; then
    cat "$log"
    fail "phase $phase did not report TEST PASS"
  fi
  printf 'ok: %s\n' "$phase"
}

check_document() {
  python3 - "$1" <<'PY'
import json
import os
import stat
import sys

path = sys.argv[1]
with open(path, "rb") as handle:
    raw = handle.read()
assert raw.endswith(b"\n") and not raw.endswith(b"\n\n"), "document needs exactly one trailing newline"
doc = json.loads(raw)
assert doc["version"] == 1, doc
assert list(doc["usage"]) == ["firefox"], doc["usage"]
entry = doc["usage"]["firefox"]
assert entry["anchor"] == 1800000000, entry
assert entry["openedAt"] == 1800000000000, entry
assert entry["searchTerms"] == [{"term": "web", "at": 1800000000000}], entry
assert doc["preferences"]["aliases"] == {"firefox": "web"}, doc["preferences"]
assert "__proto__" not in doc["usage"], doc["usage"]
assert "constructor" not in doc["usage"], doc["usage"]
assert "prototype" not in doc["usage"], doc["usage"]
assert "__proto__" not in doc["preferences"]["aliases"], doc["preferences"]
assert "constructor" not in doc["preferences"]["aliases"], doc["preferences"]
assert doc["preferences"]["favorites"] == ["firefox"], doc["preferences"]
assert doc["preferences"]["disabled"] == ["noise"], doc["preferences"]
mode = stat.S_IMODE(os.stat(os.path.dirname(path)).st_mode)
assert mode == 0o700, "state directory mode is %o, want 700" % mode
PY
}

seed_file() {
  install -d -m 700 "$state_dir"
  cat > "$state_file"
  chmod 600 "$state_file"
}

# Missing document: no error, defaults, and no file created just by loading.
rm -f -- "$state_file"
run_phase missing
[[ ! -e $state_file ]] || fail "missing phase created $state_file"

# A pre-existing 0755 shared directory is left alone. The launcher's own 0700
# subdirectory keeps the document private even under a permissive umask, where
# FileView's atomic create would otherwise make a world-readable file.
rm -rf -- "$state_parent"
mkdir -p "$state_parent"
chmod 0755 "$state_parent"
run_phase_umask write
[[ -f $state_file ]] || fail "write phase did not create $state_file"
[[ $(stat -c %a "$state_parent") == 755 ]] \
  || fail "shared state directory mode was changed"
[[ $(stat -c %a "$state_dir") == 700 ]] \
  || fail "launcher state directory is not private"
check_document "$state_file"

# A valid document loads back with usage and preferences intact.
seed_file <<'JSON'
{
  "version": 1,
  "usage": {
    "firefox": {
      "anchor": 1800000000,
      "openedAt": 1800000000000,
      "searchTerms": [
        { "term": "web", "at": 1800000000000 }
      ]
    }
  },
  "preferences": {
    "aliases": { "firefox": "web" },
    "favorites": ["firefox"],
    "disabled": ["noise"]
  }
}
JSON
run_phase read

# An update that arrives before the document finishes loading is merged with
# the on-disk usage instead of dropping it.
seed_file <<'JSON'
{
  "version": 1,
  "usage": {
    "seeded": { "anchor": 1700000000, "openedAt": 1700000000000, "searchTerms": [] }
  },
  "preferences": {
    "aliases": { "seeded": "disk" },
    "favorites": ["seeded"],
    "disabled": []
  }
}
JSON
run_phase preload
python3 - "$state_file" <<'PY'
import json
import sys

doc = json.load(open(sys.argv[1]))
assert set(doc["usage"]) == {"firefox", "seeded"}, doc["usage"]
assert doc["preferences"]["favorites"] == ["seeded", "firefox"], doc["preferences"]
assert doc["preferences"]["aliases"] == {"seeded": "disk", "firefox": "web"}, doc["preferences"]
PY

# A malformed document falls back to defaults and is replaced on the next
# explicit update, then loads cleanly.
printf '{ this is not json' > "$state_file"
run_phase malformed
check_document "$state_file"
run_phase verify

# A document from a newer format is read-only and is left byte-identical.
printf '{"version": 9, "usage": {"x": {"anchor": 1}}}\n' > "$state_file"
cp "$state_file" "$tmp_state/future-original.json"
run_phase future
cmp -s "$state_file" "$tmp_state/future-original.json" \
  || fail "future phase modified a newer-format document"

# An unreadable document is not treated as missing and is never overwritten.
if [[ $EUID -ne 0 ]]; then
  seed_file <<'JSON'
{
  "version": 1,
  "usage": {
    "firefox": { "anchor": 1800000000, "openedAt": 1800000000000, "searchTerms": [] }
  },
  "preferences": { "aliases": {}, "favorites": [], "disabled": [] }
}
JSON
  cp "$state_file" "$tmp_state/unreadable-original.json"
  chmod 000 "$state_file"
  run_phase unreadable
  chmod 600 "$state_file"
  cmp -s "$state_file" "$tmp_state/unreadable-original.json" \
    || fail "unreadable phase modified an unreadable document"
else
  printf 'skip: unreadable permission test needs a non-root user\n'
fi

# A path that exists but is not a regular file is also not missing.
rm -f -- "$state_file"
mkdir "$state_file"
run_phase unreadable
[[ -d $state_file ]] || fail "not-a-file phase replaced the path"
rmdir "$state_file"

# XDG_STATE_HOME unset falls back to HOME/.local/state.
rm -rf -- "$HOME/.local"
run_phase_without_xdg fallback
[[ -f $fallback_file ]] || fail "fallback phase did not create $fallback_file"
check_document "$fallback_file"

# No state directory at all: loaded defaults, memory-only updates, no writes.
run_phase_without_home nodir

printf 'Launcher state tests passed.\n'
