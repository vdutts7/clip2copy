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

canonical() {
  /usr/bin/python3 -c 'import os,sys; print(os.path.realpath(os.path.expanduser(sys.argv[1])))' "$1" 2>/dev/null || print -r -- "$1"
}

CONFIG_PATH="$("$CLIP" config get config-path 2>/dev/null || print -r -- "$HOME/.config/clip2copy/config.json")"
DEFAULT="$HOME/.clip2copy"
# SSOT = config.json only. Missing → seed default. Never watch macos-location.
if [[ ! -f "$CONFIG_PATH" ]]; then
  /bin/mkdir -p "$DEFAULT" || { print -u2 "clip2copy-watch: cannot mkdir $DEFAULT"; exit 1 }
  CLIP2COPY_QUIET=1 CLIP2COPY_NO_APPLY=1 "$CLIP" config set location "$DEFAULT" >/dev/null 2>&1 || true
fi
WATCH="$("$CLIP" config get location 2>/dev/null || true)"
WATCH="${WATCH:-$DEFAULT}"
RENAME="$("$CLIP" config get rename 2>/dev/null || true)"
PREFIX="$("$CLIP" config get prefix 2>/dev/null || true)"
RECORD_RENAME="$("$CLIP" config get record-rename 2>/dev/null || true)"
RECORD_PREFIX="$("$CLIP" config get record-prefix 2>/dev/null || true)"
RECORD_CLIPBOARD="$("$CLIP" config get record-clipboard 2>/dev/null || true)"
MACOS_LOC="$("$CLIP" config get macos-location 2>/dev/null || true)"
RENAME="${RENAME:-1}"
RECORD_RENAME="${RECORD_RENAME:-1}"
RECORD_CLIPBOARD="${RECORD_CLIPBOARD:-1}"
# PREFIX / RECORD_PREFIX empty = bare hex (same rules)

/bin/mkdir -p "$WATCH" || { print -u2 "clip2copy-watch: cannot mkdir $WATCH"; exit 1 }
# config → macOS. Strays still scooped from Desktop/Downloads if UI drifts.
/usr/bin/defaults write com.apple.screencapture location -string "$WATCH"
/usr/bin/defaults write com.apple.screencapture location-last -string "$WATCH"

typeset -a SCAN_DIRS
SCAN_DIRS=("$WATCH")
add_scan_dir() {
  local d="$1"
  [[ -n "$d" ]] || return 0
  local c x
  c="$(canonical "$d")"
  for x in "${SCAN_DIRS[@]}"; do
    [[ "$(canonical "$x")" == "$c" ]] && return 0
  done
  SCAN_DIRS+=("$d")
}
add_scan_dir "$MACOS_LOC"
add_scan_dir "$HOME/Desktop"
add_scan_dir "$HOME/Downloads"
print -u2 "clip2copy-watch: dest=$WATCH scan=${(j:, :)SCAN_DIRS} rename=$RENAME prefix=${PREFIX:-none} record-rename=$RECORD_RENAME record-prefix=${RECORD_PREFIX:-none} record-clipboard=$RECORD_CLIPBOARD"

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
  cand="$(/usr/bin/find "$dir" -maxdepth 1 -name "${stem}*.${base:e}" -type f -exec /bin/ls -t {} + 2>/dev/null | head -1)"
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

# config location wins: Screenshot Options / location-last drift dump into Desktop/Downloads
relocate_into_dest() {
  local f="$1"
  local srcdir="${f:h}"
  [[ "$(canonical "$srcdir")" == "$(canonical "$WATCH")" ]] && { print -r -- "$f"; return 0 }
  /bin/mkdir -p "$WATCH" || { print -r -- "$f"; return 0 }
  local base="${f:t}"
  local target="$WATCH/$base"
  if [[ -e "$target" ]]; then
    target="$WATCH/${base:r}-reloc.${base:e}"
  fi
  if /bin/mv -- "$f" "$target"; then
    print -u2 "clip2copy-watch: moved $target"
    print -r -- "$target"
    return 0
  fi
  print -u2 "clip2copy-watch: move failed $f -> $WATCH"
  print -r -- "$f"
}

handle_screenshot() {
  local f="$1"
  settle_file "$f" 0.1 2 || return 0
  # re-resolve after settle (space vs U+202F race)
  f="$(resolve_capture_path "$f")" || return 0
  [[ -f "$f" ]] || return 0
  f="$(relocate_into_dest "$f")"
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
  f="$(relocate_into_dest "$f")"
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

# FSEvents is dead on some hosts ("Cannot start fsevents stream").
# Default fsevents_monitor then emits nothing. kqueue_monitor emits the
# watch dir path on change, not the new file. So: prefer file path when
# present; otherwise scan newest Screenshot*/Screen Recording* in $WATCH.
typeset -A _C2C_DONE

process_path() {
  local f="$1"
  f="$(resolve_capture_path "$f")" || return 0
  [[ -f "$f" ]] || return 0
  local ino
  ino="$(/usr/bin/stat -f%i "$f" 2>/dev/null || print -r -- "")"
  [[ -n "$ino" && -n "${_C2C_DONE[$ino]}" ]] && return 0
  if screenshot_like "$f"; then
    handle_screenshot "$f"
    [[ -n "$ino" ]] && _C2C_DONE[$ino]=1
  elif recording_like "$f"; then
    handle_recording "$f"
    [[ -n "$ino" ]] && _C2C_DONE[$ino]=1
  fi
}

scan_dir() {
  local dir="$1"
  local max_age="$2"
  local f now mtime age
  now="$(/bin/date +%s)"
  for f in "$dir"/Screenshot*.png(N.om[1,8]) \
           "$dir"/Screen\ Shot*.png(N.om[1,8]) \
           "$dir"/Screen\ Recording*.mov(N.om[1,8]) \
           "$dir"/Screen\ Recording*.MOV(N.om[1,8]); do
    [[ -f "$f" ]] || continue
    mtime="$(/usr/bin/stat -f%m "$f" 2>/dev/null || print -r -- 0)"
    age=$(( now - mtime ))
    (( age >= 0 && age <= max_age )) || continue
    process_path "$f"
  done
}

scan_watch_dir() {
  local dest_age="${1:-30}"
  local stray_age="${2:-$dest_age}"
  local d
  for d in "${SCAN_DIRS[@]}"; do
    if [[ "$(canonical "$d")" == "$(canonical "$WATCH")" ]]; then
      scan_dir "$d" "$dest_age"
    else
      scan_dir "$d" "$stray_age"
    fi
  done
}

MONITOR="${CLIP2COPY_FSWATCH_MONITOR:-kqueue_monitor}"
print -u2 "clip2copy-watch: monitor=$MONITOR"

# leftovers in dest + recent strays (Downloads/Desktop) if macOS drifted
scan_watch_dir 86400 45
(
  while true; do
    sleep 2
    scan_watch_dir 45 45
  done
) &

"$FSWATCH" -m "$MONITOR" "${SCAN_DIRS[@]}" | while read -r f; do
  # strip optional event flags if -x ever enabled
  f="${f%% *}"
  if [[ -f "$f" ]]; then
    process_path "$f"
  else
    scan_watch_dir 45 45
  fi
done
