#!/usr/bin/env python3
"""Minimal XDG support for LauncherApps.qml.

Quickshell already hides desktop entries with Hidden=true or NoDisplay=true
from DesktopEntries.applications. It does not apply the session-dependent
OnlyShowIn/NotShowIn keys, so this helper rescans the XDG application
directories with the same precedence and id rules and reports those entries.

It also finds a terminal emulator for entries with Terminal=true. No GTK,
UWSM, or distribution-specific launcher is required. Set TERMINAL to override
the search, e.g. TERMINAL="kitty" or TERMINAL="alacritty -e".
"""

import json
import os
from pathlib import Path
import re
import shlex
import shutil
import sys

DEFAULT_DATA_DIRS = "/usr/local/share:/usr/share"
DESKTOP_SUFFIX = ".desktop"

# Extra arguments needed before the command. An empty list means the terminal
# accepts the command directly, as kitty and foot do.
TERMINAL_SUFFIXES = {
    "xdg-terminal-exec": [],
    "x-terminal-emulator": ["-e"],
    "xterm": ["-e"],
    "urxvt": ["-e"],
    "st": ["-e"],
    "alacritty": ["-e"],
    "kitty": [],
    "foot": [],
    "wezterm": ["start", "--"],
    "ghostty": ["-e"],
    "konsole": ["-e"],
    "gnome-terminal": ["--"],
    "kgx": ["--"],
    "ptyxis": ["--"],
    "xfce4-terminal": ["-x"],
    "terminator": ["-x"],
}
TERMINAL_ORDER = [
    "xdg-terminal-exec",
    "x-terminal-emulator",
    "foot",
    "kitty",
    "alacritty",
    "wezterm",
    "ghostty",
    "konsole",
    "gnome-terminal",
    "kgx",
    "ptyxis",
    "xfce4-terminal",
    "xterm",
    "urxvt",
    "st",
    "terminator",
]
COMMAND_SEPARATORS = {"-e", "--", "-x", "start"}


def application_dirs():
    """XDG application dirs in increasing priority order, matching Quickshell."""
    home = os.environ.get("HOME", "")
    data_home = os.environ.get("XDG_DATA_HOME", "")
    if not data_home and home:
        data_home = os.path.join(home, ".local", "share")

    dirs = []
    if data_home:
        dirs.append(os.path.join(data_home, "applications"))

    data_dirs = os.environ.get("XDG_DATA_DIRS", "") or DEFAULT_DATA_DIRS
    for base in data_dirs.split(":"):
        if base:
            dirs.append(os.path.join(base, "applications"))
    return dirs


def session_names():
    names = set()
    for key in ("XDG_CURRENT_DESKTOP", "XDG_SESSION_DESKTOP", "DESKTOP_SESSION"):
        for part in re.split(r"[:;]", os.environ.get(key, "")):
            part = part.strip()
            if part:
                names.add(part)
    return names


def walk_desktop_files(directory):
    """Yield (desktop id, path) using Quickshell's exact id rule.

    Quickshell uses QFileInfo.completeBaseName(), so only the final .desktop
    extension is removed and a filename like org.telegram.desktop.desktop
    keeps the id org.telegram.desktop. Subdirectory prefixes are joined with
    '-', matching the desktop entry specification.
    """
    root = Path(directory)
    try:
        if not root.is_dir():
            return
        for path in root.rglob("*"):
            if not path.is_file() or path.suffix != DESKTOP_SUFFIX:
                continue
            relative = path.relative_to(root).as_posix()
            desktop_id = relative[: -len(DESKTOP_SUFFIX)].replace("/", "-")
            yield desktop_id, path
    except OSError:
        return


def parse_entry(path):
    """Return the Desktop Entry group, or None when it is not an application."""
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None

    values = {}
    in_entry = False
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            in_entry = line == "[Desktop Entry]"
            continue
        if not in_entry:
            continue
        key, separator, value = line.partition("=")
        if not separator:
            continue
        # Drop a [locale] suffix. Visibility keys are not localized, but this
        # also matches how Quickshell parses the file.
        key = key.split("[", 1)[0].strip()
        values[key] = value

    if values.get("Type") != "Application":
        return None
    return values


def list_value(value):
    return {item.strip() for item in str(value or "").split(";") if item.strip()}


def hidden_reason(entry, sessions):
    if entry.get("Hidden") == "true":
        return "hidden"
    if entry.get("NoDisplay") == "true":
        return "no-display"

    only_show_in = list_value(entry.get("OnlyShowIn"))
    if only_show_in and not only_show_in.intersection(sessions):
        return "only-show-in"

    not_show_in = list_value(entry.get("NotShowIn"))
    if not_show_in.intersection(sessions):
        return "not-show-in"

    return ""


def scan_visibility():
    """Map hidden desktop ids to the rule that hid them.

    Directories are read lowest precedence first so a user entry replaces a
    system entry with the same id, as it does in Quickshell.
    """
    sessions = session_names()
    hidden = {}
    for directory in reversed(application_dirs()):
        for desktop_id, path in walk_desktop_files(directory):
            entry = parse_entry(path)
            if entry is None:
                hidden.pop(desktop_id, None)
                continue
            reason = hidden_reason(entry, sessions)
            if reason:
                hidden[desktop_id] = reason
            else:
                hidden.pop(desktop_id, None)
    return hidden


def resolved_program(program):
    """The real executable name behind a PATH entry or alternatives symlink."""
    path = shutil.which(program)
    return os.path.basename(os.path.realpath(path)) if path else ""


def terminal_arguments(tokens, program=""):
    if not tokens:
        return []
    program = program or os.path.basename(tokens[0])
    suffix = TERMINAL_SUFFIXES.get(program, ["-e"])
    rest = tokens[1:]

    if any(token in COMMAND_SEPARATORS for token in rest):
        if program == "wezterm" and "start" in rest and "--" not in rest:
            return tokens + ["--"]
        return tokens
    return tokens + suffix


def detect_terminal():
    override = os.environ.get("TERMINAL", "").strip()
    if override:
        try:
            tokens = shlex.split(override)
        except ValueError:
            tokens = []
        program = resolved_program(tokens[0]) if tokens else ""
        if tokens and program:
            command = terminal_arguments(tokens, program)
            if command:
                return {
                    "command": command,
                    "name": program,
                    "source": "TERMINAL",
                }

    for name in TERMINAL_ORDER:
        program = resolved_program(name)
        if not program:
            continue
        return {
            "command": [name] + TERMINAL_SUFFIXES.get(program, TERMINAL_SUFFIXES.get(name, ["-e"])),
            "name": program,
            "source": "PATH",
        }
    return None


def probe():
    return {
        "hidden": scan_visibility(),
        "session": sorted(session_names()),
        "terminal": detect_terminal(),
    }


def main(argv):
    action = argv[1] if len(argv) == 2 else ""
    if action == "probe":
        payload = probe()
    elif action == "visibility":
        payload = {"hidden": scan_visibility(), "session": sorted(session_names())}
    elif action == "terminal":
        payload = {"terminal": detect_terminal()}
    else:
        print("usage: launcher_apps.py probe|visibility|terminal", file=sys.stderr)
        return 2

    print(json.dumps(payload, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
