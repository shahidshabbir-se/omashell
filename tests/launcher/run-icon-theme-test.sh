#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
if ! command -v sway >/dev/null || { ! command -v qs >/dev/null && ! command -v quickshell >/dev/null; }; then
  printf '%s\n' 'SKIP: launcher icon theme test requires Quickshell and headless Sway'
  exit 0
fi

work=$(mktemp -d)
sway_pid=''
cleanup() {
  if [[ -n $sway_pid ]]; then
    kill -KILL "$sway_pid" 2>/dev/null || true
    wait "$sway_pid" 2>/dev/null || true
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/data"
export XDG_RUNTIME_DIR="$work/run" XDG_STATE_HOME="$work/state" XDG_CACHE_HOME="$work/cache"
export XDG_DATA_DIRS="$work/system" XDG_CONFIG_DIRS="$work/system-config"
export QT_QPA_PLATFORM=wayland HYPRLAND_INSTANCE_SIGNATURE=omashell-icon-theme-test
export XDG_CURRENT_DESKTOP=Hyprland XDG_SESSION_TYPE=wayland OMASHELL_ROOT="$work/shell"
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK DBUS_SESSION_BUS_ADDRESS QT_QPA_PLATFORMTHEME QS_ICON_THEME
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_RUNTIME_DIR" "$OMASHELL_ROOT"
chmod 700 "$XDG_RUNTIME_DIR"
for part in common config modules; do ln -s "$repo/$part" "$OMASHELL_ROOT/$part"; done

printf '%s\n' 'xwayland disable' > "$work/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -c "$work/sway.conf" > "$work/sway.log" 2>&1 &
sway_pid=$!
for (( attempt=0; attempt<50; attempt++ )); do
  for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
    if [[ -S $socket ]]; then export WAYLAND_DISPLAY=${socket##*/}; break 2; fi
  done
  sleep 0.1
done
if [[ -z ${WAYLAND_DISPLAY:-} ]]; then
  printf '%s\n' 'FAIL: headless Sway did not start' >&2
  tee < "$work/sway.log" >&2
  exit 1
fi

for theme in FixtureOne FixtureTwo; do
  dir="$XDG_DATA_DIRS/icons/$theme"
  mkdir -p "$dir/24x24/apps"
  printf '[Icon Theme]\nName=%s\nDirectories=24x24/apps\n\n[24x24/apps]\nSize=24\nType=Fixed\nContext=Applications\n' "$theme" > "$dir/index.theme"
  printf '%s\n' '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><rect width="24" height="24" fill="red"/></svg>' > "$dir/24x24/apps/omashell-$theme.svg"
done

cat > "$OMASHELL_ROOT/shell.qml" <<'QML'
import QtQuick
import Quickshell
import qs.modules.launcher

ShellRoot {
  readonly property string theme: String(Quickshell.env("EXPECTED_ICON_THEME"))
  property LauncherResultRow row: LauncherResultRow {
    width: 320
    outputScale: 1.3333334
    entry: ({ title: "Icon fixture", icon: "omashell-" + theme })
  }

  Timer {
    interval: 250
    running: true
    onTriggered: {
      const theme = Quickshell.env("EXPECTED_ICON_THEME")
      const own = Quickshell.iconPath("omashell-" + theme, true)
      const other = Quickshell.iconPath("omashell-" + (theme === "FixtureOne" ? "FixtureTwo" : "FixtureOne"), true)
      if (String(own) !== "" && String(other) === "" && row.hasIcon && row.iconRequestSize === row.iconSlotSize)
        console.log("TEST PASS", theme)
      else
        console.error("TEST FAIL", theme, "lookup:", own, other, "image ready:", row.hasIcon,
          "request:", row.iconRequestSize, "slot:", row.iconSlotSize)
      Qt.quit()
    }
  }
}
QML

check_theme() {
  local theme=$1
  shift
  if ! EXPECTED_ICON_THEME="$theme" timeout 10s "$@" "$repo/bin/omashell" > "$work/result" 2>&1 ||
    ! grep -Fq "TEST PASS $theme" "$work/result"; then
    printf 'FAIL: expected icon theme %s\n' "$theme" >&2
    tee < "$work/result" >&2
    exit 1
  fi
}

mkdir -p "$XDG_CONFIG_HOME/gtk-3.0" "$XDG_CONFIG_HOME/gtk-4.0"
printf '[Other]\ngtk-icon-theme-name=FixtureTwo\n[Settings]\n  gtk-icon-theme-name = FixtureOne  \n' > "$XDG_CONFIG_HOME/gtk-3.0/settings.ini"
printf '[Settings]\ngtk-icon-theme-name=FixtureTwo\n' > "$XDG_CONFIG_HOME/gtk-4.0/settings.ini"
check_theme FixtureOne env
check_theme FixtureTwo env QS_ICON_THEME=FixtureTwo
rm -- "$XDG_CONFIG_HOME/gtk-3.0/settings.ini"
check_theme FixtureTwo env
printf '%s\n' 'PASS: launcher icon lookup follows GTK configuration and the explicit Quickshell override.'
