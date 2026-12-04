#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
qs=$(command -v quickshell || command -v qs || true)
for dependency in sway wl-copy wl-paste wtype jq python3; do
  command -v "$dependency" >/dev/null || { printf 'SKIP: clipboard test needs %s\n' "$dependency"; exit 0; }
done
[[ -n $qs ]] || { printf '%s\n' 'SKIP: clipboard test needs Quickshell'; exit 0; }

work=$(mktemp -d)
sway_pid='' qs_pid='' keys_pid=''
cleanup() {
  local status=$? pid
  if ((status)); then
    for log in "$work/qs.log" "$work/sway.log"; do [[ ! -s $log ]] || tail -n 35 -- "$log" >&2; done
  fi
  if [[ ${XDG_RUNTIME_DIR:-} == "$work/run" && -S $work/run/${WAYLAND_DISPLAY:-missing} ]]; then
    timeout 2s wl-copy --clear 2>/dev/null || true
  fi
  for pid in "$keys_pid" "$qs_pid" "$sway_pid"; do
    [[ -n $pid ]] || continue
    kill "$pid" 2>/dev/null || true
  done
  for pid in "$keys_pid" "$qs_pid" "$sway_pid"; do
    [[ -n $pid ]] || continue
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  rm -rf -- "$work"
}
trap cleanup EXIT

export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state"
export XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache" XDG_RUNTIME_DIR="$work/run"
export XDG_DATA_DIRS="$work/system-data" XDG_CONFIG_DIRS="$work/system-config"
export QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software NO_COLOR=1
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$work/shell"
chmod 700 "$XDG_RUNTIME_DIR"
mkdir -p "$XDG_DATA_HOME/applications"
for ((i=1; i<=24; i++)); do
  printf '[Desktop Entry]\nType=Application\nName=Scroll App %02d\nExec=true\n' "$i" > "$XDG_DATA_HOME/applications/scroll-fixture-$i.desktop"
done
for part in assets common config modules; do ln -s "$repo/$part" "$work/shell/$part"; done
cp "$repo/tests/clipboard/ClipboardHarness.qml" "$work/shell/shell.qml"
printf '%s\n' 'output * resolution 1280x720' 'seat * fallback true' 'xwayland disable' > "$work/sway.conf"
sway -c "$work/sway.conf" > "$work/sway.log" 2>&1 & sway_pid=$!

wait_for() {
  for ((attempt=0; attempt<80; attempt++)); do
    if "$@"; then return 0; fi
    sleep .1
  done
  printf 'Timed out waiting for: %s\n' "$*" >&2
  return 1
}
wayland_ready() {
  for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
    if [[ -S $socket ]]; then export WAYLAND_DISPLAY=${socket##*/}; return 0; fi
  done
  return 1
}
wait_for wayland_ready
wtype -s 60000 >/dev/null 2>&1 & keys_pid=$!
"$qs" -p "$work/shell" > "$work/qs.log" 2>&1 & qs_pid=$!
call() { "$qs" -p "$work/shell" ipc call clipboard-test "$@"; }
state="$XDG_STATE_HOME/omashell/clipboard/clipboard.json"
recorded() { jq -e "$1" "$state" >/dev/null 2>&1; }
opened() { [[ $(call opened 2>/dev/null) == "$1" ]]; }
ready() { [[ $(call ready 2>/dev/null) == true ]]; }
history_kept() { [[ $(call historyCount 2>/dev/null) -ge 4 ]]; }
shot() {
  if [[ -n ${OMASHELL_CLIPBOARD_TEST_SCREENSHOT_DIR:-} ]] && command -v grim >/dev/null; then
    mkdir -p "$OMASHELL_CLIPBOARD_TEST_SCREENSHOT_DIR"
    grim "$OMASHELL_CLIPBOARD_TEST_SCREENSHOT_DIR/$1.png"
  fi
}
wait_for opened false
wait_for ready

# A fresh history shows omacast's empty state, and a disabled recording keeps
# whatever history it already has instead of hiding or clearing it.
call toggle
wait_for opened true
sleep .3
shot empty
call toggle
wait_for opened false

# wl-copy adds a trailing newline that wl-paste --watch trims off again, so the
# stored payload equals the fixture: these assertions pin the exact bytes.
printf 'Pin this clip\nsecond line' > "$work/text"
wl-copy --type 'text/plain;charset=utf-8' < "$work/text"
wait_for recorded '.entries | any(.text == "Pin this clip\nsecond line")'
printf 'file:///tmp/example%%20file.txt\r\n' > "$work/uris"
wl-copy --type text/uri-list < "$work/uris"
wait_for recorded '.entries | any(.mime == "text/uri-list" and .text == "file:///tmp/example%20file.txt\r\n")'

if wl-copy --help | grep -q -- '--sensitive'; then
  printf 'private test selection' | wl-copy --sensitive
  sleep .3
  recorded '[.entries[] | (.text // "") | rtrimstr("\n")] | all(. != "private test selection")'
fi

python3 - "$work/image.png" <<'PY'
from pathlib import Path
import struct
import sys
import zlib

def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

header = struct.pack(">IIBBBBB", 64, 48, 8, 2, 0, 0, 0)
pixels = b"".join(b"\0" + bytes(v for x in range(64) for v in (x * 4, y * 5, 180)) for y in range(48))
Path(sys.argv[1]).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
PY
wl-copy --type image/png < "$work/image.png"
wait_for recorded '.entries | any(.type == "image" and .mime == "image/png")'
printf '%s' 'Plain clipboard fixture' | wl-copy
wait_for recorded '.entries | any(.text == "Plain clipboard fixture")'

call setCapture false
wait_for history_kept
call setCapture true
call toggle
wait_for opened true
sleep .3
shot history
# Ctrl+P opens the type dropdown; typing filters it and Enter applies it.
wtype -M ctrl -k p -m ctrl
sleep .15
shot filter
wtype Images
wtype -k Return
sleep .25
shot image-preview
wtype -k Return
wait_for opened false
wl-paste --type image/png --no-newline > "$work/copy.png"
cmp "$work/image.png" "$work/copy.png"

call toggle
wait_for opened true
sleep .25
wtype 'Pin this clip'
wtype -M ctrl -M shift -k p -m shift -m ctrl
wait_for recorded '.entries | any(.text == "Pin this clip\nsecond line" and (.pinned | type == "number"))'
wtype -M ctrl -k k -m ctrl
sleep .15
shot pinned-actions
wtype -k Escape
wtype -M ctrl -M shift -k d -m shift -m ctrl
sleep .15
shot confirm
wtype -k Return
wait_for recorded '.entries | length == 1 and (.[0].pinned | type == "number")'

wtype -M ctrl -k Return -m ctrl
wait_for opened false
wl-paste --type 'text/plain;charset=utf-8' --no-newline > "$work/copy.txt"
cmp "$work/text" "$work/copy.txt"

# A single Escape dismisses the clipboard view; it must not drop the user into
# the app search first. The view kind proves no navigation happened.
clipboard_view() { [[ $(call view 2>/dev/null) == clipboard ]]; }
call toggle
wait_for opened true
sleep .25
wtype -k Escape
wait_for opened false
clipboard_view
call showTarget
target_focused() { [[ $(call targetFocused 2>/dev/null) == true ]]; }
wait_for target_focused
call toggle
wait_for opened true
sleep .3
wtype -k Return
wait_for opened false
received_paste() { [[ $(call pastedText 2>/dev/null) == "$(< "$work/text")" ]]; }
wait_for received_paste
# Match omacast: a flick moves the viewport without changing the active
# result, and a keyboard move brings the active highlight back into view.
for ((i=1; i<=24; i++)); do
  fixture="Scroll fixture $i"
  printf '%s' "$fixture" | wl-copy
  wait_for recorded ".entries | any(.text == \"$fixture\")"
done
call toggle
wait_for opened true
selection_is() { [[ $(call selection 2>/dev/null) == "$1" ]]; }
wait_for selection_is 0
down=()
for ((i=0; i<10; i++)); do down+=(-k Down); done
wtype "${down[@]}"
wait_for selection_is 10
shot scrolled-results
scroll_matches() {
  call resultsScroll 2>/dev/null | jq -e "$1" >/dev/null
}
call flick 3000
wait_for scroll_matches '(.moving | not) and .active == 10 and .offset < 1'
call flick -3000
wait_for scroll_matches '(.moving | not) and .active == 10 and .offset > 500'
wtype -k Down
wait_for selection_is 11

# Exercise the same viewport and keyboard navigation in the regular launcher.
call toggle
wait_for opened false
call openLauncher
wait_for selection_is 0
wtype 'Scroll App'
wait_for selection_is 0
wtype -k Up
wait_for selection_is 0
wtype "${down[@]}"
wait_for selection_is 10
# Let the queued keyboard reveal settle before starting the independent flick.
sleep .2
call flick -3000
wait_for scroll_matches '(.moving | not) and .active == 10 and .offset > 500'
wtype -k Page_Down -k Page_Down -k Down
wait_for selection_is 23
printf '%s\n' 'PASS: clipboard capture, filter, copy, paste, pin, clear and scrolling.'
