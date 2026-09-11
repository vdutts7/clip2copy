#!/usr/bin/env zsh
# clip2copy-watch — fswatch loop: screenshots (PNG) + screen recordings (MOV)
# unmatched globs must not abort the launchd loop
setopt nonomatch

FSWATCH="${CLIP2COPY_FSWATCH:-$(command -v fswatch 2>/dev/null)}"
CLIP="${CLIP2COPY_BIN:-$(command -v clip2copy 2>/dev/null)}"

# launchd has no PATH — fall back to common Homebrew locations
if [[ -z "$FSWATCH" || ! -x "$FSWATCH" ]]; then
  for _p in /opt/homebrew/bin/fswatch /usr/local/bin/fswatch; do
    [[ -x "$_p" ]] && FSWATCH="$_p" && break
  done
fi
if [[ -z "$CLIP" || ! -x "$CLIP" ]]; then
  for _p in /opt/homebrew/bin/clip2copy /usr/local/bin/clip2copy; do
    [[ -x "$_p" ]] && CLIP="$_p" && break
  done
fi

[[ -x "$FSWATCH" ]] || { print -u2 "clip2copy-watch: fswatch not found"; exit 1 }
[[ -x "$CLIP" ]] || { print -u2 "clip2copy-watch: clip2copy not found"; exit 1 }

CONFIG_PATH="$("$CLIP" config get config-path 2>/dev/null || true)"
if [[ -f "$CONFIG_PATH" ]]; then
  WATCH="$("$CLIP" config get location 2>/dev/null || true)"
else
  WATCH="$("$CLIP" config get macos-location 2>/dev/null || true)"
fi
RENAME="$("$CLIP" config get rename 2>/dev/null || true)"
PREFIX="$("$CLIP" config get prefix 2>/dev/null || true)"
RECORD_RENAME="$("$CLIP" config get record-rename 2>/dev/null || true)"
RECORD_PREFIX="$("$CLIP" config get record-prefix 2>/dev/null || true)"
RECORD_CLIPBOARD="$("$CLIP" config get record-clipboard 2>/dev/null || true)"
WATCH="${WATCH:-$HOME/Desktop}"
RENAME="${RENAME:-1}"
RECORD_RENAME="${RECORD_RENAME:-1}"
RECORD_CLIPBOARD="${RECORD_CLIPBOARD:-1}"
# PREFIX / RECORD_PREFIX empty = bare hex (same rules)

[[ -d "$WATCH" ]] || { print -u2 "clip2copy-watch: watch dir missing: $WATCH"; exit 1 }
print -u2 "clip2copy-watch: watching $WATCH rename=$RENAME prefix=${PREFIX:-none} record-rename=$RECORD_RENAME record-prefix=${RECORD_PREFIX:-none} record-clipboard=$RECORD_CLIPBOARD"

# fswatch often emits regular space; macOS screenshot/recording names use U+202F before AM/PM
resolve_capture_path() {
  local f="$1"
  [[ -f "$f" ]] && { print -r -- "$f"; return 0 }

  local alt="$f"
  alt="${alt// PM/$'\u202f'PM}"
  alt="${alt// AM/$'\u202f'AM}"
  [[ -f "$alt" ]] && { print -r -- "$alt"; return 0 }

  # Reverse: event had U+202F, disk has regular space (rare)
  alt="$f"
  alt="${alt//$'\u202f'PM/ PM}"
  alt="${alt//$'\u202f'AM/ AM}"
  [[ -f "$alt" ]] && { print -r -- "$alt"; return 0 }

  # Last resort: newest matching Screenshot*/Screen Recording* in same dir
  local dir base stem
  dir="${f:h}"
  base="${f:t}"
  if [[ "$base" == Screenshot* || "$base" == "Screen Shot"* ]]; then
    stem="Screenshot"
  elif [[ "$base" == "Screen Recording"* ]]; then
    stem="Screen Recording"
  else
    return 1
  fi
  local cand
  cand="$(/usr/bin/find "$dir" -maxdepth 1 -name "${stem}*.${base:e}" -type f -print 2>/dev/null | /usr/bin/xargs -n 200 /bin/ls -t 2>/dev/null | head -1)"
  [[ -n "$cand" && -f "$cand" ]] && { print -r -- "$cand"; return 0 }

  return 1
}

screenshot_like() {
  local base="$(basename "$1")"
  [[ "$base" == *.png ]] || return 1
  [[ "$base" == Screenshot* || "$base" == "Screen Shot"* ]] || return 1
  [[ "$base" == .* ]] && return 1
  return 0
}

recording_like() {
  local base="$(basename "$1")"
  [[ "$base" == *.mov || "$base" == *.MOV ]] || return 1
  [[ "$base" == "Screen Recording"* ]] || return 1
  [[ "$base" == .* ]] && return 1
  return 0
}

# Wait until size is stable. Recordings grow for seconds; require longer dwell.
settle_file() {
  local f="$1"
  local dwell="${2:-0.1}"
  local stable_needed="${3:-2}"
  local prev=-1 cur=0 stable=0
  local waits=0
  local max_waits=600  # 600 * dwell; ~150s at 0.25s
  while (( stable < stable_needed )); do
    [[ -f "$f" ]] || return 1
    prev=$cur
    sleep "$dwell"
    cur=$(/usr/bin/stat -f%z "$f" 2>/dev/null || print -r -- 0)
    [[ -n "$cur" ]] || cur=0
    if [[ "$prev" == "$cur" && "$cur" != "0" ]]; then
      (( stable++ ))
    else
      stable=0
    fi
    (( waits++ ))
    (( waits >= max_waits )) && return 1
  done
  return 0
}

unique_name() {
  local dir="$1" prefix="$2" ext="$3"
  local hex newf
  while true; do
    hex="$(/usr/bin/openssl rand -hex 6)"
    if [[ -n "$prefix" ]]; then
      newf="$dir/${prefix}-${hex}.${ext}"
    else
      newf="$dir/${hex}.${ext}"
    fi
    [[ -e "$newf" ]] || { print -r -- "$newf"; return 0 }
  done
}

copy_to_clipboard() {
  local target="$1"
  if "$CLIP" "$target"; then
    print -u2 "clip2copy-watch: copied $target"
    return 0
  fi
  print -u2 "clip2copy-watch: copy failed $target"
  return 1
}

handle_screenshot() {
  local f="$1"
  settle_file "$f" 0.1 2 || return 0
  # re-resolve after settle (space vs U+202F race)
  f="$(resolve_capture_path "$f")" || return 0
  [[ -f "$f" ]] || return 0

  copy_to_clipboard "$f" || return 0

  [[ "$RENAME" == "1" ]] || return 0

  local dir="${f:h}" newf
  newf="$(unique_name "$dir" "$PREFIX" "png")"
  if /bin/mv -- "$f" "$newf"; then
    print -u2 "clip2copy-watch: renamed $newf"
  else
    print -u2 "clip2copy-watch: rename skipped (copied already) $f"
  fi
}

handle_recording() {
  local f="$1"
  # longer settle: recordings write for the full capture duration
  settle_file "$f" 0.25 4 || return 0
  f="$(resolve_capture_path "$f")" || return 0
  [[ -f "$f" ]] || return 0

  if [[ "$RECORD_CLIPBOARD" == "1" ]]; then
    copy_to_clipboard "$f" || true
  fi

  [[ "$RECORD_RENAME" == "1" ]] || return 0

  local dir="${f:h}" newf
  newf="$(unique_name "$dir" "$RECORD_PREFIX" "mov")"
  if /bin/mv -- "$f" "$newf"; then
    print -u2 "clip2copy-watch: renamed $newf"
  else
    print -u2 "clip2copy-watch: rename skipped $f"
  fi
}

"$FSWATCH" "$WATCH" | while read -r f; do
  if screenshot_like "$f"; then
    f="$(resolve_capture_path "$f")" || continue
    handle_screenshot "$f"
  elif recording_like "$f"; then
    f="$(resolve_capture_path "$f")" || continue
    handle_recording "$f"
  fi
done
