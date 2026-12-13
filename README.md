<div align="center">
<img src="https://raw.githubusercontent.com/vdutts7/squircle/main/webp/macos-screenshot.webp" alt="logo" width="80" height="80" />
<img src="https://raw.githubusercontent.com/vdutts7/squircle/main/webp/cmd.webp" alt="logo" width="80" height="80" />

<h1 align="center">clip2copy</h1>
<p align="center"><i><b>auto-copy macOS screenshots + recordings to clipboard (+ rename)</b></i></p>
<p><kbd>brew tap vdutts7/tap && brew update && brew install vdutts7/tap/clip2copy</kbd></p>
<p align="center"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>4</kbd> / <kbd>⌘</kbd><kbd>⇧</kbd><kbd>5</kbd> → <kbd>⌘</kbd><kbd>V</kbd></p>

<p align="center">
<a href="https://github.com/vdutts7/clip2copy">
<img src="https://img.shields.io/badge/clip2copy-000000?style=for-the-badge" alt="clip2copy"/>
</a>
<a href="https://github.com/vdutts7/homebrew-tap">
<img src="https://img.shields.io/badge/Homebrew-vdutts7/tap-FBB040?style=for-the-badge&logo=homebrew&logoColor=white" alt="Homebrew"/>
</a>
</p>

</div>

---

| | macOS default | clip2copy |
|---|---|---|
| file on disk | yes | yes |
| clipboard after save | no (Sequoia breaks osascript PNG) | yes (NSImage pixels / MOV file URL) |
| rename on save | `Screenshot …` / `Screen Recording …` | optional `a1b2c3.png` / `a1b2c3.mov` (optional prefix) |
| save folder | System Settings | wizard sets `com.apple.screencapture location` (shared) |

```bash
# ⌘⇧4 → Screenshot ….png → optional rename → NSImage pasteboard → ⌘V
# ⌘⇧5 record → Screen Recording ….mov → optional a1b2c3.mov → file URL → ⌘V
# fswatch watches the shared save folder
# manual: clip2copy ./shot.webp | cl2cp ./shot.jpg | cat img | clip2copy -
```

## Issue

- macOS writes captures to disk

- clipboard is a separate step

- post-Sequoia PNG paste paths commonly fail

- multiple failure modes without `clip2copy`:

  - ❌ `osascript` PNG clipboard broken on Sequoia 15+:
    - `NSPasteboard` via Swift is the stable path
    - docs: https://developer.apple.com/documentation/AppKit/NSPasteboard

  - ❌ built-in capture-to-clipboard skips the file:
    - `⌘⌃⇧4` / toolbar Save to Clipboard = clipboard only, not disk + paste

  - ❌ watcher pointed at wrong folder:
    - macOS save location + fswatch path must match

  - ❌ recordings land with the long default name:
    - location is shared; `com.apple.screencapture name` rewrites both prefixes to one string
    - clip2copy renames `Screen Recording*.mov` to `a1b2c3.mov` after settle (optional prefix)

  - ❌ pasting a recording as raw bytes / PNG UTI:
    - MOV goes on the pasteboard as a file URL (`NSURL`), not image bytes

## Setup

```bash
brew tap vdutts7/tap
brew update
brew install vdutts7/tap/clip2copy
clip2copy setup
brew services start clip2copy
```

`clip2copy setup` writes `~/.config/clip2copy/config.json`:

- save location (`~/.clip2copy` default / Desktop / Downloads / custom)

- optional screenshot rename + prefix

- optional recording rename (same prefix rules as screenshots) + file-URL clipboard

- optional drop-shadow

Upgrade (existing install):

```bash
brew update && brew upgrade vdutts7/tap/clip2copy
# v1.4.1+ post_install restarts the service when the LaunchAgent already exists
# wizard does not re-run; missing record-* keys default to on / none / on
```

## Usage

```bash
# ⌘⇧4 then ⌘V — watcher copies PNG; optional rename to a1b2c3.png
# ⌘⇧5 record then stop — watcher settles MOV; optional a1b2c3.mov + file-URL copy

clip2copy ~/Downloads/a1b2c3.png
clip2copy ./evidence.webp          # any NSImage-decodable still → pixels
cl2cp ./evidence.webp              # short alias (clip2copy)
cat ./evidence.webp | clip2copy -  # stdin → pixels
clip2copy ~/Downloads/a1b2c3.mov
clip2copy status
brew services list | rg clip2copy
tail -f "$(brew --prefix)/var/log/clip2copy.log"
```

## Config

`~/.config/clip2copy/config.json`

| key | cli | default | notes |
|---|---|---|---|
| location | `config set location …` | user / `~/.clip2copy` | SSOT dest; strays in Desktop/Downloads are moved here |
| rename | `config set rename on\|off` | on | off keeps macOS screenshot name |
| renamePrefix | `config set prefix …` | none | Enter → `a1b2c3.png`; `ss` → `ss-a1b2c3.png` |
| recordRename | `config set record-rename on\|off` | on | off keeps `Screen Recording ….mov` |
| recordPrefix | `config set record-prefix …` | none | same as prefix; `sr` → `sr-a1b2c3.mov` |
| recordClipboard | `config set record-clipboard on\|off` | on | file URL on pasteboard |
| disableShadow | `config set shadow on\|off` | on | `com.apple.screencapture disable-shadow` |

```bash
clip2copy config show
clip2copy config set location ~/Pictures/Caps
clip2copy config set prefix cap
clip2copy config set record-prefix sr
clip2copy config set record-clipboard on
clip2copy config validate location ~/Pictures/Caps
brew services restart clip2copy
```

## Gotchas

| problem | fix | stability | why |
|---|---|---|---|
| tap shows old formula | `brew update` before install/upgrade | stable | Homebrew caches tap refs |
| upgrade still old watcher | `brew services restart clip2copy` | stable | launchd keeps prior process; v1.4.1+ `post_install` restarts when plist exists |
| config change ignored | `brew services restart clip2copy` | stable | launchd loads watcher at start |
| paste empty after shot | `brew services list` → must be `started` | stable | watcher not running |
| recording still long name | `record-rename on` + restart service | stable | PNG rename keys do not cover MOV |
| MOV paste odd in some apps | expect file/attachment paste, not inline video | stable | file URL, not PNG bytes |
| both types share one folder | intentional; one `location` key | stable | macOS screencapture location is shared |
| do not set `screencapture name` | use clip2copy prefixes instead | stable | one defaults name rewrites shot + recording prefixes |

## Tools Used

<img src="https://img.shields.io/badge/Swift-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift"/>

<img src="https://img.shields.io/badge/fswatch-000000?style=for-the-badge" alt="fswatch"/>

<img src="https://img.shields.io/badge/NSPasteboard-000000?style=for-the-badge" alt="NSPasteboard"/>

## Contact

<a href="https://vd7.io">
<img src="https://res.cloudinary.com/ddyc1es5v/image/upload/v1773910810/readme-badges/readme-badge-vd7.png" alt="vd7.io" height="40" />
</a>
&nbsp;
<a href="https://x.com/vdutts7">
<img src="https://res.cloudinary.com/ddyc1es5v/image/upload/v1773910817/readme-badges/readme-badge-x.png" alt="/vdutts7" height="40" />
</a>
