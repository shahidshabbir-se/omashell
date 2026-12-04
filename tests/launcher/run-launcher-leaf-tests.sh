#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp_root=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-leaf-root.XXXXXX")
tmp_state=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-leaf-state.XXXXXX")

cleanup() {
  rm -rf -- "$tmp_root" "$tmp_state"
}
trap cleanup EXIT

# A disposable Quickshell root: qs.modules and qs.config point at this checkout
# while the harness stays outside the repository.
ln -s "$repo/modules" "$tmp_root/modules"
ln -s "$repo/config" "$tmp_root/config"
cp "$repo/tests/launcher/LauncherLeafHarness.qml" "$tmp_root/shell.qml"

export HOME="$tmp_state/home"
export XDG_STATE_HOME="$tmp_state/state"
export XDG_RUNTIME_DIR="$tmp_state/runtime"
export XDG_CONFIG_HOME="$tmp_state/config"
mkdir -p "$HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME/hypr"
chmod 700 "$XDG_RUNTIME_DIR"

# Never touch the live desktop.
unset WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE || true
export QT_QPA_PLATFORM=offscreen
export NO_COLOR=1

qs_bin=$(command -v quickshell || command -v qs || true)
if [[ -z $qs_bin ]]; then
  printf 'run-launcher-leaf-tests.sh: quickshell not found in PATH\n' >&2
  exit 127
fi

fail() {
  printf 'launcher leaf test failed: %s\n' "$1" >&2
  exit 1
}

run_phase() {
  local phase=$1
  local log="$tmp_state/$phase.log"
  if ! env OMASHELL_LAUNCHER_LEAF_PHASE="$phase" \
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

run_phase row
run_phase footer
run_phase actions

printf 'Launcher leaf metrics pass.\n'
