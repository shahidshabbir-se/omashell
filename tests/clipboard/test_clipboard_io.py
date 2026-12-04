import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("clipboard_io",
    Path(__file__).resolve().parents[2] / "modules/clipboard/clipboard_io.py")
transport = importlib.util.module_from_spec(spec)
spec.loader.exec_module(transport)


class ClipboardTransportTests(unittest.TestCase):
    def test_prefers_uri_lists_and_images_but_never_password_manager_offers(self):
        types = [b"text/plain", b"image/png", b"text/uri-list"]
        self.assertEqual(transport.mime_for(types), transport.FILES)
        self.assertEqual(transport.mime_for(types[:-1]), "image/png")
        self.assertEqual(transport.mime_for([b"UTF8_STRING"]), transport.TEXT)
        self.assertIsNone(transport.mime_for(types + [b"x-kde-passwordManagerHint"]))
        self.assertIsNone(transport.mime_for([b"application/octet-stream"]))

    def test_sensitive_selection_does_not_request_mimes_or_create_blobs(self):
        with tempfile.TemporaryDirectory() as temp, patch.dict(os.environ, {"CLIPBOARD_STATE": "sensitive"}), \
             patch.object(transport, "limited_paste") as paste:
            transport.capture(Path(temp))
            paste.assert_not_called()
            self.assertEqual(list(Path(temp).iterdir()), [])

    def test_long_text_and_file_lists_keep_exact_private_payload(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            payload = ("line\n" * 10000).encode("utf-8")
            first = transport.observe(directory, transport.TEXT, payload)
            self.assertEqual(first["bytes"], len(payload))
            self.assertEqual(len(first["text"]), transport.INLINE_TEXT_LIMIT)
            self.assertEqual(Path(first["path"]).read_bytes(), payload)
            self.assertEqual(Path(first["path"]).stat().st_mode & 0o777, 0o600)
            self.assertEqual(transport.observe(directory, transport.TEXT, payload), first)
            uris = b"file:///tmp/example%20file\r\n"
            note = transport.observe(directory, transport.FILES, uris)
            self.assertEqual(Path(note["path"]).read_bytes(), uris)
            self.assertEqual(json.loads(json.dumps(note))["mime"], "text/uri-list")

    def test_limits_and_path_safety(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            self.assertIsNone(transport.observe(directory, transport.TEXT, b"a" * (transport.MAX_TEXT + 1)))
            self.assertIsNone(transport.observe(directory, "image/png", b"Not a PNG"))
            self.assertIsNone(transport.observe(directory, transport.TEXT, b" \n"))
            with self.assertRaises(ValueError):
                transport.blob_path(directory, "../secret.txt")
            outside = directory / "outside"
            outside.mkdir(mode=0o755)
            with self.assertRaises(ValueError):
                transport.private_directory(outside)
            link = directory / "link"
            link.symlink_to(outside, target_is_directory=True)
            with self.assertRaises(ValueError):
                transport.private_directory(link)


if __name__ == "__main__":
    unittest.main()
