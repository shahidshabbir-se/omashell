# Installing Omashell

Omashell runs on Linux with Wayland and Hyprland. It is a Quickshell configuration, not a replacement for Hyprland. The shell can be installed per-user from a checkout or declaratively with Nix/Home Manager.

## User install (non-Nix)

Install Quickshell, Hyprland, `jq`, Python 3, `wl-clipboard`, `wtype`, and the Omasnap build dependencies with your distribution's package manager. The installer checks every tool listed below and stops when a required one is missing; it never installs distribution packages itself. `./install.sh --check` prints the full list with a feature name for each optional tool. Omasnap requires CMake, Make, a C++23 compiler, `pkg-config`, `wayland-scanner`, Qt 6.8 development packages (including Qt Test), LayerShellQt, Wayland development files and protocols, and libdeflate. The installer also uses `curl`, `jq`, and `tar` to fetch its latest release source. If `omasnap` is already on `PATH`, the installer reuses it and does not need the Omasnap build dependencies. Then, from a checkout:

```sh
./install.sh --check
./install.sh
```

This copies the shell to `${XDG_DATA_HOME:-~/.local/share}/omashell` and creates `~/.local/bin/omashell`. Add `~/.local/bin` to `PATH` if needed. To update, pull the checkout and rerun `./install.sh`. To uninstall, run `./install.sh --uninstall`; user settings and runtime state are preserved.

The installer checks dependencies in these groups:

- **Required.** `bash`, `python3`, `realpath`, `readlink`, `stat`, `md5sum`, `setpriv`, Quickshell (`qs` or `quickshell`), `hyprctl`, `jq`, `wl-copy`, `wl-paste`, and `wtype` (the clipboard view pastes with it). Anything missing here aborts the install.
- **Optional, by feature.** The shell starts without these and leaves the affected control unavailable: `nmcli` (network panel), `iw` (signal strength and link rate), `ip` and `qrencode` (QR share), `awk` (network and system scripts), `curl` (weather, speed tests, album art), `cava` (visualizer), `pactl`/`wpctl` (audio), `brightnessctl`, `awww` (wallpapers), `upower` (battery), `powerprofilesctl` (profiles), `bluetoothctl`, `timedatectl` (world clock), `systemd-inhibit` (stay awake), `systemd-run` (Display previews), `systemctl` (user service), `pkill` (clipboard watcher cleanup), and `xdg-open` (links and screenshots).
- **Qt image format plugins.** PNG and JPEG previews come from Qt Base. WebP clipboard entries and WebP wallpapers need the separate plugin package (`qt6-imageformats` on Arch, `qt6-qtimageformats` on Fedora, `qt6-image-formats-plugins` on Debian family); without it those previews stay blank while the entries themselves still work.

### Wallpapers

Open the wallpaper picker with `omashell ipc call omashell toggleWallpaper` or bind that command in Hyprland. There is no bar widget. The picker shows personal and downloaded backgrounds together in one carousel. It reads `~/Pictures/Wallpapers` by default. To use a different set of files or folders, set `wallpaper.sources` in `shell.json`:

```json
{
  "wallpaper": {
    "sources": ["~/Pictures/Wallpapers", "~/Pictures/favorites/forest.jpg", "/mnt/media/backgrounds"]
  }
}
```

Use `[]` to omit personal sources. Folders are scanned one level deep. The older `wallpaper.directory` setting still works as shorthand for one local source. Browse with the arrow keys, scroll wheel, or by clicking a side preview. Press Enter or click the center preview to set it on all outputs with a random transition. Install `awww` and the Qt 6 image formats plugins and start `awww-daemon` with your Wayland session if it is not already running.

On standalone installs, install Python Pillow (`python-pillow` on Arch) for disk-cached previews. `dwebp` (from `libwebp` on Arch) speeds up large WebP images. Both are included in the Nix package. Without Pillow, Qt decodes size-limited previews directly. The generated previews are disposable and live under `$XDG_CACHE_HOME/omashell/wallpaper-previews-v1` (default `~/.cache/omashell/wallpaper-previews-v1`); original images are never changed.

**Optional Omarchy wallpapers.** The standalone installer asks whether to download them on an interactive terminal; the default is to skip. Say yes to choose themes by name or number, or choose `all`. For unattended setups:

```sh
./install.sh --omarchy-wallpapers catppuccin,tokyo-night  # or: all
./install.sh --no-omarchy-wallpapers                    # skip even on a terminal
```

The installer reads the current upstream catalog and downloads only image files from the requested themes, not themes, scripts, or videos. It saves them under `$XDG_DATA_HOME/omashell-wallpapers/omarchy` (default `~/.local/share/omashell-wallpapers/omarchy`), separate from personal files and the shell install. Run the same command again to add newly published images; previously downloaded copies are retained. It never sets the active wallpaper. The images come from [Omarchy upstream](https://github.com/omacom/omarchy); Omashell does not bundle or relicense them.

Optional widgets need additional system tools. The dependency check lists them. Network features need NetworkManager (`nmcli`); the QR share action additionally needs `qrencode` and `ip`. Audio controls need PipeWire/WirePlumber (`wpctl`) and `pactl`; the visualizer needs `cava`; battery information uses UPower; profile controls use `powerprofilesctl`; Bluetooth controls use `bluetoothctl`; weather and city search need `curl`. Screenshot capture uses Omasnap: the installer builds the latest Omasnap release into its managed user install when no `omasnap` command is already available.

To have the installer create and enable a user service:

```sh
./install.sh --enable-service --target graphical-session.target
```

Use a session target that exists in your setup, such as `hyprland-session.target`. `--enable-service` needs a reachable systemd user manager (`systemctl --user`), so run it from your logged-in session rather than from a TTY login. The installer warns when systemd does not know the target unit but still writes the service; unmanaged service files are never touched. It enables the generated unit and restarts it, so rerunning `./install.sh` applies an update to the running shell, and a plain `./install.sh` also restarts an already-installed managed service. The unit starts Omashell after the target, keeps it in `session.slice`, and restarts it on failure. To remove only the Omashell-managed service:

```sh
./install.sh --disable-service
```

The installer does not install distribution packages. On Arch Linux and other standalone installs, it adds a marked Display include to an existing, local `hyprland.lua` and configures Omashell to use it. Pass `--no-display-integration` to leave Hyprland untouched. The installer skips symlinked configs, existing explicit display profiles, and unmanaged files with the same name. `./bin/omashell` runs directly from a development checkout.

Configuration overrides live in `${XDG_CONFIG_HOME:-~/.config}/omashell/shell.json`. If absent, Omashell uses the bundled `config/shell.json` defaults. Notification and widget state remains under `$XDG_STATE_HOME/omashell` (or `~/.local/state/omashell`).

## NixOS / Home Manager

Add the repository as a flake input and import its Home Manager module. With Home Manager integrated into NixOS:

```nix
{
  inputs.omashell.url = "github:shahidshabbir-se/omashell";
  inputs.omashell.inputs.nixpkgs.follows = "nixpkgs";

  # In the NixOS configuration:
  home-manager.sharedModules = [ inputs.omashell.homeManagerModules.default ];
  home-manager.users.yourUser.programs.omashell = {
    enable = true;
    systemd.enable = true;
    # Optional: target = "hyprland-session.target";
    # Optional: settings = { bar.right = [ "notifications" "network" "audio" "power" ]; };
  };
}
```

Or import `inputs.omashell.homeManagerModules.default` into a standalone Home Manager configuration. The module adds the package to `home.packages`; the user service is opt-in and defaults to Home Manager's Wayland session target. `settings` is written declaratively to `omashell/shell.json`.

The flake also exposes `packages.<system>.default` and supports `x86_64-linux` and `aarch64-linux`. Quickshell and Omashell's helper executables are included in the package runtime environment. Nix installs the shell under the store; do not edit that copy. Use the Home Manager settings option or the XDG config override instead.

The Nix package includes Omasnap and the Omashell screenshot clients; it provides command-line clients, not system daemons. Enable/configure NetworkManager, PipeWire/WirePlumber, UPower, Bluetooth, and Hyprland in the NixOS configuration when those features are wanted.

### Optional Omarchy wallpapers on NixOS

Add an upstream source input to your flake when you want these wallpapers. The lock file pins the revision; the input is not needed for personal sources.

```nix
# flake.nix inputs
inputs.omarchy-wallpapers = {
  url = "github:omacom/omarchy";
  flake = false;
};

# Home Manager user configuration, with your flake inputs in scope
programs.omashell.wallpaper.omarchy = {
  enable = true;
  source = inputs.omarchy-wallpapers.outPath;
  themes = [ "catppuccin" "tokyo-night" ]; # omit or set null for all themes
};
```

Nix fetches the pinned source, but Omashell only lists the selected directories' image files and never runs any Omarchy code. To refresh the source, run `nix flake update omarchy-wallpapers` in your configuration and rebuild. An applied image from the Nix store is copied to user data so garbage collection cannot remove your active wallpaper.

## Screenshot helpers

```sh
omashell-screenshot [smart|region|windows|fullscreen|scroll] [copy|save]
omashell-open-screenshot [image]
omashell-open-screenshot --edit [image]
omasnap [--capture-region|--capture-window|--capture-fullscreen|--scroll]
```

The opener selects the newest image from `OMASNAP_SCREENSHOT_DIR` or `~/Pictures/Screenshots` when no path is supplied. `--edit` opens it in Omasnap; viewing uses `xdg-open`.

## Clipboard history

Clipboard History is a view of the launcher, opened with a keybind rather than a bar widget. To opt in to recording, add `"clipboard": { "enabled": true }` at the top level of `${XDG_CONFIG_HOME:-~/.config}/omashell/shell.json` (Home Manager: `programs.omashell.settings.clipboard.enabled = true;`). If you have no existing config, this is enough:

```json
{ "clipboard": { "enabled": true } }
```

Add **Super+Ctrl+V** in your Hyprland config's format:

```ini
bind = SUPER CTRL, V, exec, omashell ipc call omashell toggleClipboard
```

```lua
hl.bind("SUPER + CTRL + V", hl.dsp.exec_cmd("omashell ipc call omashell toggleClipboard"))
```

The clipboard keybind opens the **launcher** with Clipboard History in place of the search, the way [omacast](https://github.com/typecraft-dev/oma-cast#clipboard-history) hosts it: one window, entries on the left, a preview and information on the right, grouped into **Pinned**, **Today**, **Yesterday**, and **Earlier**. There is no separate picker window.

- **↑/↓** moves the active entry without wrapping. Moving the pointer over an entry also selects it, but wheel and touchpad scrolling move only the list. The active entry and its preview stay unchanged even if the row scrolls out of view; a navigation key brings the selection back into view. **Enter** or a click puts the selected entry back on the clipboard and pastes it into the app you came from; **Ctrl+Enter** only copies. Automatic paste needs `wtype` and uses **Ctrl+Shift+V** in terminals, **Shift+Insert** elsewhere. If focus changes or automatic paste is unavailable, paste manually.
- **Ctrl+Shift+P** pins or unpins an entry. **Ctrl+D** deletes it, and **Ctrl+Shift+D** asks before clearing all unpinned entries. **Ctrl+O** opens a link, email, or file entry with `xdg-open`. **Ctrl+K** or a right-click opens the selected entry's actions. **Ctrl+Shift+Enter** runs the entry's third action, **Ctrl+1**–**Ctrl+9** pick a row directly, **Ctrl+↑/↓** jump between sections, and **PageUp**/**PageDown** move eight rows.
- **Ctrl+P** opens the type filter (All Types, Text, Images, Files, Links, Colors): type to narrow the list and press **Enter** to apply it. **Escape** dismisses an open menu first, then closes the launcher in one press; it never drops you into the app search.
- One `wl-paste --watch` watcher collects text, images, and URI-list file selections. It skips offers marked sensitive and skips the focused app when it is a password manager. Add app IDs to `clipboard.disabledApplications` for more exclusions; common password managers are excluded by default. Apps that omit sensitive hints can still expose secrets, so disable recording when needed. Image entries need `wl-clipboard` to capture and `wtype` to paste; WebP previews additionally need the Qt image format plugins described above.

Clipboard history survives Omashell restarts and reboots. It is stored **unencrypted** in `${XDG_STATE_HOME:-~/.local/state}/omashell/clipboard/`: `clipboard.json` holds the entries, and images and text of 30 KiB or more are stored in separate files. File permissions restrict other ordinary users, but your account, root, and anyone who can read an unencrypted disk or backup can access the contents. Turning recording off stops new captures; it does not clear existing history.

Copies are deduplicated by content hash. Unpinned entries expire after seven days by default, with a 1,000-entry limit. Set `clipboard.historyDuration` to `P1D`, `P1W`, `P1M`, `P3M`, `P6M`, `P1Y`, or `unlimited`. Pinned entries are exempt from expiry and the cap. Earlier history formats are not migrated. Neither Omarchy nor an omacast installation is required.

## Launcher

The launcher is a horizontally centered overlay with no bar widget. Open it from a Hyprland exec binding:

```ini
bind = SUPER, SPACE, exec, omashell ipc call omashell toggleLauncher
```

```lua
hl.bind("SUPER + SPACE", hl.dsp.exec_cmd("omashell ipc call omashell toggleLauncher"))
```

Use `showLauncher` or `hideLauncher` instead of `toggleLauncher` when a binding should only open or close it. `launcherState` returns JSON with an `opened` boolean. `runLauncher ID` runs a launcher row directly, for example `omashell ipc call omashell runLauncher omashell:display`; it returns `false` when the row or command could not actually be dispatched.

Run one shell per display. Two instances of the same checkout each draw a bar and a launcher, while IPC reaches only one of them, so their windows cannot be dismissed consistently; `bin/omashell` therefore refuses to start a second interactive instance and leaves IPC calls alone. The launcher closes before dispatching a row, and it unmaps immediately rather than fading out, so a launched app or overlay can never leave a half-drawn launcher behind.

### App icons

Named icons use the icon theme selected by Quickshell. If you have not set `QS_ICON_THEME` or `QT_QPA_PLATFORMTHEME`, `omashell` uses `gtk-icon-theme-name` from your GTK 3 settings, falling back to GTK 4 settings. An application that provides an absolute icon path uses that image instead. Restart Omashell after changing your icon theme.

### Keys and behavior

- Type to search by title, description, keyword, or configured alias. **Up/Down** move the selection, **PageUp/PageDown** move up to eight rows, and **Enter** opens the active row. As in Clipboard History, scrolling the list does not change the active row, and keyboard navigation does not wrap at either end.
- **Ctrl+K** opens the actions menu for the selected row. **Escape** closes only that menu and keeps the search text; the row menu also opens on right-click and from **Actions** in the footer. The menu's own search strip filters action labels and never edits the launcher query.
- The menu is contextual and only lists actions the row supports: **Open Application** or **Run**, **Open New Window** for applications, **Copy Desktop ID** for applications, **Add to Favorites** / **Remove from Favorites** plus **Move Up/Down in Favorites**, **Set Alias** / **Change Alias** and **Remove Alias**, **Reset Ranking** for a learned row, and **Disable Application** or **Disable Command**.
- Shortcuts are handled only when the selected row offers that action: **Shift+Enter** for a new application window, **Ctrl+Shift+C** to copy a desktop id, **Ctrl+Shift+F** to add or remove a favorite, **Ctrl+Alt+Up/Down** to reorder favorites, and **Alt+Shift+D** to disable.
- **Set Alias** opens an inline editor seeded with the saved alias. **Enter** saves the trimmed value, an empty value clears the alias, and **Escape** cancels and restores focus to the launcher with the query unchanged.
- **Disable** removes the row from search and shows feedback with an **Undo** button and the **Ctrl+T** shortcut. Undo is tied to the exact id that was disabled and restores it even if the selection or query changed; feedback stays available for 12 seconds.
- **Escape** clears the current search first; pressing it again closes the launcher. Clicking outside closes it. The back arrow has the same effect as Escape.
- Opening an application that is already running focuses its most recent window. A launch only updates learned usage after the desktop entry or command was dispatched successfully.
- Commands close the launcher before opening their panel or picker, so the panel receives keyboard focus.

Applications are read from XDG desktop entries, including `Hidden`, `NoDisplay`, `OnlyShowIn`, `NotShowIn`, and terminal applications. Their catalog ids are namespaced as `app:<desktop-id>` without the `.desktop` suffix, so the earlier example of an installed Firefox entry is `app:firefox`. Applications that need a terminal require a supported terminal emulator (`TERMINAL` or a known emulator on `PATH`).

The launcher advertises the shell's own commands while the backing capability is available:

| Area | Command ids |
| --- | --- |
| Appearance | `omashell:display`, `omashell:wallpaper` |
| Connectivity | `omashell:network`, `omashell:bluetooth`, `omashell:wifi-share` |
| Sound | `omashell:audio` |
| Media | `omashell:music` |
| Notifications | `omashell:notifications`, `omashell:dnd` |
| Time | `omashell:calendar`, `omashell:weather`, `omashell:world-clock` |
| Capture | `omashell:screenshot`, `omashell:open-latest-screenshot`, `omashell:edit-latest-screenshot` |
| System | `omashell:power`, `omashell:clipboard` |

The table lists the command ids the launcher can advertise. Entries whose backing capability is absent are omitted: `omashell:music` requires an MPRIS player with current playback, `omashell:power` requires a UPower battery, and `omashell:bluetooth` requires an adapter. `omashell:wifi-share` requires a connected, non-enterprise Wi-Fi network and `qrencode`. Screenshot rows need their helper on `PATH`: `omashell:screenshot` and `omashell:edit-latest-screenshot` need `omasnap`, and `omashell:open-latest-screenshot` needs `xdg-open`. Helper availability is checked when the shell starts, while panel-backed entries update as devices and playback change.

`runLauncher` accepts those exact ids or an exact `app:<desktop-id>`; aliases such as `clipboard` or `display`, unknown ids, disabled entries, commands hidden by an unavailable capability, and unwired commands return `false`.

Launcher usage, aliases, favorites, and disabled entries live in `${XDG_STATE_HOME:-~/.local/state}/omashell/launcher/launcher.json`. Favorites, aliases, disabled entries, and learned ranking are managed from the actions menu described above and written to that file immediately. **Copy Desktop ID** copies the exact desktop entry id with one `.desktop` suffix appended: the `org.telegram.desktop` entry copies as `org.telegram.desktop.desktop`, and a file named `foo.desktop.desktop` (Quickshell id `foo.desktop`) also copies as `foo.desktop.desktop`. Disabling persists the id in `preferences.disabled`; **Undo** removes it while the feedback is shown. The launcher does not provide file search, calculator, or web search results.

### Testing

Run the model, application-source, state, and vendored-ranking tests from the checkout:

```sh
node --test tests/launcher/*.test.js tests/clipboard/*.test.js
python3 -m unittest tests/launcher/test_launcher_apps.py
./tests/launcher/run-launcher-state-tests.sh
./tests/launcher/run-launcher-leaf-tests.sh
./tests/launcher/run-icon-theme-test.sh        # requires headless Sway
./tests/clipboard/run-clipboard-test.sh        # requires headless Sway, wl-clipboard, wtype and Quickshell
./tests/clipboard/run-capture-script-test.sh   # needs only bash, jq and python3
./tests/clipboard/run-preview-render-test.sh   # requires the Qt qml runtime; prints SKIP without it
./tests/bar/runtime/run-panel-anchor-test.sh   # requires headless Sway and grim
./scripts/vendor-launcher-verify.sh
./lint.sh
```

`./lint.sh` also verifies the vendored omacast files against their pinned checksums, so an accidental edit to them fails the check.

`./tests/launcher/run-routing-test.sh` exercises the public IPC contract in disposable headless Sway when `sway`, `dbus-run-session`, and Quickshell are available; it prints `SKIP` instead of failing when that runtime is absent. It never connects to the live desktop.

## Display settings panel

The Display widget appears on the right by default, between Audio and Power. If you set your own `bar.right`, add `"display"` where you want it. You can also open the panel with `omashell ipc call omashell toggleDisplay`. The panel and bar icon can adjust the built-in brightness using `brightnessctl` when an unambiguous kernel backlight is available. Brightness is immediate and does not edit the profile. Scroll over the icon on the laptop display to adjust brightness in 5% steps.

Mode previews need one writable display profile. Choose the form that matches how Hyprland gets its monitor rule:

- `display.standalonePath` — a `.lua` fragment Omashell generates and updates. Hyprland loads it directly, so a saved setting survives config reloads and new sessions without NixOS. This is the option for other Linux distributions.
- `display.profilePath` — the version 1 JSON file described below, read by your Nix configuration. **Keep** saves it, and a rebuild makes it part of the NixOS generation.

When both are set, `display.standalonePath` takes precedence.

### Standalone Linux (no NixOS)

On a standard Arch Linux or other standalone installation, `./install.sh` sets up Display integration automatically if you already have a local `~/.config/hypr/hyprland.lua`. Open **Display**, preview changes, and choose **Keep**. There is no file to create or include manually. Uninstall removes the installer-managed include and leaves the saved display profile in place.

If you opted out, use a symlinked or custom Hyprland configuration, or run from the checkout without the installer, set `display.standalonePath` in `~/.config/omashell/shell.json` (merge it with any existing settings):

```json
{"display":{"standalonePath":"/home/you/.config/hypr/omashell-display.lua"}}
```

Include that dedicated file after your fallback monitor rules. Use a guarded include so the first login works before the panel creates it:

```lua
-- ~/.config/hypr/hyprland.lua
local display_path = "/home/you/.config/hypr/omashell-display.lua"
local display_file = io.open(display_path, "r")
if display_file then
  display_file:close()
  dofile(display_path)
end
```

The file does not need to exist beforehand. On first **Keep**, Omashell creates it with mode `0644`; its directory must already exist and be writable. Omashell owns the whole file and rewrites it atomically. The first line is a versioned header, followed by one generated `hl.monitor` rule:

```lua
-- omashell-display-profile: {"connector":"eDP-1","height":1080,"refreshRate":60,"scale":1.3333,"version":1,"width":1920}
hl.monitor({ output = "eDP-1", mode = "1920x1080@60.000000", position = "auto", scale = 1.333300 })
```

Do not edit that file by hand. Omashell reads the header, checks that the body exactly matches the header, and refuses to overwrite a file it does not recognize. To change settings, use the panel; to keep your own rules, include a separate file instead and leave this path unset.

Hyprland applies the fragment on startup and on `hyprctl reload`. Run a reload after **Keep** only if you need the saved rule restored immediately and the live mode was already reverted.

### NixOS / Home Manager JSON profile

With Home Manager, set `programs.omashell.settings.display.profilePath` to the checkout path **as a string**, not a Nix path value that would be copied into the store.

For example, track `hosts/nix/comet/display.json` in your dotfiles and have your Nix config read it with `builtins.fromJSON (builtins.readFile ./hosts/nix/comet/display.json)` (relative to the flake root). The version 1 format is:

```json
{
  "version": 1,
  "connector": "eDP-1",
  "width": 1920,
  "height": 1080,
  "refreshRate": 60,
  "scale": 1.3333
}
```

For an existing Home Manager configuration using `configType = "lua"`, the minimal integration is:

```nix
# In a module at the root of your dotfiles. Replace both example paths.
{ ... }:
let
  d = builtins.fromJSON (builtins.readFile ./hosts/comet/display.json);
in {
  programs.omashell.enable = true;
  programs.omashell.settings.display.profilePath = "/home/you/dotfiles/hosts/comet/display.json";
  wayland.windowManager.hyprland.settings.monitor = [{
    output = d.connector;
    mode = "${toString d.width}x${toString d.height}@${toString d.refreshRate}";
    position = "auto";
    scale = d.scale;
    transform = d.transform or 0;
  }];
}
```

Use this in place of the existing rule for that connector, not alongside it. Add the new profile to Git so a local Git flake can see it. Rebuild once to activate the integration, then rebuild after **Keep** to include the saved profile in a new NixOS generation. Keep one profile per host.

The panel supports one connected, unmirrored display at the default position, whether it is built in or external. It can rotate by 0°, 90°, 180°, or 270°; the optional `transform` field stores those values as `0` through `3`. It requires Hyprland Lua monitor control and `systemd-run` with a reachable systemd user manager; it refuses previews without an independent watchdog. VRR, flipped transforms, custom modelines, and multi-monitor layouts are not supported. Without a systemd user manager, brightness still works where `brightnessctl` does, but mode previews are unavailable. **Text size** applies to Omashell, not GTK apps or terminals.

For HDR or non-default color, set `"exactRule": true` in the writable JSON profile **only if** Hyprland already loads the color settings from an `hl.monitor` rule whose `output` exactly equals the connector (such as `DP-4`). Do not use this with a wildcard or `desc:` color rule: Hyprland only merges a monitor update when its selector exactly matches the existing rule. Keep the color fields in the Hyprland rule on rebuild; Omashell only saves the mode, scale, and rotation. The watchdog checks that the live pixel format and color settings are unchanged before confirming a preview or reporting a successful rollback.

The card layout is inspired by [Omarchy's monitor panel](https://github.com/omacom/omarchy/tree/b20d7876f5ec6a45d18b9e4383dc4b6d9e8492ab/shell/plugins/panels/monitor). The Omashell panel uses its own controls and backend and does not require Omarchy.

Selecting a scale, resolution, refresh rate, or rotation immediately previews the change and verifies it against Hyprland. **Keep** and **Revert** appear only during the preview. The watchdog restores the previous live mode on **Revert**, panel dismissal, or after 15 seconds without confirmation, including if the shell restarts. **Keep** atomically updates the profile without overwriting a detected edit made during preview. It does not rebuild, commit, or use `sudo`. In NixOS mode, rebuild to make the saved rule part of your generation; a reload or new session before then restores the previously built settings. In standalone mode, the included fragment is the saved rule.
