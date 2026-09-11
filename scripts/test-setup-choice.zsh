#!/usr/bin/env zsh
# Choice prompt is fail-closed: only 1, 2, or 3. Anything else re-asks.
# A pasted path at Choice must not silently become Downloads.
set -euo pipefail

ROOT="${0:A:h:h}"
CLIP="${CLIP2COPY_BIN:-$ROOT/bin/clip2copy}"
[[ -x "$CLIP" ]] || { print -u2 "run: make build-fast"; exit 1 }

canon() { python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }

CFG="${HOME}/.config/clip2copy/config.json"
BAK="$(mktemp)"
PREV_LOC=""
[[ -f "$CFG" ]] && cp "$CFG" "$BAK" && PREV_LOC="$("$CLIP" config get location 2>/dev/null || true)"

PROBE="$(python3 -c 'import tempfile; print(tempfile.mkdtemp(prefix="c2c-choice-"))')"

restore() {
  if [[ -s "$BAK" ]]; then
    mkdir -p "${CFG:h}"
    cp "$BAK" "$CFG"
  fi
  if [[ -n "$PREV_LOC" ]]; then
    CLIP2COPY_QUIET=1 "$CLIP" config set location "$PREV_LOC" >/dev/null 2>&1 || true
  fi
  trash -- "$PROBE" "$BAK" 2>/dev/null || true
}
trap restore EXIT

OUT="$(
  printf '%s\n' \
    "$PROBE/not-a-choice" \
    '4' \
    'foo' \
    '3' \
    "$PROBE/shots" \
    'n' \
    'y' \
    'n' \
    'n' \
  | "$CLIP" setup 2>&1
)" || {
  print -u2 "$OUT"
  print -u2 "FAIL setup_choice_exit"
  exit 1
}

rejects="$(print -r -- "$OUT" | grep -c 'Type 1, 2, or 3' || true)"
[[ "$rejects" -ge 3 ]] || {
  print -u2 "FAIL setup_choice_rejects count=$rejects"
  print -u2 "$OUT"
  exit 1
}
print -r -- "PASS setup_choice_rejects"

saved="$(canon "$("$CLIP" config get location)")"
want="$(canon "$PROBE/shots")"
[[ "$saved" == "$want" ]] || {
  print -u2 "FAIL setup_choice_custom got=$saved want=$want"
  print -u2 "$OUT"
  exit 1
}
print -r -- "PASS setup_choice_custom"

if print -r -- "$OUT" | grep -q 'Save location : .*/Downloads'; then
  print -u2 "FAIL setup_choice_silent_downloads"
  print -u2 "$OUT"
  exit 1
fi
print -r -- "PASS setup_choice_not_downloads"

print -r -- "SETUP CHOICE PASS"
