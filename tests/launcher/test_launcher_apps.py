import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / 'modules/launcher/launcher_apps.py'
sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location('launcher_apps', HELPER)
apps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(apps)


class LauncherAppsHelperTest(unittest.TestCase):
    def setUp(self):
        work = self.enterContext(tempfile.TemporaryDirectory())
        self.base = Path(work).resolve()
        self.home = self.base / 'home'
        self.data_home = self.base / 'data'
        self.data_system = self.base / 'system'
        self.bin = self.base / 'bin'
        for directory in (self.home, self.data_home, self.data_system, self.bin):
            directory.mkdir(parents=True, exist_ok=True)

        self.env = {
            'HOME': str(self.home),
            'XDG_DATA_HOME': str(self.data_home),
            'XDG_DATA_DIRS': str(self.data_system),
            'XDG_CURRENT_DESKTOP': 'Hyprland:Other',
            'XDG_SESSION_DESKTOP': 'Hyprland',
            'DESKTOP_SESSION': 'Hyprland',
            'PATH': str(self.bin),
            'PYTHONDONTWRITEBYTECODE': '1',
        }
        self.patch = patch.dict(os.environ, self.env, clear=False)
        self.patch.start()
        self.addCleanup(self.patch.stop)
        os.environ.pop('TERMINAL', None)

    def entry(self, root, relative, *lines, name=None):
        path = root / 'applications' / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        body = ['[Desktop Entry]', 'Type=Application', f'Name={name or path.stem}', 'Exec=true']
        body.extend(lines)
        path.write_text('\n'.join(body) + '\n', encoding='utf-8')
        return path

    def terminal(self, name):
        path = self.bin / name
        path.write_text('#!/bin/sh\nexit 0\n', encoding='utf-8')
        path.chmod(0o755)
        return path

    def test_visibility_rules_and_xdg_precedence(self):
        self.entry(self.data_home, 'visible.desktop')
        self.entry(self.data_home, 'hidden.desktop', 'Hidden=true')
        self.entry(self.data_home, 'nodisplay.desktop', 'NoDisplay=true')
        self.entry(self.data_home, 'only-hyprland.desktop', 'OnlyShowIn=Hyprland;')
        self.entry(self.data_home, 'only-gnome.desktop', 'OnlyShowIn=GNOME;')
        self.entry(self.data_home, 'not-hyprland.desktop', 'NotShowIn=Hyprland;')
        self.entry(self.data_home, 'not-gnome.desktop', 'NotShowIn=GNOME;')
        self.entry(self.data_home, 'sub/nested.desktop')
        self.entry(self.data_home, 'overridden.desktop', 'Hidden=true')
        self.entry(self.data_home, 'unmasked.desktop')

        self.entry(self.data_system, 'overridden.desktop')
        self.entry(self.data_system, 'unmasked.desktop', 'Hidden=true')
        self.entry(self.data_system, 'system-only.desktop', 'OnlyShowIn=GNOME;')
        link = self.data_system / 'applications/link.desktop'
        link.write_text('[Desktop Entry]\nType=Link\nName=Link\n', encoding='utf-8')

        self.assertEqual(apps.scan_visibility(), {
            'hidden': 'hidden',
            'nodisplay': 'no-display',
            'only-gnome': 'only-show-in',
            'not-hyprland': 'not-show-in',
            'overridden': 'hidden',
            'system-only': 'only-show-in',
        })

    def test_ids_match_quickshell_and_keep_a_desktop_suffix_in_the_filename(self):
        # org.telegram.desktop.desktop is id org.telegram.desktop in
        # Quickshell 0.3.2, which strips only the extension.
        self.entry(self.data_home, 'org.telegram.desktop.desktop', 'OnlyShowIn=GNOME;')
        self.entry(self.data_home, 'sub/org.telegram.desktop.desktop')
        self.entry(self.data_home, 'foo.desktop')

        ids = sorted(desktop_id for desktop_id, _ in
                     apps.walk_desktop_files(self.data_home / 'applications'))
        self.assertEqual(ids, ['foo', 'org.telegram.desktop', 'sub-org.telegram.desktop'])
        self.assertEqual(apps.scan_visibility(), {
            'org.telegram.desktop': 'only-show-in',
        })

    def test_cli_probe_reports_hidden_entries_and_terminal(self):
        self.entry(self.data_home, 'only-gnome.desktop', 'OnlyShowIn=GNOME;')
        self.entry(self.data_home, 'always.desktop')
        self.terminal('foot')

        result = subprocess.run(
            [sys.executable, str(HELPER), 'probe'],
            env=dict(os.environ), capture_output=True, text=True, timeout=10, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        payload = json.loads(result.stdout)
        self.assertEqual(payload['hidden'], {'only-gnome': 'only-show-in'})
        self.assertEqual(payload['session'], ['Hyprland', 'Other'])
        self.assertEqual(payload['terminal']['command'], ['foot'])
        self.assertEqual(payload['terminal']['source'], 'PATH')

    def test_terminal_override_and_known_separators(self):
        self.terminal('alacritty')
        self.assertEqual(apps.detect_terminal()['command'], ['alacritty', '-e'])
        os.environ['TERMINAL'] = 'alacritty -e'
        self.assertEqual(apps.detect_terminal()['command'], ['alacritty', '-e'])
        os.environ['TERMINAL'] = 'alacritty --class launcher'
        self.assertEqual(apps.detect_terminal()['command'], ['alacritty', '--class', 'launcher', '-e'])

        self.terminal('wezterm')
        os.environ['TERMINAL'] = 'wezterm start'
        self.assertEqual(apps.detect_terminal()['command'], ['wezterm', 'start', '--'])

        self.terminal('kitty')
        os.environ['TERMINAL'] = 'kitty --single-instance'
        self.assertEqual(apps.detect_terminal()['command'], ['kitty', '--single-instance'])
        os.environ['TERMINAL'] = 'kitty -e'
        self.assertEqual(apps.detect_terminal()['command'], ['kitty', '-e'])

        self.terminal('custom-terminal')
        os.environ['TERMINAL'] = 'custom-terminal'
        self.assertEqual(apps.detect_terminal()['command'], ['custom-terminal', '-e'])

    def test_alternatives_symlink_uses_the_real_terminal_protocol(self):
        (self.bin / 'x-terminal-emulator').symlink_to(self.terminal('foot'))
        detected = apps.detect_terminal()
        self.assertEqual(detected['command'], ['x-terminal-emulator'])
        self.assertEqual(detected['name'], 'foot')

    def test_terminal_fallback_and_absence(self):
        self.terminal('foot')
        os.environ['TERMINAL'] = 'definitely-not-installed'
        self.assertEqual(apps.detect_terminal()['command'], ['foot'])

        (self.bin / 'foot').unlink()
        os.environ.pop('TERMINAL', None)
        self.assertIsNone(apps.detect_terminal())


if __name__ == '__main__':
    unittest.main()
