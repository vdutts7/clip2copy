#!/bin/zsh
# clip2copy-setup — z7z-style TUI wizard (works from brew libexec or source tree)
set -euo pipefail

HERE="${0:A:h}"
HERE="${HERE:A}"
TTY=/dev/tty

# brew:  $PREFIX/opt/clip2copy/libexec → ../bin/clip2copy
# dev:   repo/scripts            → ../bin/clip2copy
CLIP="${CLIP2COPY_BIN:-$HERE/../bin/clip2copy}"
TUI_PY="${CLIP2COPY_TUI_PY:-$HERE/tui_render.py}"
PY="${CLIP2COPY_PYTHON:-/usr/bin/python3}"

if [[ ! -x "$CLIP" ]] && command -v clip2copy >/dev/null 2>&1; then
  _c="$(command -v clip2copy)"
  CLIP="${_c:A}"
fi

if [[ ! -x "$CLIP" ]]; then
  echo "clip2copy-setup: binary not found" >&2
  echo "  tried: ${CLIP2COPY_BIN:-$HERE/../bin/clip2copy}" >&2
  echo "  reinstall: brew reinstall clip2copy" >&2
  exit 1
fi

if [[ ! -f "$TUI_PY" ]]; then
  echo "clip2copy-setup: tui_render.py not found at $TUI_PY" >&2
  exit 1
fi

if [[ ! -x "$PY" ]]; then
  PY="$(command -v python3 2>/dev/null || true)"
fi
[[ -n "$PY" ]] || PY="/usr/bin/python3"

tui() { "$PY" "$TUI_PY" render; }

tui_error() {
  local msg="$1"
  local hint="${2:-try again or press Ctrl+C to cancel}"
  MSG="$msg" HINT="$hint" "$PY" - <<'PY' | tui
import json, os
print(json.dumps({"boxes": [{"title": "ERROR", "title_color": "red", "fields": [
    {"id": "error", "value": os.environ.get("MSG", "unknown error"), "role": "error"},
    {"id": "note", "label": "note", "value": os.environ.get("HINT", ""), "role": "note"},
]}]}))
PY
}

# Sets REPLY — prompts go to /dev/tty only (never stdout)
prompt() {
  local msg="$1" default="$2" reply=""
  if [[ -r $TTY && -w $TTY ]]; then
    printf '> %s [%s]: ' "$msg" "$default" >"$TTY"
    read -r reply <"$TTY" || true
  else
    printf '> %s [%s]: ' "$msg" "$default" >&2
    read -r reply || true
  fi
  if [[ "$reply" == '>'*': '* ]]; then
    reply="${reply##*: }"
  fi
  [[ -n "${reply// /}" ]] || reply="$default"
  REPLY="$reply"
}

prompt_yn() {
  local msg="$1" default="$2" ans
  prompt "$msg (y/n)" "$default"
  ans="$REPLY"
  [[ "$ans" == [yY]* ]] && return 0
  [[ "$ans" == [nN]* ]] && return 1
  [[ "$default" == "y" ]]
}

validate_or_error() {
  local key="$1" value="$2" err
  if err="$("$CLIP" config validate "$key" "$value" 2>&1)"; then
    return 0
  fi
  tui_error "$err"
  return 1
}

MACOS_LOC="$("$CLIP" config get macos-location 2>/dev/null || echo "$HOME/Desktop")"
VERSION="$("$CLIP" --version 2>/dev/null | awk 'NR==1{print $2}')"
CONFIG_PATH="$("$CLIP" config get config-path 2>/dev/null || echo "$HOME/.config/clip2copy/config.json")"
EXISTING_LOC="$("$CLIP" config get location 2>/dev/null || true)"
EXISTING_PREFIX="$("$CLIP" config get prefix 2>/dev/null || echo "")"
EXISTING_RECORD_PREFIX="$("$CLIP" config get record-prefix 2>/dev/null || echo "")"
# re-run setup must not stomp a saved location (Downloads-as-default bug)
if [[ -n "$EXISTING_LOC" && -z "${CLIP2COPY_RECONFIGURE:-}" ]]; then
  LOCATION="$EXISTING_LOC"
fi

export VERSION MACOS_LOC

"$PY" - <<'PY' | tui
import json, os
print(json.dumps({"boxes": [{"title": "CLIP2COPY SETUP", "title_color": "cyan", "fields": [
    {"id": "version", "label": "version", "value": os.environ.get("VERSION", "")},
    {"id": "macos", "label": "macos saves", "value": os.environ.get("MACOS_LOC", "")},
    {"id": "note", "label": "note", "value": "clip2copy overrides screenshot save location", "role": "note"},
]}]}))
PY

"$PY" - <<'PY' | tui
import json
print(json.dumps({"boxes": [{"type": "list", "title": "SAVE LOCATION", "title_color": "cyan", "items": [
    {"prefix": "1) ", "label": "~/.clip2copy", "description": "default"},
    {"prefix": "2) ", "label": "Desktop", "description": "macOS factory"},
    {"prefix": "3) ", "label": "Downloads", "description": ""},
    {"prefix": "4) ", "label": "Custom path", "description": "validated + created"},
]}]}))
PY

if [[ -z "${LOCATION:-}" ]]; then
while true; do
  prompt "Choice" "1"
  CHOICE="$REPLY"
  case "$CHOICE" in
    1|2|3|4) break ;;
    *) print -u2 "🔴 Type 1–4. A path goes after you pick 4." ;;
  esac
done
LOCATION=""
case "$CHOICE" in
  1) LOCATION="$HOME/.clip2copy" ;;
  2) LOCATION="desktop" ;;
  3) LOCATION="downloads" ;;
  4)
    while true; do
      prompt "Folder path" "${EXISTING_LOC:-$HOME/.clip2copy}"
      LOCATION="$REPLY"
      [[ "${LOCATION:l}" == "back" ]] && {
        while true; do
          prompt "Choice" "1"
          CHOICE="$REPLY"
          case "$CHOICE" in
            1) LOCATION="$HOME/.clip2copy"; break 2 ;;
            2) LOCATION="desktop"; break 2 ;;
            3) LOCATION="downloads"; break 2 ;;
            4) continue 2 ;;
            *) print -u2 "🔴 Type 1–4." ;;
          esac
        done
      }
      validate_or_error location "$LOCATION" && break
    done
    ;;
esac
fi

export CLIP2COPY_QUIET=1
export CLIP2COPY_NO_APPLY=1
while true; do
  if "$CLIP" config set location "$LOCATION"; then
    break
  fi
  tui_error "failed to save location"
  if [[ "$CHOICE" != "4" ]]; then
    unset CLIP2COPY_QUIET CLIP2COPY_NO_APPLY
    exit 1
  fi
  prompt "Folder path (retry)" "${EXISTING_LOC:-$HOME/.clip2copy}"
  LOCATION="$REPLY"
done

RENAME="off"
PREFIX="$EXISTING_PREFIX"
"$PY" - <<'PY' | tui
import json
print(json.dumps({"boxes": [{"type": "list", "title": "RENAME SCREENSHOTS", "title_color": "cyan", "items": [
    {"prefix": "● ", "label": "random.png", "description": "e.g. a1b2c3.png (optional prefix ss-…)"},
    {"prefix": "● ", "label": "keep off", "description": "macOS Screenshot name"},
]}]}))
PY
if prompt_yn "Rename screenshots" "y"; then
  RENAME="on"
  while true; do
    prompt "Screenshot prefix (Enter=none)" "$EXISTING_PREFIX"
    PREFIX="$REPLY"
    validate_or_error prefix "$PREFIX" && break
  done
fi

"$CLIP" config set rename "$RENAME"
[[ "$RENAME" == "on" ]] && "$CLIP" config set prefix "$PREFIX"

RECORD_RENAME="off"
RECORD_PREFIX="$EXISTING_RECORD_PREFIX"
"$PY" - <<'PY' | tui
import json
print(json.dumps({"boxes": [{"type": "list", "title": "RENAME RECORDINGS", "title_color": "cyan", "items": [
    {"prefix": "● ", "label": "random.mov", "description": "e.g. a1b2c3.mov (optional prefix sr-…)"},
    {"prefix": "● ", "label": "keep off", "description": "macOS Screen Recording name"},
]}]}))
PY
if prompt_yn "Rename screen recordings" "y"; then
  RECORD_RENAME="on"
  while true; do
    prompt "Recording prefix (Enter=none)" "$EXISTING_RECORD_PREFIX"
    RECORD_PREFIX="$REPLY"
    validate_or_error record-prefix "$RECORD_PREFIX" && break
  done
fi
"$CLIP" config set record-rename "$RECORD_RENAME"
[[ "$RECORD_RENAME" == "on" ]] && "$CLIP" config set record-prefix "$RECORD_PREFIX"

RECORD_CLIP="off"
if prompt_yn "Copy recordings to clipboard (file URL)" "y"; then
  RECORD_CLIP="on"
fi
"$CLIP" config set record-clipboard "$RECORD_CLIP"

"$PY" - <<'PY' | tui
import json
print(json.dumps({"boxes": [{"title": "SHADOW", "title_color": "cyan", "fields": [
    {"id": "note", "label": "note", "value": "drop window shadow on screenshots?", "role": "note"},
]}]}))
PY
prompt_yn "Drop window shadow" "y" && SHADOW="on" || SHADOW="off"
"$CLIP" config set shadow "$SHADOW"
unset CLIP2COPY_QUIET CLIP2COPY_NO_APPLY
"$CLIP" config apply >/dev/null

# start/restart watcher — setup used to only print a hint
if brew services list 2>/dev/null | grep -q 'clip2copy.*started'; then
  brew services restart clip2copy >/dev/null 2>&1 || true
else
  brew services start clip2copy >/dev/null 2>&1 || true
fi

FINAL_LOC="$("$CLIP" config get location)"
MACOS_LOC="$("$CLIP" config get macos-location)"
RENAME_L="$("$CLIP" config get rename)"
PREFIX_L="$("$CLIP" config get prefix)"
RECORD_RENAME_L="$("$CLIP" config get record-rename)"
RECORD_PREFIX_L="$("$CLIP" config get record-prefix)"
RECORD_CLIP_L="$("$CLIP" config get record-clipboard)"
SHADOW_L="$("$CLIP" config get shadow)"

export FINAL_LOC MACOS_LOC RENAME_L PREFIX_L RECORD_RENAME_L RECORD_PREFIX_L RECORD_CLIP_L SHADOW_L CONFIG_PATH

"$PY" - <<'PY' | tui
import json, os
rename_on = os.environ.get("RENAME_L") == "1"
prefix = os.environ.get("PREFIX_L", "")
rename_val = f"on ({prefix}-<hex>.png)" if rename_on and prefix else ("on (<hex>.png)" if rename_on else "off")
rec_on = os.environ.get("RECORD_RENAME_L") == "1"
rprefix = os.environ.get("RECORD_PREFIX_L", "")
rec_val = f"on ({rprefix}-<hex>.mov)" if rec_on and rprefix else ("on (<hex>.mov)" if rec_on else "off")
synced = os.path.expanduser(os.environ.get("FINAL_LOC", "")) == os.path.expanduser(os.environ.get("MACOS_LOC", ""))
fields = [
    {"id": "location", "value": os.environ.get("FINAL_LOC", "")},
    {"id": "macos", "value": os.environ.get("MACOS_LOC", "")},
    {"id": "sync", "value": "yes" if synced else "NO — clip2copy config apply"},
    {"id": "rename", "value": rename_val},
    {"id": "recordings", "value": rec_val},
    {"id": "record_clipboard", "value": "on" if os.environ.get("RECORD_CLIP_L") == "1" else "off"},
    {"id": "shadow", "value": "on" if os.environ.get("SHADOW_L") == "1" else "off"},
    {"id": "config", "value": os.environ.get("CONFIG_PATH", ""), "role": "output"},
    {"id": "status", "level": "ok" if synced else "error", "message": "clip2copy status"},
]
print(json.dumps({"boxes": [{"title": "CONFIGURED", "title_color": "green" if synced else "red", "fields": fields}]}))
PY
