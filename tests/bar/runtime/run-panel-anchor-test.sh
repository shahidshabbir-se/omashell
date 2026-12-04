#!/usr/bin/env bash
# Launcher/bar panel anchor parity regression.
#
# The launcher and the bar must open a panel at the same place. This starts a
# disposable headless Sway, runs this checkout's shell.qml, and for every
# advertised panel command:
#
#   1. captures the panel opened from a bar activation,
#   2. captures the same panel opened through `runLauncher <id>`,
#   3. asserts both layer bounds are identical (within 1px),
#   4. asserts a second `runLauncher` toggles the panel closed.
#
# It also asserts each launcher command's panel carries the expected layer
# namespace, and that a panel without a bar widget falls back instead of
# failing. Screenshots are kept under OMASHELL_EVIDENCE_DIR (default
# /tmp/omashell-panel-anchor-evidence) for inspection.
#
# Nothing here touches the live session: HOME, XDG_CONFIG_HOME,
# XDG_STATE_HOME, XDG_RUNTIME_DIR, and the compositor are private, and live
# display/session variables are unset before the test starts.
#
# Requirements: headless-capable sway, Quickshell, grim, python3 with Pillow,
# dbus-run-session. When one is missing the test prints SKIP and exits 0.
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)
runtime=$(mktemp -d "${TMPDIR:-/tmp}/omashell-panel-anchor.XXXXXX")
evidence=${OMASHELL_EVIDENCE_DIR:-${TMPDIR:-/tmp}/omashell-panel-anchor-evidence}
sway_pid=
qs_pid=

cleanup() {
  if [[ -n $qs_pid ]]; then
    kill "$qs_pid" 2>/dev/null || true
    wait "$qs_pid" 2>/dev/null || true
  fi
  if [[ -n $sway_pid ]]; then
    kill "$sway_pid" 2>/dev/null || true
    wait "$sway_pid" 2>/dev/null || true
  fi
  rm -rf -- "$runtime"
}
trap cleanup EXIT

QUICKSHELL=${QUICKSHELL:-$(command -v quickshell || command -v qs || true)}
SWAY=${SWAY:-$(command -v sway || true)}
GRIM=${GRIM:-$(command -v grim || true)}

missing=()
[[ -n $SWAY && -x $SWAY ]] || missing+=(sway)
[[ -n $QUICKSHELL && -x $QUICKSHELL ]] || missing+=(quickshell)
[[ -n $GRIM && -x $GRIM ]] || missing+=(grim)
for tool in python3 jq dbus-run-session dbus-daemon; do
  command -v "$tool" >/dev/null 2>&1 || missing+=( "$tool" )
done
if ! python3 -c 'import PIL' >/dev/null 2>&1; then missing+=(python3-pillow); fi
if ((${#missing[@]})); then
  printf 'SKIP: panel anchor parity needs %s\n' "${missing[*]}"
  exit 0
fi

rm -rf -- "$evidence"
mkdir -p "$evidence"

chmod 700 "$runtime"
mkdir -p "$runtime/config/omashell" "$runtime/home"
cp -a "$repo"/{common,config,modules,assets} "$runtime/"

# Add the notifications widget (not on the default bar) so every advertised
# panel command except the wallpaper overlay has a real bar anchor to compare.
cat > "$runtime/config/omashell/shell.json" <<'JSON'
{
  "version": 1,
  "bar": {
    "position": "top",
    "left": ["logo", "workspaces"],
    "centerBegin": ["indicators"],
    "center": ["clock"],
    "centerEnd": ["worldclock", "weather"],
    "right": ["music", "notifications", "bluetooth", "network", "audio", "display", "power"]
  }
}
JSON

# Test-only IPC that reaches the shell's own dispatch helpers. Kept outside the
# repository checkout so the production shell has no test hooks.
python3 - "$repo/shell.qml" "$runtime/shell.qml" <<'PY'
import sys

source, target = sys.argv[1], sys.argv[2]
text = open(source, encoding="utf-8").read()
marker = '    target: "omashell"\n'
if marker not in text:
    raise SystemExit("shell.qml: IPC target marker not found")
inject = '''    function testBarAnchor(widgetId: string): string { return String(shell.barAnchorXFor(widgetId)) }
    function testPanelCommands(): string {
      var out = []
      for (var id in shell.launcherCapabilities) {
        var entry = shell.launcherCapabilities[id]
        if (entry && entry.panel) out.push(id)
      }
      return JSON.stringify(out)
    }
    function testActionCommands(): string {
      var out = []
      for (var id in shell.launcherCapabilities) {
        var entry = shell.launcherCapabilities[id]
        if (entry && entry.action) out.push(id)
      }
      return JSON.stringify(out)
    }
    function testPanelState(id: string): string {
      var entry = shell.launcherCapabilities[id]
      if (!entry || !entry.panel) return JSON.stringify({ known: false })
      var barId = shell.panelIdFor(entry.panel)
      return JSON.stringify({
        known: true,
        barId: barId,
        opened: entry.panel.opened === true,
        anchorX: entry.panel.anchorX === undefined ? null : entry.panel.anchorX,
        contentHeight: entry.panel.cardContentHeight === undefined ? null : entry.panel.cardContentHeight,
        namespace: entry.panel.layerNamespace || "",
        barAnchor: barId === "" ? -1 : shell.barAnchorXFor(barId)
      })
    }
    function testBarDispatch(widgetId: string): bool {
      var bar = shell.barForFocusedScreen()
      if (!bar) return false
      var x = bar.anchorXFor(widgetId)
      if (x < 0) return false
      bar.widgetActivated(widgetId, x)
      return true
    }
    function testCloseAll(): void { shell.closePanels() }
'''
text = text.replace(marker, marker + inject, 1)
open(target, "w", encoding="utf-8").write(text)
PY

printf '%s\n' 'output * resolution 1280x720' 'output * bg #000000 solid_color' 'seat * fallback true' 'xwayland disable' > "$runtime/sway.conf"

export XDG_RUNTIME_DIR="$runtime" XDG_CONFIG_HOME="$runtime/config" HOME="$runtime/home"
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 QT_QPA_PLATFORM=wayland
unset WAYLAND_DISPLAY SWAYSOCK HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS

"$SWAY" -c "$runtime/sway.conf" >"$runtime/sway.log" 2>&1 &
sway_pid=$!
for _ in {1..50}; do
  socket=$(find "$runtime" -maxdepth 1 -type s -name 'wayland-*' -printf '%f\n' | head -1)
  [[ -z $socket ]] || break
  sleep .1
done
if [[ -z ${socket:-} ]]; then
  cat "$runtime/sway.log" >&2
  printf 'FAIL: headless sway did not start\n' >&2
  exit 1
fi
export WAYLAND_DISPLAY=$socket

GRIM=$GRIM
export GRIM

dbus-run-session -- bash -s -- "$runtime" "$runtime/qs.log" "$evidence" "$QUICKSHELL" <<'INNER'
set -euo pipefail
runtime=$1
log=$2
evidence=$3
QUICKSHELL=$4
qs_pid=
system_bus_pid=
trap '
  if [[ -n $qs_pid ]]; then kill "$qs_pid" 2>/dev/null || true; wait "$qs_pid" 2>/dev/null || true; fi
  if [[ -n $system_bus_pid ]]; then kill "$system_bus_pid" 2>/dev/null || true; fi
' EXIT

# Give the shell a private system bus too: the real one carries the host's
# Bluetooth adapter and UPower, and opening those panels would start hardware
# discovery on this machine. With a private bus those capabilities are simply
# absent, exactly as on a machine without the hardware.
system_bus=$(dbus-daemon --session --fork --print-address=1 --print-pid=1)
DBUS_SYSTEM_BUS_ADDRESS=$(sed -n 1p <<<"$system_bus")
system_bus_pid=$(sed -n 2p <<<"$system_bus")
export DBUS_SYSTEM_BUS_ADDRESS

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  cat "$log" >&2
  exit 1
}

norm_bool() {
  local value=${1//[[:space:]]/}
  value=${value#\"}
  value=${value%\"}
  printf '%s' "${value,,}"
}

call() {
  local attempts=0
  while :; do
    if "$QUICKSHELL" -p "$runtime" ipc call omashell "$@" 2>/dev/null; then return 0; fi
    ((++attempts < 40)) || return 1
    sleep .1
  done
}

settle() { sleep "${1:-0.8}"; }

# Wait until the open panel's content stops changing size. Asynchronous panel
# content (the network scan, weather fetch) must settle before a screenshot,
# or a height difference between the two dispatches looks like a position bug.
wait_stable() {
  local id=$1 previous="" current stable=0
  for _ in {1..60}; do
    current=$(call testPanelState "$id" | jq -r '.contentHeight')
    if [[ $current == "$previous" ]]; then
      ((++stable))
      ((stable < 2)) || { sleep .2; return 0; }
    else
      stable=0
    fi
    previous=$current
    sleep .15
  done
  fail "$id content never settled"
}

# Bounding box of the pixels that differ from the baseline, ignoring the bar
# strip. Prints "x y w h", or "none" when nothing changed.
bbox_of() {
  python3 - "$1" "$2" <<'PY'
import sys
from PIL import Image, ImageChops

base = Image.open(sys.argv[1]).convert("RGB")
shot = Image.open(sys.argv[2]).convert("RGB")
width, height = base.size
bar_height = 28
region = (0, bar_height, width, height)
diff = ImageChops.difference(base.crop(region).convert("L"), shot.crop(region).convert("L"))
diff = diff.point(lambda pixel: 255 if pixel > 12 else 0)
box = diff.getbbox()
if box is None:
    print("none")
else:
    print(box[0], box[1] + bar_height, box[2] - box[0], box[3] - box[1])
PY
}

same_bbox() {
  local label=$1 left=$2 right=$3
  if [[ $left == none || $right == none ]]; then
    [[ $left == "$right" ]] || fail "$label: one dispatch painted nothing ($left vs $right)"
    fail "$label: neither dispatch painted a panel"
  fi
  read -r lx ly lw lh <<<"$left"
  read -r rx ry rw rh <<<"$right"
  local delta
  for delta in "$((lx - rx))" "$((ly - ry))" "$((lw - rw))" "$((lh - rh))"; do
    ((delta >= -1 && delta <= 1)) || fail "$label: layer bounds differ ($left vs $right)"
  done
  printf 'ok: %s layer bounds identical (%s)\n' "$label" "$left"
}

expected_namespace() {
  case $1 in
    omashell:calendar) printf '%s' omashell-calendar ;;
    omashell:weather) printf '%s' omashell-weather ;;
    omashell:world-clock) printf '%s' omashell-world-clock ;;
    omashell:network) printf '%s' omashell-network ;;
    omashell:audio) printf '%s' omashell-audio ;;
    omashell:display) printf '%s' omashell-display ;;
    omashell:notifications) printf '%s' omashell-notifications-panel ;;
    omashell:wallpaper) printf '%s' omashell-wallpaper ;;
    omashell:bluetooth) printf '%s' omashell-bluetooth ;;
    omashell:music) printf '%s' omashell-music ;;
    omashell:power) printf '%s' omashell-power ;;
    *) printf '%s' '' ;;
  esac
}

"$QUICKSHELL" -p "$runtime" >"$log" 2>&1 &
qs_pid=$!
for _ in {1..80}; do
  if grep -Fq 'Configuration Loaded' "$log"; then break; fi
  if ! kill -0 "$qs_pid" 2>/dev/null; then cat "$log"; fail 'Quickshell exited during startup'; fi
  sleep .1
done
call testPanelCommands >/dev/null || fail 'shell never answered IPC'

# An unknown id must stay a real rejection, not a silent success.
result=$(call runLauncher omashell:definitely-not-a-command) || fail 'runLauncher unknown id failed'
[[ $(norm_bool "$result") == false ]] || fail "runLauncher accepted an unknown id: $result"

# A widget that is not on the bar has no anchor; callers must get -1 (the
# panel's own fallback) instead of a bogus coordinate or a failure.
ghost=$(call testBarAnchor definitely-not-on-the-bar) || fail 'testBarAnchor for a missing widget failed'
[[ $ghost == -1 ]] || fail "missing widget anchor is '$ghost', expected -1"

# Ordinary actions stay in the same table and still dispatch.
actions=$(call testActionCommands) || fail 'testActionCommands failed'
for action in omashell:clipboard omashell:dnd; do
  jq -e --arg id "$action" 'index($id)' >/dev/null <<<"$actions" || fail "$action is missing from the capability table"
done
dnd_before=$(call notificationsState | jq -r '.dnd')
result=$(call runLauncher omashell:dnd) || fail 'runLauncher omashell:dnd failed'
[[ $(norm_bool "$result") == true ]] || fail 'runLauncher omashell:dnd reported failure'
dnd_after=$(call notificationsState | jq -r '.dnd')
[[ $dnd_after != "$dnd_before" ]] || fail 'omashell:dnd did not toggle Do Not Disturb'

commands=$(call testPanelCommands) || fail 'testPanelCommands failed'
mapfile -t ids < <(jq -r '.[]' <<<"$commands")
((${#ids[@]})) || fail 'no panel commands advertised'

for id in "${ids[@]}"; do
  slug=${id#omashell:}
  state=$(call testPanelState "$id") || fail "testPanelState $id failed"
  [[ $(jq -r '.known' <<<"$state") == true ]] || fail "$id is not a panel command"
  bar_id=$(jq -r '.barId' <<<"$state")
  expected=$(expected_namespace "$id")
  actual=$(jq -r '.namespace' <<<"$state")
  if [[ -n $expected ]]; then
    [[ $actual == "$expected" ]] || fail "$id layer namespace is '$actual', expected '$expected'"
  fi

  call testCloseAll >/dev/null || fail "closeAll before $id failed"
  settle 0.6
  "$GRIM" "$evidence/$slug-base.png"

  bar_opened=false
  anchor=null
  if [[ -n $bar_id ]]; then
    anchor=$(call testBarAnchor "$bar_id") || fail "testBarAnchor $bar_id failed"
    if [[ $anchor != -1 ]]; then
      result=$(call testBarDispatch "$bar_id") || fail "bar dispatch for $bar_id failed"
      [[ $(norm_bool "$result") == true ]] || fail "bar dispatch for $bar_id was rejected"
      wait_stable "$id"
      settle .2
      "$GRIM" "$evidence/$slug-bar.png"
      state=$(call testPanelState "$id") || fail "testPanelState $id failed after bar dispatch"
      [[ $(jq -r '.opened' <<<"$state") == true ]] || fail "$id did not open from a bar activation"
      [[ $(jq -r '.anchorX' <<<"$state") == "$anchor" ]] \
        || fail "$id anchorX $(jq -r '.anchorX' <<<"$state") != bar anchor $anchor"
      bar_opened=true
      call testCloseAll >/dev/null || fail "closeAll after bar dispatch for $id failed"
      settle 0.6
    fi
  fi

  result=$(call runLauncher "$id") || fail "runLauncher $id failed"
  [[ $(norm_bool "$result") == true ]] || fail "runLauncher $id reported failure"
  wait_stable "$id"
  settle .2
  "$GRIM" "$evidence/$slug-launcher.png"
  state=$(call testPanelState "$id") || fail "testPanelState $id failed after runLauncher"
  [[ $(jq -r '.opened' <<<"$state") == true ]] || fail "$id did not open from the launcher"
  launcher_anchor=$(jq -r '.anchorX' <<<"$state")
  if $bar_opened; then
    [[ $launcher_anchor == "$anchor" ]] \
      || fail "$id launcher anchorX $launcher_anchor != bar anchor $anchor"
    same_bbox "$slug" "$(bbox_of "$evidence/$slug-base.png" "$evidence/$slug-bar.png")" \
      "$(bbox_of "$evidence/$slug-base.png" "$evidence/$slug-launcher.png")"
  else
    # No bar widget: the panel still opens and keeps its own fallback anchor.
    [[ $launcher_anchor == -1 || $launcher_anchor == null ]] \
      || fail "$id without a bar widget got anchorX $launcher_anchor"
    printf 'ok: %s opens from the launcher without a bar anchor\n' "$slug"
  fi

  result=$(call runLauncher "$id") || fail "second runLauncher $id failed"
  [[ $(norm_bool "$result") == true ]] || fail "second runLauncher $id reported failure"
  settle 0.5
  state=$(call testPanelState "$id") || fail "testPanelState $id failed after second runLauncher"
  [[ $(jq -r '.opened' <<<"$state") == false ]] || fail "$id did not toggle closed on a second launch"

  call testCloseAll >/dev/null || fail "closeAll after $id failed"
  settle 0.4
done

# IPC toggles use the same bar anchor as a click, so a keybinding, a bar click,
# and a launcher command all put the panel in one place.
for entry in "toggleWeather:omashell:weather" "toggleWorldClock:omashell:world-clock" "toggleCalendar:omashell:calendar"; do
  verb=${entry%%:*}
  id=${entry#*:}
  state=$(call testPanelState "$id") || fail "testPanelState $id failed before $verb"
  bar_id=$(jq -r '.barId' <<<"$state")
  anchor=$(call testBarAnchor "$bar_id") || fail "testBarAnchor $bar_id failed"
  call "$verb" >/dev/null || fail "$verb failed"
  settle 0.5
  state=$(call testPanelState "$id")
  [[ $(jq -r '.opened' <<<"$state") == true ]] || fail "$verb did not open $id"
  [[ $(jq -r '.anchorX' <<<"$state") == "$anchor" ]] \
    || fail "$verb anchorX $(jq -r '.anchorX' <<<"$state") != bar anchor $anchor"
  call "$verb" >/dev/null || fail "second $verb failed"
  settle 0.4
  state=$(call testPanelState "$id")
  [[ $(jq -r '.opened' <<<"$state") == false ]] || fail "second $verb did not close $id"
  call testCloseAll >/dev/null
  printf 'ok: %s uses the bar anchor\n' "$verb"
done

# Wallpaper and calendar are the two commands the report called out, and both
# must dispatch and toggle from the launcher. The mapping is asserted in the
# loop above; wallpaper is the centered overlay with no bar widget.
for id in omashell:wallpaper omashell:calendar; do
  result=$(call runLauncher "$id") || fail "runLauncher $id failed"
  [[ $(norm_bool "$result") == true ]] || fail "runLauncher $id reported failure"
  settle 0.5
  state=$(call testPanelState "$id")
  [[ $(jq -r '.opened' <<<"$state") == true ]] || fail "$id did not open"
  result=$(call runLauncher "$id") || fail "second runLauncher $id failed"
  [[ $(norm_bool "$result") == true ]] || fail "second runLauncher $id reported failure"
  settle 0.5
  state=$(call testPanelState "$id")
  [[ $(jq -r '.opened' <<<"$state") == false ]] || fail "$id did not toggle closed"
  call testCloseAll >/dev/null
done

printf 'PASS: launcher dispatch matches bar dispatch for %d panel commands.\n' "${#ids[@]}"
printf 'Screenshots: %s\n' "$evidence"
INNER
