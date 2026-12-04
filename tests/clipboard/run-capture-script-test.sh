#!/usr/bin/env bash
# Exercises the capture script that ClipboardService.qml hands to
# `wl-paste --watch`, without a compositor: a stub wl-paste answers the type
# list and the data request, the payload is fed on stdin the way wl-paste
# streams the selection, and the script is extracted from the QML so the two
# cannot drift.
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
for dependency in python3 jq md5sum stat head grep timeout; do
  command -v "$dependency" >/dev/null || { printf 'SKIP: capture script test needs %s\n' "$dependency"; exit 0; }
done

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

python3 - "$repo/modules/clipboard/ClipboardService.qml" "$work/capture.sh" <<'PY'
import pathlib, re, sys
source = pathlib.Path(sys.argv[1]).read_text()
block = source.split('readonly property var captureScript: [', 1)[1].split('].join("\\n")', 1)[0]
lines = re.findall(r"^\s*'(.*)',?$", block, re.M)
out = [line.replace("\\'", "'").replace("\\\\", "\\") for line in lines]
if not out:
    raise SystemExit('could not extract the capture script')
pathlib.Path(sys.argv[2]).write_text("\n".join(out) + "\n")
PY

mkdir -m 700 "$work/blobs" "$work/bin"

# Stub wl-paste: --list-types prints $TYPES; a data request cats $PAYLOAD.
cat > "$work/bin/wl-paste" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  --list-types) printf '%s\n' "${TYPES:-}" ;;
  *) cat "${PAYLOAD:-/dev/null}" ;;
esac
STUB
chmod +x "$work/bin/wl-paste"
export PATH="$work/bin:$PATH"

fail() { printf 'FAIL %s\n' "$1" >&2; exit 1; }

# capture <types> <payload-file> [state] — stdin and the stub both see the file.
capture() {
  local types=$1 payload=$2 state=${3:-data}
  TYPES=$types PAYLOAD=$payload CLIPBOARD_STATE=$state \
    bash "$work/capture.sh" "$work/blobs" < "$payload"
}

md5_of() { local out; out=$(md5sum < "$1"); printf '%s' "${out%% *}"; }

# 1. Short text stays inline.
printf '%s' 'hello clipboard' > "$work/text"
out=$(capture 'text/plain' "$work/text")
[[ $(jq -r '.type' <<<"$out") == text ]] || fail 'plain text type'
[[ $(jq -r '.text' <<<"$out") == 'hello clipboard' ]] || fail 'plain text payload'
[[ $(jq -r '.mime' <<<"$out") == text/plain ]] || fail 'plain text mime'
[[ $(jq -r 'has("path")' <<<"$out") == false ]] || fail 'short text got a blob'

# 2. Password-manager offers and sensitive state are ignored before any read.
out=$(capture $'text/plain\nx-kde-passwordManagerHint' "$work/text")
[[ -z $out ]] || fail 'password-manager offer was captured'
out=$(capture 'text/plain' "$work/text" sensitive)
[[ -z $out ]] || fail 'sensitive state was captured'

# 3. A type list with no text type is ignored.
printf '%%PDF-1.4' > "$work/pdf"
out=$(capture 'application/pdf' "$work/pdf")
[[ -z $out ]] || fail 'non-text offer was captured'

# 4. Text at the inline limit spills to text-<md5>.txt with a 30 720-byte prefix.
python3 -c 'import sys; sys.stdout.write("x" * 40000)' > "$work/long"
out=$(capture 'text/plain' "$work/long")
path=$(jq -r '.path' <<<"$out")
[[ -f $path ]] || fail 'long text blob missing'
[[ $(basename "$path") == "text-$(md5_of "$work/long").txt" ]] || fail 'long text blob name'
[[ $(jq -r '.bytes' <<<"$out") == 40000 ]] || fail 'long text byte count'
[[ $(jq -r '.text | length' <<<"$out") == 30720 ]] || fail 'long text inline prefix length'

# 5. Images become content-addressed blobs with their exact bytes.
python3 - "$work/image.png" <<'PY'
import pathlib, struct, sys, zlib
def chunk(name, data):
    return struct.pack('>I', len(data)) + name + data + struct.pack('>I', zlib.crc32(name + data))
header = struct.pack('>IIBBBBB', 4, 3, 8, 2, 0, 0, 0)
pixels = b''.join(b'\0' + bytes(v for x in range(4) for v in (x * 7, y * 9, 99)) for y in range(3))
pathlib.Path(sys.argv[1]).write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
    + chunk(b'IDAT', zlib.compress(pixels)) + chunk(b'IEND', b''))
PY
out=$(capture $'image/png\ntext/plain' "$work/image.png")
path=$(jq -r '.path' <<<"$out")
[[ $(basename "$path") == "$(md5_of "$work/image.png").png" ]] || fail 'image blob name'
cmp -s "$path" "$work/image.png" || fail 'image blob bytes differ'

# 6. A file-manager URI list keeps its exact bytes and its MIME type.
printf 'file:///tmp/example%%20file.txt\r\nfile:///tmp/second.txt\r\n' > "$work/uris"
out=$(capture $'text/uri-list\ntext/plain' "$work/uris")
[[ $(jq -r '.mime' <<<"$out") == text/uri-list ]] || fail 'uri-list mime'
jq -j '.text' <<<"$out" > "$work/uri-roundtrip.txt"
cmp -s "$work/uri-roundtrip.txt" "$work/uris" || fail 'uri-list bytes changed'

# 7. An ordinary URI list that is not a file list stays plain text.
printf 'https://example.com/\r\n' > "$work/links"
out=$(capture $'text/uri-list\ntext/plain' "$work/links")
[[ $(jq -r '.mime' <<<"$out") == text/plain ]] || fail 'non-file URI list became text/uri-list'

printf '%s\n' 'Clipboard capture script test passed.'
