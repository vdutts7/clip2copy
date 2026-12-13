# Changelog

## v1.5.4

### Fixed

- **One location store.** `~/.config/clip2copy/config.json` is the only SSOT. Default `~/.clip2copy`. Watcher no longer falls back to `macos-location`. Missing config is seeded, then applied. Pin only re-asserts config → macOS. Setup choice 1 = `~/.clip2copy` (not Downloads).

## v1.5.3

### Fixed

- **Config location is SSOT.** Watcher pins macOS there, watches Desktop/Downloads too, **moves** Screenshot*/Screen Recording* into the config dir, then copy/rename. Drift no longer leaves files in Downloads.
- **setup** does not overwrite an existing `location` (Downloads-as-default). `CLIP2COPY_RECONFIGURE=1` to pick again.

## v1.5.2

### Fixed

- **Pasteable PNG.** `writeObjects([NSImage])` only advertised TIFF; Slack/Notes/etc. dropped paste. Stills now write `public.png` (+ TIFF). PNG files keep original bytes.
- **Watcher missed Downloads captures.** kqueue often emits the dir, not the file, and never scanned on start. Startup backfill + 2s poll.

## v1.5.1

### Changed

- **Short alias.** `c2c` retired (too vague). Symlink is `cl2cp` (clip2copy).

## v1.5.0

### Added

- **Pastable pixels for any NSImage-decodable still.** `clip2copy <path>` loads via `NSImage` → pasteboard (webp/jpeg/heic/png/…). No ext allowlist. No temp convert files.
- **Stdin.** `clip2copy -` / pipe image bytes → same pixel path.
- **Short alias.** `c2c` symlink (brew formula + `make install`) — retired in 1.5.1 → `cl2cp`.

### Changed

- Stills no longer write raw bytes as `NSPasteboardTypePNG` first; pixels via `writeObjects([NSImage])`.
- Movies stay file-URL (`mov`/`mp4`/`m4v`).

### Fixed

- Pin `com.apple.screencapture location-last` with location (Screenshot Options / reboot drift).
- Watcher: mkdir watch dir; re-pin location(+last); kqueue monitor + scan fallback when FSEvents is dead.

## v1.4.5

### Fixed

- **Setup copy.** Dropped the extra optional-prefix line (the prefix prompt already covers it). No-path examples use `e.g.` like the yes path. y/n hints are lowercase.

## v1.4.4

### Fixed

- **Setup choice is fail-closed.** Only `1`, `2`, or `3`. Anything else (including a pasted path) reprints the error and asks again. Does not exit. Does not silently pick Downloads.
- **Watcher glob.** Unmatched `Screenshot*` no longer aborts the launchd loop, so a miss cannot leave later captures unrenamed.
- **Regression suite.** `make test` covers path expand, apply, rename, choice fail-closed (`scripts/test-setup-choice.zsh`), and unmatched-glob abort.

## v1.4.3

### Fixed

- **Symmetric prefixes.** Screenshot and recording prefixes share the same rules: default none → `a1b2c3.png` / `a1b2c3.mov`; optional `ss` / `sr` → prefixed. Wizard prompts match. Empty `record-prefix` is no longer forced to `sr`.

## v1.4.2

### Fixed

- **Custom path expand.** Relative paths resolve under `$HOME` (not CWD); strip typed/Finder quotes; create failures surface a clear error.
- **Location apply.** `defaults write` exit checked; `cfprefsd` + `SystemUIServer` reload; verify sticky path or fail setup.
- **Setup starts watcher.** No more “remember to restart” only — `brew services start|restart` after apply.
- **U+202F rename.** Re-resolve path after settle; newest-match fallback when space forms disagree.
- **Regression suite.** `make test` / `scripts/test-regression.zsh` covers path expand, apply stickiness, png/mov copy, U+202F rename.

## v1.4.1

### Fixed

- **Upgrade leaves old watcher running.** Formula `post_install` restarts `clip2copy` when the LaunchAgent plist already exists (fresh install skips). Caveats split fresh vs upgrade; wizard still not auto-run.

## v1.4.0

### Added

- **Screen recordings.** Watcher matches `Screen Recording*.mov`, settles until size is stable, optionally renames to `sr-<hex>.mov` (configurable `record-prefix`), optionally copies to clipboard as a **file URL** (`NSPasteboard.writeObjects([NSURL])`).
- **Config keys:** `record-rename`, `record-prefix` (default `sr`), `record-clipboard`.
- **Setup / TUI** prompts for recording rename + clipboard.

### Notes

- PNG path unchanged (raw PNG / `NSImage` fallback).
- Do not set `com.apple.screencapture name` — macOS applies one prefix to both shots and recordings.
- Save location remains shared (`com.apple.screencapture location`).

## v1.3.4

### Fixed

- **Clipboard skipped when rename failed.** Watcher called `mv` before `clip2copy`. On MDM-managed Macs, `mv` in `~/Downloads` often returns `Operation not permitted`; watcher logged `rename failed` and never copied to clipboard. Now copies first, renames after (optional).
- **Pasteboard write reliability.** `clip2copy` writes raw PNG data to `NSPasteboard` first, with `NSImage` fallback. Clearer stderr on read/decode/pasteboard failures.

### Workaround (MDM / TCC)

- If `brew services` still cannot read or write from protected folders, set location to an unprotected path (e.g. `~/clip2copy-shots`), `clip2copy config set rename off`, `clip2copy config apply`, then `brew services restart clip2copy`.

## v1.3.3

### Fixed

- **Screenshot path U+202F.** macOS uses a narrow no-break space before `AM`/`PM` in screenshot filenames; `fswatch` often emits a regular space. `mv` failed with `No such file or directory` and clipboard never updated. Watcher resolves the correct path before copy/rename.
- **Pre-setup watch dir.** Fresh install without `clip2copy setup` watched `~/Downloads` while macOS default save location is `~/Desktop`. Watcher now uses macOS save location when no config exists.

## v1.3.2

### Fixed

- **launchd PATH.** `fswatch not found` under `brew services`; formula bakes Homebrew paths into the watch script at install time.
