#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
qml=$(command -v qml || command -v qml6 || true)
[[ -n $qml ]] || { printf '%s\n' 'SKIP: preview render test needs the Qt qml runtime'; exit 0; }
command -v python3 >/dev/null || { printf '%s\n' 'SKIP: preview render test needs python3'; exit 0; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# Quickshell maps the shell root to `qs`, so mirror that and stage the harness in
# the import root: the Qt runtime only loads a root document from there.
ln -s "$repo" "$work/qs"
ln -s "$repo/tests/clipboard/ImagePreviewHarness.qml" "$work/"
ln -s "$repo/tests/clipboard/fixtures" "$work/fixtures"

export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software NO_COLOR=1
unset WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY

render() {
  (cd "$work" && "$qml" -I "$work" ImagePreviewHarness.qml) > "$work/render.log" 2>&1
}

status=0
render || status=$?

# An unwrapped Nix qml has no compiled-in import path; retry against its prefix.
if ((status != 0)) && [[ -z ${QML_IMPORT_PATH:-} ]]; then
  prefix=$(dirname -- "$(readlink -f -- "$qml")")/../lib/qt-6/qml
  if [[ -d $prefix ]]; then
    status=0
    QML_IMPORT_PATH=$(cd -- "$prefix" && pwd) render || status=$?
  fi
fi

if ((status != 0)) && grep -Fq 'Did not load any objects' "$work/render.log" 2>/dev/null; then
  printf '%s\n' 'SKIP: preview render test needs a Qt qml runtime with QML import paths'
  exit 0
fi

if ((status != 0)); then
  cat -- "$work/render.log" >&2
  case "$status" in
    2) reason='no image was requested for the preview' ;;
    3) reason='the front preview image never reached Image.Ready' ;;
    *) reason='the preview harness did not run' ;;
  esac
  printf 'preview render test failed: %s\n' "$reason" >&2
  exit 1
fi

python3 - "$work" <<'PY'
import pathlib
import struct
import sys
import zlib

work = pathlib.Path(sys.argv[1])


def decode(path):
    """Minimal PNG reader so the test needs nothing beyond python3."""
    raw = path.read_bytes()
    if raw[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit(f'{path.name}: not a PNG')
    pos, idat, width, height, depth, color = 8, b'', 0, 0, 0, 0
    while pos < len(raw):
        (length,) = struct.unpack('>I', raw[pos:pos + 4])
        kind = raw[pos + 4:pos + 8]
        body = raw[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b'IHDR':
            width, height, depth, color = struct.unpack('>IIBB', body[:10])
        elif kind == b'IDAT':
            idat += body
        elif kind == b'IEND':
            break
    if depth != 8 or color not in (2, 6):
        raise SystemExit(f'{path.name}: unsupported PNG format {depth}/{color}')
    data = zlib.decompress(idat)
    bpp = 4 if color == 6 else 3
    stride = width * bpp
    previous = bytearray(stride)
    rows, offset = [], 0
    for _ in range(height):
        filter_type = data[offset]
        offset += 1
        line = bytearray(data[offset:offset + stride])
        offset += stride
        if filter_type == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 0xFF
        elif filter_type == 2:
            for x in range(stride):
                line[x] = (line[x] + previous[x]) & 0xFF
        elif filter_type == 3:
            for x in range(stride):
                left = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((left + previous[x]) >> 1)) & 0xFF
        elif filter_type == 4:
            for x in range(stride):
                left = line[x - bpp] if x >= bpp else 0
                up = previous[x]
                corner = previous[x - bpp] if x >= bpp else 0
                estimate = left + up - corner
                a, b, c = abs(estimate - left), abs(estimate - up), abs(estimate - corner)
                predictor = left if a <= b and a <= c else (up if b <= c else corner)
                line[x] = (line[x] + predictor) & 0xFF
        rows.append(bytes(line))
        previous = line
    return width, height, bpp, b''.join(rows)


def painted(width, height, bpp, pixels):
    total = 0
    for i in range(0, width * height * bpp, bpp):
        if pixels[i] or pixels[i + 1] or pixels[i + 2]:
            total += 1
    return total


failed = False
for stage in ('cold', 'cached'):
    path = work / f'{stage}.png'
    if not path.exists():
        print(f'FAIL {stage}: no frame was captured', file=sys.stderr)
        failed = True
        continue
    width, height, bpp, pixels = decode(path)
    shown = painted(width, height, bpp, pixels)
    if shown == 0:
        print(f'FAIL {stage}: the preview pane rendered a blank frame', file=sys.stderr)
        failed = True
    else:
        print(f'ok {stage}: {shown}/{width * height} preview pixels painted')
sys.exit(1 if failed else 0)
PY

printf '%s\n' 'Clipboard preview render test passed.'
