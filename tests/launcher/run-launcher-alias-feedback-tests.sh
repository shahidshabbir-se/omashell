#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp_root=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-alias-root.XXXXXX")
tmp_state=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-alias-state.XXXXXX")

cleanup() {
  rm -rf -- "$tmp_root" "$tmp_state"
}
trap cleanup EXIT

# A disposable Quickshell root: qs.modules and qs.config point at this checkout
# while the harness stays outside the repository. The harness Loaders resolve
# modules/launcher/* relative to this root.
ln -s "$repo/modules" "$tmp_root/modules"
ln -s "$repo/config" "$tmp_root/config"
cp "$repo/tests/launcher/LauncherAliasFeedbackHarness.qml" "$tmp_root/shell.qml"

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
  printf 'run-launcher-alias-feedback-tests.sh: quickshell not found in PATH\n' >&2
  exit 127
fi

log="$tmp_state/test.log"
if ! timeout 25 "$qs_bin" -p "$tmp_root/shell.qml" >"$log" 2>&1; then
  cat "$log"
  printf 'launcher alias/feedback leaf test failed\n' >&2
  exit 1
fi
if ! grep -Fq 'TEST PASS' "$log"; then
  cat "$log"
  printf 'launcher alias/feedback leaf test did not report TEST PASS\n' >&2
  exit 1
fi

printf 'Launcher alias/feedback leaf metrics and signals pass.\n'
