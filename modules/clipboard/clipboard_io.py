"""Wayland clipboard transport for the adapted omacast history."""

import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile

TEXT = "text/plain;charset=utf-8"
FILES = "text/uri-list"
IMAGES = {"image/png": "png", "image/jpeg": "jpg", "image/webp": "webp",
          "image/gif": "gif", "image/bmp": "bmp"}
MAX_IMAGE = 8 * 1024 * 1024
MAX_TEXT = 512 * 1024
INLINE_TEXT_LIMIT = 30720  # ClipboardHistory.INLINE_TEXT_LIMIT
BLOB = re.compile(r"[0-9a-f]{64}\.(?:png|jpg|webp|gif|bmp|txt)")


def private_directory(directory, create=False):
    path = Path(directory)
    if not path.is_absolute():
        raise ValueError("absolute state directory required")
    if create:
        path.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("clipboard directory must be private")
    return path


def watch(directory):
    # A second shell using the same state must not collect duplicate copies.
    locker = os.open(directory / "watch.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    fcntl.flock(locker, fcntl.LOCK_EX | fcntl.LOCK_NB)
    os.set_inheritable(locker, True)
    parent = os.getppid()
    if ctypes.CDLL(None).prctl(1, signal.SIGTERM, 0, 0, 0) != 0 or parent == 1 or os.getppid() != parent:
        raise RuntimeError("could not bind watcher lifetime to the shell")
    os.execvp("wl-paste", ["wl-paste", "--watch", sys.executable, __file__, "capture", str(directory)])


def limited_paste(args, limit):
    with subprocess.Popen(["wl-paste", *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
        try:
            data = child.stdout.read(limit + 1)
            if len(data) > limit or child.wait(timeout=1) != 0:
                return b""
            return data
        finally:
            if child.poll() is None:
                child.kill()


def mime_for(types):
    if not types or b"x-kde-passwordManagerHint" in types:
        return None
    for mime in (FILES, *IMAGES):
        if mime.encode() in types:
            return mime
    if any(t.startswith(b"text/") or t in (b"UTF8_STRING", b"STRING", b"TEXT") for t in types):
        return TEXT
    return None


def valid_image(mime, payload):
    if mime == "image/png":
        if not payload.startswith(b"\x89PNG\r\n\x1a\n") or payload[12:16] != b"IHDR":
            return False
        width = int.from_bytes(payload[16:20], "big")
        height = int.from_bytes(payload[20:24], "big")
        return 0 < width * height <= 40_000_000
    if mime == "image/jpeg":
        return payload.startswith(b"\xff\xd8\xff")
    if mime == "image/webp":
        return payload.startswith(b"RIFF") and payload[8:12] == b"WEBP"
    if mime == "image/gif":
        return payload.startswith((b"GIF87a", b"GIF89a"))
    return mime == "image/bmp" and payload.startswith(b"BM")


def observe(directory, mime, payload):
    if mime in IMAGES:
        if len(payload) > MAX_IMAGE or not valid_image(mime, payload):
            return None
        record = {"type": "image"}
        extension = IMAGES[mime]
    elif mime in (TEXT, FILES):
        if len(payload) > MAX_TEXT:
            return None
        encoding = "utf-16" if payload.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8"
        text = payload.decode(encoding, errors="replace")
        if not text.strip() or "\0" in text:
            return None
        if mime == TEXT:
            payload = text.encode("utf-8")
        if len(payload) > MAX_TEXT:
            return None
        record = {"type": "text", "text": text[:INLINE_TEXT_LIMIT]}
        # Keep the exact URI list for file-manager paste, even for a short list.
        extension = "txt" if len(payload) >= INLINE_TEXT_LIMIT or mime == FILES else ""
    else:
        return None

    digest = hashlib.sha256(mime.encode() + b"\0" + payload).hexdigest()
    if extension:
        path = directory / f"{digest}.{extension}"
        if not path.exists():
            with tempfile.NamedTemporaryFile(dir=directory, prefix=".capture-", delete=False) as temp:
                try:
                    temp.write(payload)
                    temp.close()
                    os.replace(temp.name, path)
                finally:
                    Path(temp.name).unlink(missing_ok=True)
        record["path"] = str(path)
    record.update(hash=digest, mime=mime, bytes=len(payload))
    return record


def capture(directory):
    if os.environ.get("CLIPBOARD_STATE") != "data":
        return

    def expired(*_):
        raise TimeoutError

    signal.signal(signal.SIGALRM, expired)
    signal.alarm(3)
    try:
        types = limited_paste(["--list-types"], 65536).splitlines()
        mime = mime_for(types)
        if mime is None:
            return
        limit = MAX_IMAGE if mime in IMAGES else MAX_TEXT
        offered = os.environ.get("CLIPBOARD_TYPE")
        if mime in IMAGES or mime == FILES:
            # The watcher's chosen data type need not be the richest one.
            payload = (sys.stdin.buffer.read(limit + 1) if offered == mime else
                       limited_paste(["--type", mime, "--no-newline"], limit))
        else:
            payload = sys.stdin.buffer.read(limit + 1)
        observation = observe(directory, mime, payload)
        if observation:
            print(json.dumps(observation, ensure_ascii=True), flush=True)
    finally:
        signal.alarm(0)


def blob_path(directory, name):
    if not BLOB.fullmatch(name):
        raise ValueError("invalid clipboard blob")
    return directory / name


def copy(directory, mime, name=None):
    if mime not in (TEXT, FILES, *IMAGES):
        raise ValueError("unsupported clipboard MIME")
    command = ["wl-copy", "--type", mime]
    if name is None:
        os.execvp(command[0], command)
    fd = os.open(blob_path(directory, name), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        os.close(fd)
        raise ValueError("not a clipboard blob")
    os.dup2(fd, 0)
    os.close(fd)
    os.execvp(command[0], command)


def main(action, path, *args):
    os.umask(0o077)
    directory = private_directory(path, create=action == "prepare")
    match action:
        case "prepare":
            return
        case "watch":
            watch(directory)
        case "capture":
            capture(directory)
        case "copy":
            copy(directory, *args)
        case "remove":
            for name in args:
                blob_path(directory, name).unlink(missing_ok=True)
        case _:
            raise ValueError("unknown clipboard operation")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (OSError, RuntimeError, subprocess.SubprocessError, TypeError, ValueError):
        # Neither clipboard data nor private filenames go to shell logs.
        sys.exit(1)
