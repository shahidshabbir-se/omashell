#!/usr/bin/env bash
# Headless Wayland integration test for the launcher's public IPC contract.
#
# Contract under test (target "omashell"):
#   toggleLauncher()
#   showLauncher()
#   hideLauncher()
#   launcherState() -> JSON {"opened": bool}
#   runLauncher(id: string) -> bool
#
# The test is modelled on tests/wallpaper/run-panel-routing-test.sh: it starts a
# disposable headless Sway, runs this checkout's shell.qml with private XDG
# directories, and drives the shell through `quickshell ipc call`. It never
# connects to the live desktop.
#
# Isolation:
#   - The QML import root ($runtime/{common,config,modules}) references the
#     checkout, but every writable XDG location (config, config dirs, data,
#     data dirs, state, cache, runtime) plus HOME and TMPDIR lives under the
#     temporary runtime directory. XDG_CONFIG_HOME is deliberately NOT
#     $runtime/config, so a shell write can never edit the checkout config.
#   - Live display and session variables (WAYLAND_DISPLAY, DISPLAY, SWAYSOCK,
#     HYPRLAND_INSTANCE_SIGNATURE, XDG_CURRENT_DESKTOP, DBUS addresses, ...)
#     are unset before the test starts its own compositor.
#   - Two private fixture desktop entries write markers under the runtime
#     directory, proving application routing without launching anything from
#     the host:
#       app:omashell-launcher-fixture   driven through runLauncher IPC
#       app:omashell-keyboard-fixture   driven by typing its unique name into
#                                       the open launcher and pressing Return
#       app:omashell-actions-fixture    driven by searching its unique name,
#                                       opening the Ctrl+K action menu, pressing
#                                       Escape back to the query, then Return
#     The keyboard and actions fixtures carry per-run random tokens in their
#     Name, so only the typed text can match them.
#   - When the checkout is a Git work tree, the harness also compares the
#     status of common/, config/, modules/, and shell.qml before and after the
#     run and fails if the test mutated the checkout.
#   - The compositor and the complete dbus/Quickshell fixture each run in a
#     private session and process group created with setsid. Cleanup signals
#     only those recorded process groups, never command lines matched against
#     the host process table, so an unrelated host process cannot be swept up.
#
# Requirements: a headless-capable Sway (wlroots), Quickshell,
# dbus-run-session, and setsid. `wtype` is optional and only used for the
# keyboard checks. Set SWAY or QUICKSHELL to a binary path when they are not on
# PATH.
#
# Keyboard checks: when wtype is present, the harness holds a virtual keyboard
# connected and proves through `swaymsg -t get_seats` that the seat has the
# keyboard capability. Two checks then run against that keyboard:
#   Escape   a successful Escape injection must close the launcher
#   Search   typing the unique keyboard fixture's name and pressing Return
#            must launch that fixture (its marker must appear), proving the
#            search + activate path rather than only the runLauncher IPC path
#   Actions  searching the isolated actions fixture, pressing Ctrl+K to open
#            the action menu, pressing Escape to return to the search, then
#            pressing Return must launch that same fixture. A lost query would
#            activate the empty-query default, so the marker proves the action
#            menu round-trip preserved the original search text.
# On a proven seat both are FAIL, never SKIP, when the contract is violated.
# On runtimes where the seat proof is unavailable, set
# OMASHELL_LAUNCHER_STRICT_ESCAPE=1 and/or
# OMASHELL_LAUNCHER_STRICT_KEYBOARD=1 to require the corresponding contract
# (inability to inject a key is then a FAIL too). OMASHELL_LAUNCHER_STRICT_ESCAPE
# also implies the strict keyboard check because it already requires the seat.
#
# Exit status: 0 when the contract checks pass, or when the runtime is absent
# (the reason is printed as SKIP). Keyboard checks that cannot be proven on the
# runtime are SKIPped explicitly and the summary then reads PASS (partial), so a
# skipped keyboard contract is never reported as a full pass. A test that
# actually runs fails on a contract violation. This avoids making optional
# runtime coverage a hard dependency of lint or of a source-only checkout.
set -euo pipefail

QUICKSHELL=${QUICKSHELL:-quickshell}
SWAY=${SWAY:-sway}
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

missing=()
for command_name in "$SWAY" "$QUICKSHELL" dbus-run-session setsid; do
  command -v -- "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
done
if ((${#missing[@]})); then
  printf 'SKIP: launcher routing test needs: %s\n' "${missing[*]}" >&2
  printf '      A headless-capable Sway (wlroots), Quickshell, dbus-run-session, and setsid are required.\n' >&2
  printf '      Set SWAY/QUICKSHELL to binary paths if they are not on PATH. wtype is optional.\n' >&2
  exit 0
fi

# Resolve the shell binary before the inner run swaps PATH for the isolated
# application-launch environment.
QUICKSHELL=$(command -v -- "$QUICKSHELL")

runtime=$(mktemp -d "${TMPDIR:-/tmp}/omashell-launcher-routing.XXXXXX")
sway_pgid=
dbus_pgid=
sway_waiter=
dbus_waiter=

# Start a command in a fresh session and process group. The wrapper publishes
# the PID of the session leader before exec, so the harness knows the exact
# process group to signal even when setsid forks. The command is asynchronous;
# callers wait on SESSION_WAITER when they need its exit status.
start_tracked_session() {
  local pidfile=$1 launcher pid
  shift
  : >"$pidfile"
  setsid -w bash -c 'printf "%s\n" "$$" >"$0" || exit 1; exec "$@"' \
    "$pidfile" "$@" &
  launcher=$!
  pid=
  for _ in {1..100}; do
    pid=$(cat -- "$pidfile" 2>/dev/null || true)
    [[ -n $pid ]] && break
    kill -0 "$launcher" 2>/dev/null || break
    sleep .01
  done
  if [[ -z $pid ]]; then
    wait "$launcher" 2>/dev/null || true
    return 1
  fi
  SESSION_PID=$pid
  SESSION_WAITER=$launcher
}

# Stop only the process group created by start_tracked_session. The wrapper is
# a session leader, so its PID is also the process-group ID; descendants that
# stayed in that group are stopped too. No command-line matching is involved,
# so an unrelated host process can never be selected.
stop_tracked_session() {
  local pgid=$1 label=$2
  [[ -n $pgid ]] || return 0
  if [[ $pgid == "$$" || $pgid == 0 || $pgid == 1 ]]; then
    printf 'WARN: refusing to signal unsafe %s process group %s\n' "$label" "$pgid" >&2
    return 0
  fi
  kill -TERM -- "-$pgid" 2>/dev/null || true
  for _ in {1..50}; do
    kill -0 -- "-$pgid" 2>/dev/null || return 0
    sleep .1
  done
  kill -KILL -- "-$pgid" 2>/dev/null || true
}

# A failing inner run must not lose its diagnostics, so keep the logs until
# after they have been printed. Both tracked sessions are stopped, and reaped
# with SIGKILL if they ignore SIGTERM, before the runtime directory disappears.
cleanup() {
  local status=$? log
  if ((status != 0)); then
    for log in "$runtime/qs.log" "$runtime/sway.log"; do
      [[ -s $log ]] || continue
      printf -- '--- %s (last 40 lines) ---\n' "${log##*/}" >&2 || true
      tail -n 40 -- "$log" >&2 || true
    done
  fi
  stop_tracked_session "$dbus_pgid" 'dbus/Quickshell'
  stop_tracked_session "$sway_pgid" 'compositor'
  if [[ -n $dbus_waiter ]]; then wait "$dbus_waiter" 2>/dev/null || true; fi
  if [[ -n $sway_waiter ]]; then wait "$sway_waiter" 2>/dev/null || true; fi
  rm -rf -- "$runtime" || true
}
trap cleanup EXIT
chmod 700 "$runtime"

# Private import root: qs.common, qs.config, and qs.modules resolve to this
# checkout, while shell.qml is copied so a harness never edits the checkout.
# XDG directories deliberately do not live here: $runtime/config is an import
# path, not a writable configuration home.
for dir in common config modules; do ln -s "$repo/$dir" "$runtime/$dir"; done
cp "$repo/shell.qml" "$runtime/shell.qml"
mkdir -p "$runtime/home" "$runtime/tmp" \
  "$runtime/xdg/config" "$runtime/xdg/config-dirs" \
  "$runtime/xdg/data" "$runtime/xdg/data-dirs" \
  "$runtime/xdg/state" "$runtime/xdg/cache" \
  "$runtime/xdg/bin" "$runtime/xdg/data/applications"

export XDG_RUNTIME_DIR="$runtime"
export XDG_CONFIG_HOME="$runtime/xdg/config"
export XDG_CONFIG_DIRS="$runtime/xdg/config-dirs"
export XDG_DATA_HOME="$runtime/xdg/data"
export XDG_DATA_DIRS="$runtime/xdg/data-dirs"
export XDG_STATE_HOME="$runtime/xdg/state"
export XDG_CACHE_HOME="$runtime/xdg/cache"
export HOME="$runtime/home"
export TMPDIR="$runtime/tmp"

# Nothing the test starts may write outside the disposable runtime directory.
for name in XDG_RUNTIME_DIR XDG_CONFIG_HOME XDG_CONFIG_DIRS \
  XDG_DATA_HOME XDG_DATA_DIRS XDG_STATE_HOME XDG_CACHE_HOME HOME TMPDIR; do
  value=${!name}
  case $value in
    "$runtime" | "$runtime"/*) ;;
    *)
      printf 'FAIL: %s=%s escapes the temporary runtime\n' "$name" "$value" >&2
      exit 1
      ;;
  esac
done
if [[ $XDG_CONFIG_HOME == "$runtime/config" ]]; then
  printf 'FAIL: XDG_CONFIG_HOME points at the checkout import symlink\n' >&2
  exit 1
fi

# A private application fixture. Its Exec writes a marker under the runtime
# directory, so the test proves app:<desktop-id> routing without executing any
# host application. The fixture is the only desktop entry visible because
# XDG_DATA_HOME/XDG_DATA_DIRS are isolated.
fixture_script="$runtime/xdg/bin/omashell-launcher-fixture"
fixture_marker="$runtime/launcher-fixture-launched"
cat >"$fixture_script" <<EOF
#!/bin/sh
printf '%s\n' launched >"$fixture_marker"
EOF
chmod 700 "$fixture_script"
cat >"$runtime/xdg/data/applications/omashell-launcher-fixture.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Omashell Launcher Fixture
Exec="$fixture_script"
Terminal=false
Categories=Utility;
EOF
chmod 600 "$runtime/xdg/data/applications/omashell-launcher-fixture.desktop"

# Keyboard fixture: its Name carries a per-run random token, so a passing
# search check proves the typed text actually selected it. Its Exec writes a
# separate marker from the IPC fixture, so the harness can tell the two paths
# apart.
keyboard_marker="$runtime/launcher-keyboard-launched"
keyboard_token=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
keyboard_fixture_name="Omashell Keyboard Fixture $keyboard_token"
keyboard_script="$runtime/xdg/bin/omashell-keyboard-fixture"
cat >"$keyboard_script" <<EOF
#!/bin/sh
printf '%s\n' launched >"$keyboard_marker"
EOF
chmod 700 "$keyboard_script"
cat >"$runtime/xdg/data/applications/omashell-keyboard-fixture.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$keyboard_fixture_name
Exec="$keyboard_script"
Terminal=false
Categories=Utility;
EOF
chmod 600 "$runtime/xdg/data/applications/omashell-keyboard-fixture.desktop"

# Actions fixture: a third isolated entry with its own token and marker. The
# Ctrl+K check searches only this entry, so Return after the action-menu
# round-trip can prove the original query survived by which marker appears.
actions_marker="$runtime/launcher-actions-launched"
actions_token=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
actions_fixture_name="Omashell Actions Fixture $actions_token"
actions_script="$runtime/xdg/bin/omashell-actions-fixture"
cat >"$actions_script" <<EOF
#!/bin/sh
printf '%s\n' launched >"$actions_marker"
EOF
chmod 700 "$actions_script"
cat >"$runtime/xdg/data/applications/omashell-actions-fixture.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$actions_fixture_name
Exec="$actions_script"
Terminal=false
Categories=Utility;
EOF
chmod 600 "$runtime/xdg/data/applications/omashell-actions-fixture.desktop"

# Dismissal fixtures. These cover the contract that a dispatch decision always
# dismisses the launcher, even when the target cannot be started or outlives
# the launcher:
#   omashell-persistent-fixture  Exec stays alive instead of exiting at once
#   omashell-failing-fixture     Terminal=true with no terminal on the shell's
#                                isolated PATH, so activate() returns false
persistent_marker="$runtime/launcher-persistent-launched"
persistent_pid_file="$runtime/launcher-persistent.pid"
persistent_script="$runtime/xdg/bin/omashell-persistent-fixture"
cat >"$persistent_script" <<EOF
#!/bin/sh
printf '%s\n' \$\$ >"$persistent_pid_file"
printf '%s\n' launched >"$persistent_marker"
exec /bin/sleep 300
EOF
chmod 700 "$persistent_script"
cat >"$runtime/xdg/data/applications/omashell-persistent-fixture.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Omashell Persistent Fixture
Exec="$persistent_script"
Terminal=false
Categories=Utility;
EOF
chmod 600 "$runtime/xdg/data/applications/omashell-persistent-fixture.desktop"

cat >"$runtime/xdg/data/applications/omashell-failing-fixture.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Omashell Failing Fixture
Exec=/bin/true
Terminal=true
Categories=Utility;
EOF
chmod 600 "$runtime/xdg/data/applications/omashell-failing-fixture.desktop"

# The shell runs with a PATH that has no terminal emulator and no real
# screenshot helpers. Fixture omasnap/xdg-open stubs keep the screenshot rows
# advertised, and fixture helpers under OMASHELL_ROOT/bin exit 127 to prove a
# failed helper still dismisses the launcher.
shell_path="$runtime/shell-path"
mkdir -p "$shell_path"
for src in /run/current-system/sw/bin/*; do
  name=${src##*/}
  case $name in
    kitty | foot | alacritty | wezterm | ghostty | konsole | xterm | urxvt | st | terminator | \
    xdg-terminal-exec | x-terminal-emulator | kgx | ptyxis | gnome-terminal | xfce4-terminal | \
    omasnap | omashell-screenshot | omashell-open-screenshot | xdg-open) continue ;;
  esac
  ln -s "$src" "$shell_path/$name"
done
# Python lives in the user profile, not the system bin directory.
ln -sf "$(command -v python3)" "$shell_path/python3"
printf '%s\n' '#!/bin/sh' 'exit 0' >"$shell_path/omasnap"
printf '%s\n' '#!/bin/sh' 'exit 0' >"$shell_path/xdg-open"
chmod 700 "$shell_path/omasnap" "$shell_path/xdg-open"

helper_root="$runtime/omashell-root"
mkdir -p "$helper_root/bin"
screenshot_marker="$runtime/launcher-screenshot-helper-ran"
open_marker="$runtime/launcher-open-helper-ran"
cat >"$helper_root/bin/omashell-screenshot" <<EOF
#!/bin/sh
printf '%s\n' 127 >"$screenshot_marker"
exit 127
EOF
cat >"$helper_root/bin/omashell-open-screenshot" <<EOF
#!/bin/sh
printf '%s\n' 127 >"$open_marker"
exit 127
EOF
chmod 700 "$helper_root/bin/omashell-screenshot" "$helper_root/bin/omashell-open-screenshot"

export OMASHELL_LAUNCHER_TEST_PATH="$shell_path"
export OMASHELL_LAUNCHER_TEST_ROOT="$helper_root"
export persistent_marker persistent_pid_file screenshot_marker open_marker

printf '%s\n' 'output * resolution 1280x720' 'seat * fallback true' 'xwayland disable' >"$runtime/sway.conf"

# Unset the live display and session environment before starting anything.
# DISPLAY matters because a stray X11 connection would violate isolation.
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK \
  HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS \
  XDG_SESSION_TYPE XDG_SESSION_ID XDG_SESSION_CLASS XDG_SESSION_DESKTOP \
  XDG_CURRENT_DESKTOP XDG_SEAT XDG_VTNR XDG_ACTIVATION_TOKEN DESKTOP_SESSION || true
unset QS_CONFIG_PATH QS_CONFIG_NAME QS_MANIFEST OMASHELL_ROOT || true
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
export QT_QPA_PLATFORM=wayland NO_COLOR=1

# Capture the checkout state so a post-run comparison can prove the harness
# only wrote to the temporary runtime.
repo_snapshot_supported=0
repo_snapshot=
if git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  repo_snapshot_supported=1
  repo_snapshot=$(git -C "$repo" status --porcelain --untracked-files=all -- \
    common config modules shell.qml)
fi

start_tracked_session "$runtime/sway.pgid" \
  "$SWAY" -c "$runtime/sway.conf" >"$runtime/sway.log" 2>&1 || {
  cat "$runtime/sway.log" >&2 || true
  printf 'FAIL: could not start the headless compositor.\n' >&2
  exit 1
}
sway_pgid=$SESSION_PID
sway_waiter=$SESSION_WAITER
socket=
for _ in {1..50}; do
  socket=$(find "$runtime" -maxdepth 1 -type s -name 'wayland-*' -printf '%f\n' | head -1)
  [[ -z $socket ]] || break
  kill -0 "$sway_pgid" 2>/dev/null || break
  sleep .1
done
if [[ -z $socket ]]; then
  cat "$runtime/sway.log" >&2
  printf 'FAIL: headless compositor did not create a Wayland socket.\n' >&2
  exit 1
fi
export WAYLAND_DISPLAY=$socket

# Sway's IPC socket lets the keyboard checks prove that the seat exposes a
# keyboard, instead of guessing from a successful wtype exit status.
sway_ipc=$(find "$runtime" -maxdepth 1 -type s -name 'sway-ipc.*' -printf '%p\n' | head -1)
if [[ -n $sway_ipc ]]; then export SWAYSOCK=$sway_ipc; fi

# Write the inner fixture script to the runtime directory. It cannot be fed to
# a tracked background process through a here-document: asynchronous commands
# start with /dev/null as stdin when job control is disabled.
inner_script=$runtime/inner.sh
cat >"$inner_script" <<'INNER'
set -euo pipefail
runtime=$1
QUICKSHELL=$2
keyboard_fixture_name=$3
keyboard_marker=$4
actions_fixture_name=$5
actions_marker=$6
log=$runtime/qs.log
fixture_marker=$runtime/launcher-fixture-launched
# Counts keyboard checks that were skipped so the final summary can never read
# as a full pass when a contract check did not actually run.
skipped=0
# Retry transient IPC failures: quickshell briefly rejects calls while it
# reloads, and a harness must not report that as a routing regression.
call() {
  local attempts=0
  while :; do
    if "$QUICKSHELL" -p "$runtime" ipc call omashell "$@" 2>/dev/null; then return 0; fi
    ((++attempts < 30)) || return 1
    sleep .1
  done
}
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  cat "$log" >&2
  exit 1
}

qs_pid=
holder_pid=
cleanup_inner() {
  for pid in "$holder_pid" "$qs_pid"; do
    [[ -n $pid ]] || continue
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}
trap cleanup_inner EXIT

env PATH="$OMASHELL_LAUNCHER_TEST_PATH" OMASHELL_ROOT="$OMASHELL_LAUNCHER_TEST_ROOT" \
  "$QUICKSHELL" -p "$runtime" >"$log" 2>&1 & qs_pid=$!

state=
for _ in {1..100}; do
  if state=$(call launcherState 2>/dev/null); then break; fi
  state=
  kill -0 "$qs_pid" 2>/dev/null || { cat "$log" >&2; exit 1; }
  sleep .1
done
[[ -n $state ]] || fail 'launcherState IPC did not become available'

opened() { grep -Eq '"opened"[[:space:]]*:[[:space:]]*true' <<<"$1"; }
closed() { grep -Eq '"opened"[[:space:]]*:[[:space:]]*false' <<<"$1"; }

expect_state() {
  local want=$1 label=$2 current= attempts=0
  case $want in
    open | closed) ;;
    *) fail "$label: invalid expectation $want" ;;
  esac
  # Quickshell answers IPC with a non-JSON error (for example
  # "Not ready to accept queries yet.") while it reloads its configuration, so
  # poll briefly instead of failing on one transient reply. A state that never
  # arrives still fails.
  while :; do
    current=$(call launcherState 2>/dev/null || true)
    if [[ $want == open ]] && opened "$current"; then break; fi
    if [[ $want == closed ]] && closed "$current"; then break; fi
    ((++attempts < 50)) && { sleep .1; continue; }
    if [[ $want == open ]]; then
      fail "$label: expected opened=true, got $current"
    fi
    fail "$label: expected opened=false, got $current"
  done
  printf 'CHECK %s: %s\n' "$label" "$current"
}

expect_bool() {
  local want=$1 label=$2 value=$3
  value=${value//[[:space:]]/}
  value=${value#\"}
  value=${value%\"}
  [[ ${value,,} == "$want" ]] || fail "$label: expected $want, got '$3'"
  printf 'CHECK %s: %s\n' "$label" "$value"
}

# True when sway reports a keyboard-capable seat. Sway exposes the wlroots
# capability bitmask in `get_seats`; keyboard is bit 1 (value 2).
seat_keyboard_ready() {
  command -v swaymsg >/dev/null 2>&1 || return 1
  [[ -n ${SWAYSOCK:-} ]] || return 1
  local raw cap
  raw=$(timeout 5 swaymsg -t get_seats --raw 2>/dev/null) || return 1
  while IFS= read -r cap; do
    [[ $cap =~ ^[0-9]+$ ]] || continue
    ((cap & 2)) && return 0
  done < <(grep -o '"capabilities"[[:space:]]*:[[:space:]]*[0-9][0-9]*' <<<"$raw" | grep -o '[0-9][0-9]*$')
  return 1
}

expect_state closed 'initial state'

call showLauncher >/dev/null || fail 'showLauncher failed'
expect_state open 'showLauncher opens'
call showLauncher >/dev/null || fail 'second showLauncher failed'
expect_state open 'showLauncher is idempotent'

call hideLauncher >/dev/null || fail 'hideLauncher failed'
expect_state closed 'hideLauncher closes'
call hideLauncher >/dev/null || fail 'second hideLauncher failed'
expect_state closed 'hideLauncher is idempotent'

call toggleLauncher >/dev/null || fail 'toggleLauncher failed'
expect_state open 'toggleLauncher opens'
call toggleLauncher >/dev/null || fail 'second toggleLauncher failed'
expect_state closed 'toggleLauncher closes'

result=$(call runLauncher omashell:definitely-not-a-command) || fail 'runLauncher unknown id failed'
expect_bool false 'runLauncher rejects an unknown id' "$result"
expect_state closed 'runLauncher unknown id leaves launcher closed'

# Application routing: the private fixture must launch a marker under the
# runtime directory. Retry briefly because the launcher's visibility probe may
# still be settling when IPC first answers.
call showLauncher >/dev/null || fail 'showLauncher before app fixture failed'
expect_state open 'application fixture precondition'
# Boolean flags in this harness are 0/1 integers: `((flag))` on a variable
# holding the string true/false evaluates it as a variable name, which fails
# with 'unbound variable' under `set -u` before any assertion can run.
launched=0
result=false
for _ in {1..30}; do
  result=$(call runLauncher app:omashell-launcher-fixture 2>/dev/null || true)
  result=${result//[[:space:]]/}
  result=${result#\"}
  result=${result%\"}
  if [[ ${result,,} == true ]]; then launched=1; break; fi
  sleep .1
done
((launched)) || fail "runLauncher app:omashell-launcher-fixture returned '$result'"
printf 'CHECK runLauncher accepts app:omashell-launcher-fixture: %s\n' "$result"
for _ in {1..50}; do
  [[ ! -s $fixture_marker ]] || break
  sleep .1
done
[[ -s $fixture_marker ]] || fail 'fixture desktop entry did not launch its private marker'
printf 'CHECK app fixture launched a private marker: %s\n' "$fixture_marker"
call hideLauncher >/dev/null || fail 'hideLauncher after app fixture failed'
expect_state closed 'launcher closes after application routing'

# Dismissal contract: a launch that outlives the launcher must not wait for the
# process to exit, and a launch that fails after the dispatch decision must
# still dismiss instead of leaving the fullscreen overlay up.
call showLauncher >/dev/null || fail 'showLauncher before persistent fixture failed'
expect_state open 'persistent application precondition'
launched=0
result=false
for _ in {1..40}; do
  result=$(call runLauncher app:omashell-persistent-fixture 2>/dev/null || true)
  result=${result//[[:space:]]/}
  result=${result#\"}
  result=${result%\"}
  if [[ ${result,,} == true ]]; then launched=1; break; fi
  sleep .1
done
((launched)) || fail "runLauncher app:omashell-persistent-fixture returned '$result'"
expect_state closed 'launcher dismisses while the launched app is still running'
for _ in {1..50}; do
  [[ ! -s $persistent_marker ]] || break
  sleep .1
done
[[ -s $persistent_marker ]] || fail 'persistent fixture did not start its process'
printf 'CHECK persistent application launched and launcher dismissed: %s\n' "$persistent_marker"
if [[ -s $persistent_pid_file ]]; then
  kill "$(cat "$persistent_pid_file")" 2>/dev/null || true
fi

call showLauncher >/dev/null || fail 'showLauncher before failing fixture failed'
expect_state open 'failing application precondition'
result=$(call runLauncher app:omashell-failing-fixture)
expect_bool false 'runLauncher reports a failed application launch' "$result"
expect_state closed 'launcher dismisses after a failed application launch'

# Commands close before dispatch, so a helper that exits 127 must not leave the
# launcher up either.
for command_id in omashell:screenshot omashell:open-latest-screenshot; do
  case $command_id in
    omashell:screenshot) marker=$screenshot_marker ;;
    *) marker=$open_marker ;;
  esac
  call showLauncher >/dev/null || fail "showLauncher before $command_id failed"
  expect_state open "$command_id precondition"
  launched=0
  result=false
  for _ in {1..40}; do
    result=$(call runLauncher "$command_id" 2>/dev/null || true)
    result=${result//[[:space:]]/}
    result=${result#\"}
    result=${result%\"}
    if [[ ${result,,} == true ]]; then launched=1; break; fi
    sleep .1
  done
  ((launched)) || fail "runLauncher $command_id returned '$result'"
  expect_state closed "$command_id dismisses the launcher"
  for _ in {1..50}; do
    [[ ! -s $marker ]] || break
    sleep .1
  done
  [[ -s $marker ]] || fail "$command_id helper did not run"
  printf 'CHECK %s helper ran (exit 127) and the launcher dismissed\n' "$command_id"
done

# The dismissed launcher must not stay painted. The close animation can stall
# when a launched overlay already owns the screen, so assert the card region is
# gone after the bounded fade instead of trusting `opened` alone.
if command -v grim >/dev/null 2>&1; then
  call showLauncher >/dev/null || fail 'showLauncher before paint check failed'
  expect_state open 'paint check precondition'
  grim -t ppm -g '490,200 300x180' "$runtime/paint-open.ppm" 2>/dev/null \
    || fail 'grim could not capture the open launcher'
  call hideLauncher >/dev/null || fail 'hideLauncher before paint check failed'
  expect_state closed 'paint check closed state'
  sleep .6
  grim -t ppm -g '490,200 300x180' "$runtime/paint-closed.ppm" 2>/dev/null \
    || fail 'grim could not capture the dismissed launcher'
  if ! python3 - "$runtime/paint-open.ppm" "$runtime/paint-closed.ppm" <<'PY'
import sys

def load(path):
    with open(path, 'rb') as handle:
        data = handle.read()
    parts = data.split(b'\n', 3)
    assert parts[0] == b'P6', parts[0]
    assert parts[3] and int(parts[2]) == 255
    return parts[3]

left = load(sys.argv[1])
right = load(sys.argv[2])
assert len(left) == len(right) and left, 'frame sizes differ'
score = sum(abs(a - b) for a, b in zip(left, right)) / len(left)
print('paint difference score: %.2f' % score)
sys.exit(0 if score > 6 else 1)
PY
  then
    fail 'dismissed launcher is still painted (paint difference did not change)'
  fi
  printf 'CHECK dismissed launcher is not painted after close\n'
else
  printf 'SKIP paint check: grim not installed\n' >&2
fi

result=$(call runLauncher omashell:notifications) || fail 'runLauncher known id failed'
expect_bool true 'runLauncher accepts a documented shell command' "$result"

# closeAll must be exercised with a panel actually open.
call showLauncher >/dev/null || fail 'showLauncher before closeAll failed'
expect_state open 'closeAll precondition'
call closeAll >/dev/null || fail 'closeAll failed'
expect_state closed 'closeAll closes the launcher'

# Escape check. A virtual keyboard is held connected so the seat can prove
# keyboard capability. If the proof succeeds, a successful Escape injection
# that leaves the launcher open is a UI regression and fails the test. The
# explicit opt-in performs the same strict check when seat proof is unavailable.
if command -v wtype >/dev/null 2>&1; then
  # Sleep keeps the virtual keyboard object connected for the seat query. The
  # holder stays connected for the whole keyboard section so the seat keeps
  # reporting the capability while both checks run.
  wtype -s 60000 >"$runtime/wtype-keyboard.log" 2>&1 & holder_pid=$!
  seat_ready=0
  for _ in {1..20}; do
    if seat_keyboard_ready; then seat_ready=1; break; fi
    sleep .1
  done

  if ((seat_ready)); then
    printf 'CHECK keyboard-capable headless seat proven via swaymsg get_seats\n'
  fi
  strict_escape=0
  [[ ${OMASHELL_LAUNCHER_STRICT_ESCAPE:-0} == 1 ]] && strict_escape=1
  strict_keyboard=0
  [[ ${OMASHELL_LAUNCHER_STRICT_KEYBOARD:-${OMASHELL_LAUNCHER_STRICT_ESCAPE:-0}} == 1 ]] && strict_keyboard=1
  if ((seat_ready)); then
    strict_escape=1
    strict_keyboard=1
  fi

  # A configuration reload (the shell reloads when a watched QML file changes,
  # which can happen while other work edits this checkout) briefly drops IPC and
  # focus. Each keyboard check retries once and says so, so a reload window is
  # reported without being mistaken for a routing regression.
  escaped=0
  injected=0
  for attempt in 1 2; do
    call showLauncher >/dev/null || fail 'showLauncher before Escape failed'
    expect_state open 'Escape precondition'
    if timeout 5 wtype -k Escape >"$runtime/wtype-escape.log" 2>&1; then
      injected=1
      for _ in {1..20}; do
        current=$(call launcherState 2>/dev/null || true)
        if closed "$current"; then escaped=1; break; fi
        sleep .1
      done
      ((escaped)) && break
      if ((attempt == 1)); then
        printf 'NOTE Escape: launcher stayed open after Escape, retrying once (possible configuration reload)\n' >&2
        call hideLauncher >/dev/null || true
      fi
    elif ((attempt == 1)); then
      printf 'NOTE Escape: wtype could not inject a key, retrying once\n' >&2
      sleep .5
    fi
  done
  if ((escaped)); then
    printf 'CHECK Escape closes the launcher\n'
  elif ((strict_escape)); then
    if ((!injected)); then
      cat "$runtime/wtype-escape.log" >&2 || true
      fail 'Escape: strict Escape coverage was requested but wtype could not inject a key'
    fi
    if ((seat_ready)); then
      fail 'Escape: key injection succeeded on a keyboard-capable seat but the launcher stayed open'
    fi
    fail 'Escape: key injection succeeded with OMASHELL_LAUNCHER_STRICT_ESCAPE=1 but the launcher stayed open'
  else
    if ((!injected)); then
      cat "$runtime/wtype-escape.log" >&2 || true
      printf 'SKIP Escape: wtype could not connect to the headless compositor\n' >&2
    else
      printf 'SKIP Escape: wtype sent Escape but the launcher stayed open and no keyboard-capable seat could be proven (headless seat limitation)\n' >&2
      printf '      Set OMASHELL_LAUNCHER_STRICT_ESCAPE=1 to make this a failure.\n' >&2
    fi
    skipped=1
    call hideLauncher >/dev/null || true
  fi

  # Keyboard search/activate check: type the unique fixture name into the open
  # launcher and prove Return launched it by watching for its own marker. This
  # exercises the search + selection path, not the runLauncher IPC shortcut.
  keyboard_launched=0
  typed=0
  activated=0
  for attempt in 1 2; do
    call hideLauncher >/dev/null || fail 'keyboard search: hideLauncher before typing failed'
    expect_state closed 'keyboard search precondition'
    rm -f -- "$keyboard_marker"
    call showLauncher >/dev/null || fail 'keyboard search: showLauncher before typing failed'
    expect_state open 'keyboard search launcher open'

    typed=0
    if timeout 20 wtype -d 25 "$keyboard_fixture_name" >"$runtime/wtype-type.log" 2>&1; then
      typed=1
    fi
    # Let the search settle on the typed text before activating the highlight.
    sleep .5
    activated=0
    if timeout 5 wtype -k Return >"$runtime/wtype-return.log" 2>&1; then
      activated=1
    fi
    for _ in {1..100}; do
      if [[ -s $keyboard_marker ]]; then keyboard_launched=1; break; fi
      sleep .1
    done
    ((keyboard_launched)) && break
    if ((attempt == 1)); then
      printf 'NOTE keyboard search: the typed fixture did not launch, retrying once (possible configuration reload)\n' >&2
    fi
  done
  if ((keyboard_launched)); then
    printf 'CHECK keyboard search launches the typed fixture: %s -> %s\n' \
      "$keyboard_fixture_name" "$keyboard_marker"
  elif ((strict_keyboard)); then
    for log_file in wtype-keyboard.log wtype-type.log wtype-return.log; do
      [[ -s $runtime/$log_file ]] || continue
      printf -- '--- %s ---\n' "$log_file" >&2 || true
      cat "$runtime/$log_file" >&2 || true
    done
    fail "keyboard search: typing '$keyboard_fixture_name' + Return did not write $keyboard_marker (typed=$typed activated=$activated)"
  else
    printf 'SKIP keyboard search: typing the fixture name + Return did not launch it and no keyboard-capable seat could be proven (headless seat limitation)\n' >&2
    printf '      Set OMASHELL_LAUNCHER_STRICT_KEYBOARD=1 to make this a failure.\n' >&2
    skipped=1
    call hideLauncher >/dev/null || true
  fi

  # Ctrl+K action-menu round-trip: search the isolated actions fixture, open
  # Actions, Escape back to the query, then Return. The fixture marker can only
  # appear if Return activated the original search result, so a query reset by
  # the menu (or an Escape that closed the launcher) is a failure. The user's
  # Ctrl+K shortcut is exercised with the same proven virtual keyboard.
  actions_launched=0
  actions_typed=0
  actions_ctrlk=0
  actions_escaped=0
  actions_query_kept=0
  actions_return=0
  for attempt in 1 2; do
    call hideLauncher >/dev/null || fail 'Ctrl+K actions: hideLauncher before typing failed'
    expect_state closed 'Ctrl+K actions precondition'
    rm -f -- "$actions_marker"
    call showLauncher >/dev/null || fail 'Ctrl+K actions: showLauncher before typing failed'
    expect_state open 'Ctrl+K actions launcher open'

    actions_typed=0
    if timeout 20 wtype -d 25 "$actions_fixture_name" >"$runtime/wtype-actions-type.log" 2>&1; then
      actions_typed=1
    fi
    # Let the search settle on the typed text before opening the menu.
    sleep .5
    actions_ctrlk=0
    if timeout 5 wtype -M ctrl -k k -m ctrl >"$runtime/wtype-actions-ctrlk.log" 2>&1; then
      actions_ctrlk=1
    fi
    # Give the action menu a moment to open before Escape returns to search.
    sleep .5
    actions_escaped=0
    if timeout 5 wtype -k Escape >"$runtime/wtype-actions-escape.log" 2>&1; then
      actions_escaped=1
    fi
    # The contract says Escape closes the menu first and leaves the launcher
    # open with the query intact. Record whether that observable half holds so
    # a failure can distinguish a closed launcher from a lost query.
    actions_query_kept=0
    for _ in {1..20}; do
      current=$(call launcherState 2>/dev/null || true)
      if opened "$current"; then actions_query_kept=1; break; fi
      sleep .1
    done
    sleep .3
    actions_return=0
    if timeout 5 wtype -k Return >"$runtime/wtype-actions-return.log" 2>&1; then
      actions_return=1
    fi
    for _ in {1..100}; do
      if [[ -s $actions_marker ]]; then actions_launched=1; break; fi
      sleep .1
    done
    ((actions_launched)) && break
    if ((attempt == 1)); then
      printf 'NOTE Ctrl+K actions: the action-menu round-trip did not launch the searched fixture, retrying once (possible configuration reload)\n' >&2
      call hideLauncher >/dev/null || true
    fi
  done
  if ((actions_launched)); then
    printf 'CHECK Ctrl+K actions preserves the query and launches the searched fixture: %s -> %s\n' \
      "$actions_fixture_name" "$actions_marker"
  elif ((strict_keyboard)); then
    for log_file in wtype-keyboard.log wtype-actions-type.log \
      wtype-actions-ctrlk.log wtype-actions-escape.log wtype-actions-return.log; do
      [[ -s $runtime/$log_file ]] || continue
      printf -- '--- %s ---\n' "$log_file" >&2 || true
      cat "$runtime/$log_file" >&2 || true
    done
    fail "Ctrl+K actions: typing '$actions_fixture_name' + Ctrl+K + Escape + Return did not write $actions_marker (typed=$actions_typed ctrlk=$actions_ctrlk escaped=$actions_escaped launcher_open_after_escape=$actions_query_kept return=$actions_return)"
  else
    printf 'SKIP Ctrl+K actions: the action-menu round-trip did not launch the searched fixture and no keyboard-capable seat could be proven (headless seat limitation)\n' >&2
    printf '      Set OMASHELL_LAUNCHER_STRICT_KEYBOARD=1 to make this a failure.\n' >&2
    skipped=1
    call hideLauncher >/dev/null || true
  fi

  if [[ -n $holder_pid ]]; then
    kill "$holder_pid" 2>/dev/null || true
    wait "$holder_pid" 2>/dev/null || true
    holder_pid=
  fi
else
  printf 'SKIP Escape: wtype not installed\n' >&2
  skipped=1
fi

expect_state closed 'final state'
printf '%s\n' "$skipped" >"$runtime/keyboard-checks-skipped"
INNER

# Capture the inner status explicitly: `set -e` would otherwise abort before the
# diagnostics in the EXIT trap could label the run as failed.
inner_status=0
start_tracked_session "$runtime/dbus.pgid" \
  dbus-run-session -- bash "$inner_script" \
  "$runtime" "$QUICKSHELL" "$keyboard_fixture_name" "$keyboard_marker" \
  "$actions_fixture_name" "$actions_marker" \
  </dev/null || {
  printf 'FAIL: could not start the dbus/Quickshell fixture.\n' >&2
  exit 1
}
dbus_pgid=$SESSION_PID
dbus_waiter=$SESSION_WAITER
wait "$dbus_waiter" || inner_status=$?
if ((inner_status != 0)); then
  printf 'FAIL: launcher routing test (inner script) exited %d.\n' "$inner_status" >&2
  exit 1
fi

keyboard_skipped=$(cat "$runtime/keyboard-checks-skipped" 2>/dev/null || printf '1')

# Prove the run only mutated its temporary runtime. The comparison also catches
# a test that writes into the checkout's config/ or modules/ directories through
# the import symlinks.
if ((repo_snapshot_supported)); then
  repo_snapshot_after=$(git -C "$repo" status --porcelain --untracked-files=all -- \
    common config modules shell.qml)
  if [[ $repo_snapshot_after != "$repo_snapshot" ]]; then
    printf 'FAIL: launcher routing test mutated the checkout (common/, config/, modules/, or shell.qml).\n' >&2
    diff <(printf '%s\n' "$repo_snapshot") <(printf '%s\n' "$repo_snapshot_after") >&2 || true
    exit 1
  fi
fi

if [[ $keyboard_skipped == 0 ]]; then
  printf '%s\n' 'PASS: launcher opens, closes, toggles, routes applications via runLauncher, launches a typed fixture from the keyboard, and preserves the search across the Ctrl+K action menu.'
else
  printf '%s\n' 'PASS (partial): launcher IPC checks passed, but one or more keyboard checks were SKIPPED; see the SKIP lines above.'
fi
