#!/usr/bin/env zsh
# Regression: path expand, apply stickiness, prefix symmetry, png/mov, U+202F rename.
set -euo pipefail

ROOT="${0:A:h:h}"
CLIP="${CLIP2COPY_BIN:-$ROOT/bin/clip2copy}"
WATCH_SH="$ROOT/scripts/clip2copy-watch.sh"
FAIL=0

pass() { print -r -- "PASS $1"; }
fail() { print -r -- "FAIL $1 — $2"; FAIL=1; }

canon() { python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }

[[ -x "$CLIP" ]] || { print -u2 "run: make build-fast"; exit 1 }

PROBE="$(python3 -c 'import tempfile; print(tempfile.mkdtemp(prefix="clip2copy-regress-"))')"
mkdir -p "$PROBE/watch" "$PROBE/custom"
trap 'trash -- "$PROBE" 2>/dev/null || true' EXIT

export CLIP2COPY_NO_APPLY=1 CLIP2COPY_QUIET=1

"$CLIP" config set location "$PROBE/custom" >/dev/null
got="$(canon "$("$CLIP" config get location)")"
want="$(canon "$PROBE/custom")"
[[ "$got" == "$want" ]] && pass "custom_abs_path" || fail "custom_abs_path" "got=$got want=$want"

"$CLIP" config set location "\"$PROBE/custom\"" >/dev/null 2>&1 \
  && pass "quoted_path_stripped" \
  || fail "quoted_path_stripped" "quoted path rejected"

HOME_PROBE="clip2copy-regress-home-$$"
"$CLIP" config set location "$HOME_PROBE" >/dev/null
got="$(canon "$("$CLIP" config get location)")"
expected="$(canon "$HOME/$HOME_PROBE")"
[[ "$got" == "$expected" ]] && pass "relative_under_home" || fail "relative_under_home" "got=$got expected=$expected"
trash -- "$HOME/$HOME_PROBE" 2>/dev/null || true

# Prefix symmetry: empty defaults; empty stays empty (no forced sr)
"$CLIP" config set prefix "" >/dev/null
"$CLIP" config set record-prefix "" >/dev/null
p="$("$CLIP" config get prefix)"
rp="$("$CLIP" config get record-prefix)"
[[ -z "$p" && -z "$rp" ]] && pass "prefix_defaults_empty" || fail "prefix_defaults_empty" "prefix='$p' record='$rp'"

"$CLIP" config set prefix ss >/dev/null
"$CLIP" config set record-prefix sr >/dev/null
p="$("$CLIP" config get prefix)"
rp="$("$CLIP" config get record-prefix)"
[[ "$p" == "ss" && "$rp" == "sr" ]] && pass "prefix_optional_set" || fail "prefix_optional_set" "prefix='$p' record='$rp'"

"$CLIP" config set prefix "" >/dev/null
"$CLIP" config set record-prefix "" >/dev/null
rp="$("$CLIP" config get record-prefix)"
[[ -z "$rp" ]] && pass "record_prefix_empty_allowed" || fail "record_prefix_empty_allowed" "got='$rp'"

unset CLIP2COPY_NO_APPLY
"$CLIP" config set location "$PROBE/custom" >/dev/null
macos="$(canon "$("$CLIP" config get macos-location)")"
[[ "$macos" == "$(canon "$PROBE/custom")" ]] && pass "apply_sticks" || fail "apply_sticks" "macos=$macos"

python3 - <<'PY'
from pathlib import Path
import struct, zlib
def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
raw = b'\x00' + b'\x00\x00\x00'
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
Path('/tmp/c2c-regress.png').write_bytes(png)
PY
"$CLIP" /tmp/c2c-regress.png >/dev/null && pass "png_copy" || fail "png_copy" "rc=$?"

if command -v ffmpeg >/dev/null; then
  ffmpeg -y -f lavfi -i color=c=black:s=80x60:d=0.2 -c:v libx264 -pix_fmt yuv420p -t 0.2 "$PROBE/t.mov" >/dev/null 2>&1
  "$CLIP" "$PROBE/t.mov" >/dev/null && pass "mov_copy" || fail "mov_copy" "rc=$?"
else
  pass "mov_copy_skipped_no_ffmpeg"
fi

# U+202F + empty-prefix rename (bare hex.png)
python3 - <<PY
from pathlib import Path
import shutil
probe = Path("$PROBE")
nbsp = "\u202f"
real = probe / "watch" / f"Screenshot 2026-08-30 at 4.36.00{nbsp}PM.png"
shutil.copy2("/tmp/c2c-regress.png", real)
(probe / "event.path").write_text(str(probe / "watch" / "Screenshot 2026-08-30 at 4.36.00 PM.png"))
print(real)
PY

zsh <<Z
set -e
CLIP="$CLIP"
PROBE="$PROBE"
WATCH="\$PROBE/watch"
RENAME=1
PREFIX=
RECORD_RENAME=0
RECORD_PREFIX=
RECORD_CLIPBOARD=0
eval "\$(sed -n '/^resolve_capture_path()/,/^\"\$FSWATCH\"/p' '$WATCH_SH' | sed '\$d')"
EVENT=\$(cat "\$PROBE/event.path")
resolved=\$(resolve_capture_path "\$EVENT")
[[ -f "\$resolved" ]] || { print -r -- "FAIL resolve_u202f resolved=\$resolved"; exit 1 }
print -r -- "PASS resolve_u202f"
handle_screenshot "\$resolved"
# bare hex.png (no prefix)
ls "\$PROBE/watch"/*.png >/dev/null 2>&1
n=\$(print -r -- "\$PROBE/watch"/*.png(N) | wc -l | tr -d ' ')
[[ "\$n" -ge 1 ]] && print -r -- "PASS rename_empty_prefix_png" || {
  print -r -- "FAIL rename_empty_prefix_png"
  ls -la "\$PROBE/watch"
  exit 1
}
# no ss- leftover required; ensure not stuck on Screenshot*
! ls "\$PROBE/watch"/Screenshot* >/dev/null 2>&1
Z
[[ $? -eq 0 ]] || FAIL=1

# Recording rename with empty prefix → bare hex.mov
if command -v ffmpeg >/dev/null; then
  python3 - <<PY
from pathlib import Path
import shutil
probe = Path("$PROBE")
nbsp = "\u202f"
src = probe / "t.mov"
real = probe / "watch" / f"Screen Recording 2026-08-30 at 4.36.00{nbsp}PM.mov"
shutil.copy2(src, real)
(probe / "rec.event").write_text(str(probe / "watch" / "Screen Recording 2026-08-30 at 4.36.00 PM.mov"))
PY
  zsh <<Z
set -e
PROBE="$PROBE"
WATCH="\$PROBE/watch"
RENAME=0
PREFIX=
RECORD_RENAME=1
RECORD_PREFIX=
RECORD_CLIPBOARD=0
CLIP="$CLIP"
eval "\$(sed -n '/^resolve_capture_path()/,/^\"\$FSWATCH\"/p' '$WATCH_SH' | sed '\$d')"
EVENT=\$(cat "\$PROBE/rec.event")
resolved=\$(resolve_capture_path "\$EVENT")
handle_recording "\$resolved"
ls "\$PROBE/watch"/*.mov >/dev/null 2>&1
! ls "\$PROBE/watch"/Screen* >/dev/null 2>&1
print -r -- "PASS rename_empty_prefix_mov"
Z
  [[ $? -eq 0 ]] && pass "rename_empty_prefix_mov" || fail "rename_empty_prefix_mov" "see above"
fi

CLIP2COPY_QUIET=1 "$CLIP" config set location downloads >/dev/null 2>&1 || true

# Unmatched Screenshot* must not abort the watcher shell (zsh NOMATCH).
mkdir -p "$PROBE/empty"
zsh -e <<Z
set -e
PROBE="$PROBE"
WATCH="\$PROBE/empty"
eval "\$(sed -n '/^resolve_capture_path()/,/^screenshot_like()/p' '$WATCH_SH' | sed '\$d')"
resolve_capture_path "\$WATCH/Screenshot 2026-01-01 at 1.00.00 PM.png" || true
print -r -- "PASS resolve_missing_does_not_abort"
Z
[[ $? -eq 0 ]] && pass "resolve_missing_does_not_abort" || fail "resolve_missing_does_not_abort" "zsh abort"

print -r -- "---"
if (( FAIL )); then
  print -r -- "REGRESSION FAIL"
  exit 1
fi
print -r -- "REGRESSION PASS"
exit 0
