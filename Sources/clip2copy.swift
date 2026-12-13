import Cocoa
import Foundation

/// clip2copy - auto-copy macOS screenshots to clipboard
/// Author: vdutts7 (https://vd7.io)
/// Source: https://github.com/vdutts7/clip2copy
/// License: MIT

let VERSION = "1.5.4"
let AUTHOR = "vdutts7"
let HOMEPAGE = "https://vd7.io"
let REPO = "https://github.com/vdutts7/clip2copy"

struct Clip2CopyConfig: Codable {
    var location: String
    var rename: Bool
    var renamePrefix: String
    var disableShadow: Bool
    var recordRename: Bool
    var recordPrefix: String
    var recordClipboard: Bool

    init(
        location: String,
        rename: Bool,
        renamePrefix: String = "",
        disableShadow: Bool,
        recordRename: Bool = true,
        recordPrefix: String = "",
        recordClipboard: Bool = true
    ) {
        self.location = location
        self.rename = rename
        self.renamePrefix = renamePrefix
        self.disableShadow = disableShadow
        self.recordRename = recordRename
        self.recordPrefix = recordPrefix
        self.recordClipboard = recordClipboard
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        location = try c.decode(String.self, forKey: .location)
        rename = try c.decode(Bool.self, forKey: .rename)
        renamePrefix = try c.decodeIfPresent(String.self, forKey: .renamePrefix) ?? ""
        disableShadow = try c.decode(Bool.self, forKey: .disableShadow)
        recordRename = try c.decodeIfPresent(Bool.self, forKey: .recordRename) ?? true
        recordPrefix = try c.decodeIfPresent(String.self, forKey: .recordPrefix) ?? ""
        recordClipboard = try c.decodeIfPresent(Bool.self, forKey: .recordClipboard) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(location, forKey: .location)
        try c.encode(rename, forKey: .rename)
        try c.encode(renamePrefix, forKey: .renamePrefix)
        try c.encode(disableShadow, forKey: .disableShadow)
        try c.encode(recordRename, forKey: .recordRename)
        try c.encode(recordPrefix, forKey: .recordPrefix)
        try c.encode(recordClipboard, forKey: .recordClipboard)
    }

    enum CodingKeys: String, CodingKey {
        case location, rename, renamePrefix, disableShadow
        case recordRename, recordPrefix, recordClipboard
    }

    static func defaultLocation() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".clip2copy").path
    }

    static func configDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/clip2copy", isDirectory: true)
    }

    static func configURL() -> URL {
        configDir().appendingPathComponent("config.json")
    }

    static func load() -> Clip2CopyConfig? {
        let url = configURL()
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Clip2CopyConfig.self, from: data)
    }

    static func loadOrDefault() -> Clip2CopyConfig {
        load() ?? Clip2CopyConfig(
            location: defaultLocation(),
            rename: true,
            renamePrefix: "",
            disableShadow: true,
            recordRename: true,
            recordPrefix: "",
            recordClipboard: true
        )
    }

    func save() throws {
        let dir = Self.configDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: Self.configURL(), options: .atomic)
    }
}

enum Shell {
    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (process.terminationStatus, output)
        } catch {
            return (127, error.localizedDescription)
        }
    }
}

enum ScreenshotSettings {
    /// macOS default when `com.apple.screencapture location` is unset.
    static let systemDefaultPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop").path
    }()

    static func effectiveLocation() -> String {
        let result = Shell.run("/usr/bin/defaults", ["read", "com.apple.screencapture", "location"])
        guard result.status == 0, !result.output.isEmpty else { return systemDefaultPath }
        return expandPath(result.output)
    }

    static func disableShadowEnabled() -> Bool? {
        let result = Shell.run("/usr/bin/defaults", ["read", "com.apple.screencapture", "disable-shadow"])
        guard result.status == 0 else { return nil }
        return result.output == "1"
    }

    static func apply(config: Clip2CopyConfig) throws {
        let location = try validateLocation(config.location, createIfMissing: true)
        let writeLoc = Shell.run("/usr/bin/defaults", ["write", "com.apple.screencapture", "location", location])
        guard writeLoc.status == 0 else {
            throw ConfigError.invalidValue("defaults write location failed: \(writeLoc.output)")
        }
        // Screenshot UI remembers Save-to separately; pin both or reboots/Options drift to Downloads
        let writeLast = Shell.run("/usr/bin/defaults", ["write", "com.apple.screencapture", "location-last", location])
        guard writeLast.status == 0 else {
            throw ConfigError.invalidValue("defaults write location-last failed: \(writeLast.output)")
        }
        let writeShadow = Shell.run("/usr/bin/defaults", [
            "write", "com.apple.screencapture", "disable-shadow",
            "-bool", config.disableShadow ? "true" : "false",
        ])
        guard writeShadow.status == 0 else {
            throw ConfigError.invalidValue("defaults write disable-shadow failed: \(writeShadow.output)")
        }
        // Force preference daemons to reload (SystemUIServer alone is flaky on Sequoia+)
        _ = Shell.run("/usr/bin/killall", ["-u", NSUserName(), "cfprefsd"])
        _ = Shell.run("/usr/bin/killall", ["SystemUIServer"])
        // Verify sticky write
        let got = expandPath(effectiveLocation())
        let want = expandPath(location)
        guard got == want else {
            throw ConfigError.invalidValue(
                "macOS still saves to '\(got)' after apply (wanted '\(want)'). Run: clip2copy config apply"
            )
        }
    }
}

enum ConfigError: Error, CustomStringConvertible {
    case notADirectory(String)
    case notWritable(String)
    case invalidKey(String)
    case invalidValue(String)
    case missingArgument(String)

    var description: String {
        switch self {
        case .notADirectory(let path): return "Not a directory: \(path)"
        case .notWritable(let path): return "Directory is not writable: \(path)"
        case .invalidKey(let key): return "Unknown config key: \(key)"
        case .invalidValue(let msg): return msg
        case .missingArgument(let msg): return msg
        }
    }
}

func expandPath(_ path: String) -> String {
    var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    // Finder paste / typed quotes: "~/foo" or '~/foo'
    if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2)
        || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2) {
        trimmed = String(trimmed.dropFirst().dropLast())
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if trimmed.isEmpty { return "" }

    let home = FileManager.default.homeDirectoryForCurrentUser.path

    if trimmed == "~" {
        return home
    }
    if trimmed.hasPrefix("~/") {
        return (home as NSString).appendingPathComponent(String(trimmed.dropFirst(2)))
    }
    if trimmed == "desktop" || trimmed == "Desktop" {
        return (home as NSString).appendingPathComponent("Desktop")
    }
    if trimmed == "downloads" || trimmed == "Downloads" {
        return (home as NSString).appendingPathComponent("Downloads")
    }
    // Absolute paths stay absolute
    if trimmed.hasPrefix("/") {
        return (trimmed as NSString).standardizingPath
    }
    // Relative path (e.g. Pictures/Caps) → under $HOME, never CWD
    return ((home as NSString).appendingPathComponent(trimmed) as NSString).standardizingPath
}

func validatePrefix(_ input: String) throws -> String {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "" }
    guard trimmed.count <= 32 else {
        throw ConfigError.invalidValue("Prefix too long (max 32 chars)")
    }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
    guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
        throw ConfigError.invalidValue("Invalid prefix '\(trimmed)': use letters, numbers, _ - only")
    }
    return trimmed
}

func renameExample(_ prefix: String, ext: String = "png") -> String {
    prefix.isEmpty ? "a1b2c3.\(ext)" : "\(prefix)-a1b2c3.\(ext)"
}

func recordRenameExample(_ prefix: String) -> String {
    renameExample(prefix, ext: "mov")
}

func prefixDisplay(_ prefix: String) -> String {
    prefix.isEmpty ? "(none)" : prefix
}

func validateLocation(_ input: String, createIfMissing: Bool = true) throws -> String {
    let path = expandPath(input)
    guard !path.isEmpty else {
        throw ConfigError.invalidValue("Path cannot be empty")
    }
    // Reject leftover quote garbage
    if path.contains("\"") || path.contains("'") {
        throw ConfigError.invalidValue("Invalid path '\(input)': strip quotes")
    }

    let fm = FileManager.default
    var isDir: ObjCBool = false

    if fm.fileExists(atPath: path, isDirectory: &isDir) {
        guard isDir.boolValue else {
            throw ConfigError.notADirectory(path)
        }
    } else if createIfMissing {
        let parent = (path as NSString).deletingLastPathComponent
        if !parent.isEmpty && parent != "/" && !fm.fileExists(atPath: parent) {
            _ = try validateLocation(parent, createIfMissing: true)
        }
        do {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            throw ConfigError.invalidValue(
                "Cannot create '\(path)': \(error.localizedDescription). Pick a writable folder (Desktop/Downloads) or create the parent in Finder first."
            )
        }
    } else {
        throw ConfigError.invalidValue("Directory does not exist: \(path)")
    }

    let probe = (path as NSString).appendingPathComponent(".clip2copy-write-test")
    guard fm.createFile(atPath: probe, contents: Data(), attributes: nil) else {
        throw ConfigError.notWritable(path)
    }
    try? fm.removeItem(atPath: probe)
    return path
}

func printUsage() {
    print("""
    clip2copy - auto-copy macOS screenshots + screen recordings

    Usage:
      clip2copy <path-to.image|.mov|->     Image → pasteable pixels (NSImage); MOV → file URL; - → stdin bytes
      clip2copy setup                      Interactive setup wizard
      clip2copy config show                Show saved + system settings
      clip2copy config get <key>           Print one value (for scripts)
      clip2copy config set <key> <value>   Update one setting
      clip2copy config validate <key> <value>  Validate without saving
      clip2copy config apply               Re-apply macOS screenshot location
      clip2copy status                     Check config + service hints
      clip2copy --version
      clip2copy --help

    Config keys:
      location       desktop | downloads | /any/path
      rename         on | off
      prefix         optional; Enter/none → a1b2c3.png; ss → ss-a1b2c3.png
      shadow         on | off   (drop shadow on screenshots)
      record-rename  on | off   (Screen Recording → short name)
      record-prefix  same rules as prefix; Enter/none → a1b2c3.mov; sr → sr-a1b2c3.mov
      record-clipboard on | off (file-URL paste after recording saves)

    Notes:
      setup/config apply override macOS screenshot save location via
      com.apple.screencapture — same as System Settings > Screenshots.
      That location is shared with screen recordings.
      clip2copy default location: ~/.clip2copy (config.json SSOT)
      Do not set com.apple.screencapture name — it rewrites both prefixes.

    Author: \(AUTHOR) (\(HOMEPAGE))
    Source: \(REPO)
    """)
}

func resolveLocationInput(_ input: String) throws -> String {
    try validateLocation(input, createIfMissing: true)
}

func renameLabel(_ config: Clip2CopyConfig) -> String {
    if config.rename {
        return "on (e.g. \(renameExample(config.renamePrefix)))"
    }
    return "off (keep macOS Screenshot….png)"
}

func recordRenameLabel(_ config: Clip2CopyConfig) -> String {
    if config.recordRename {
        return "on (e.g. \(recordRenameExample(config.recordPrefix)))"
    }
    return "off (keep macOS Screen Recording….mov)"
}

func cmdConfigValidate(_ key: String, _ value: String) throws {
    switch key {
    case "location":
        _ = try validateLocation(value, createIfMissing: true)
    case "prefix", "record-prefix":
        _ = try validatePrefix(value)
    case "rename", "shadow", "record-rename", "record-clipboard":
        _ = try parseBool(value)
    default:
        throw ConfigError.invalidKey(key)
    }
}

func promptPrefix(kind: String, ext: String, default defaultValue: String) -> String {
    let hint = defaultValue.isEmpty ? "none" : defaultValue
    print("\(kind) prefix (e.g. ss → ss-a1b2c3.\(ext); Enter=none) [\(hint)]: ", terminator: "")
    fflush(stdout)
    guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        return defaultValue
    }
    // Enter → none (empty), same for shots and recordings
    return line
}

func prompt(_ message: String, default defaultValue: String) -> String {
    print("\(message) [\(defaultValue)]: ", terminator: "")
    fflush(stdout)
    guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !line.isEmpty else { return defaultValue }
    return line
}

func promptYesNo(_ message: String, default defaultYes: Bool) -> Bool {
    let answer = prompt("\(message) (y/n)", default: defaultYes ? "y" : "n")
        .lowercased()
    if answer == "y" || answer == "yes" { return true }
    if answer == "n" || answer == "no" { return false }
    return defaultYes
}

func isQuiet() -> Bool {
    ProcessInfo.processInfo.environment["CLIP2COPY_QUIET"] == "1"
}

func isNoApply() -> Bool {
    ProcessInfo.processInfo.environment["CLIP2COPY_NO_APPLY"] == "1"
}

func ensureWatcherRunning() {
    let list = Shell.run("/bin/zsh", ["-lc", "brew services list 2>/dev/null | grep clip2copy || true"])
    let line = list.output
    if line.contains("started") {
        let restart = Shell.run("/bin/zsh", ["-lc", "brew services restart clip2copy 2>&1"])
        if restart.status == 0 {
            print("🟢 watcher restarted")
        } else {
            print("🔴 watcher restart failed: \(restart.output)")
            print("   run: brew services restart clip2copy")
        }
        return
    }
    let start = Shell.run("/bin/zsh", ["-lc", "brew services start clip2copy 2>&1"])
    if start.status == 0 || start.output.lowercased().contains("successfully") {
        print("🟢 watcher started")
    } else {
        print("🔴 watcher not started: \(start.output)")
        print("   run: brew services start clip2copy")
    }
}

func cmdSetupPlain() throws {
    let systemLoc = ScreenshotSettings.effectiveLocation()
    let existing = Clip2CopyConfig.load()

    print("""
    clip2copy setup
    ─────────────────────────────────────
    macOS currently saves screenshots to:
      \(systemLoc)

    clip2copy will set where screenshots land and watch that folder.
    """)

    var location: String
    if let keep = existing?.location, ProcessInfo.processInfo.environment["CLIP2COPY_RECONFIGURE"] == nil {
        location = keep
        print("Keeping save location: \(keep)")
    } else {
    print("""
    Choose screenshot save location:
      1) ~/.clip2copy  (default)
      2) Desktop
      3) Downloads
      4) Custom path
    """)
    locationLoop: while true {
        let choice = prompt("Choice", default: "1")
        switch choice {
        case "1":
            location = try resolveLocationInput(Clip2CopyConfig.defaultLocation())
            break locationLoop
        case "2":
            location = try resolveLocationInput("desktop")
            break locationLoop
        case "3":
            location = try resolveLocationInput("downloads")
            break locationLoop
        case "4":
            while true {
                let candidate = prompt("Folder path", default: Clip2CopyConfig.defaultLocation())
                do {
                    location = try resolveLocationInput(candidate)
                    break locationLoop
                } catch {
                    print("🔴 \(error)")
                }
            }
        default:
            print("🔴 Type 1–4. A path goes after you pick 4.")
        }
    }
    }

    print("""
    Rename screenshots to short random names?
      yes → e.g. \(renameExample(existing?.renamePrefix ?? ""))
      no  → keep macOS name, e.g. Screenshot 2026-07-07 at 5.30.00 PM.png
    """)
    let rename = promptYesNo("Rename screenshots", default: existing?.rename ?? true)
    var prefix = existing?.renamePrefix ?? ""
    if rename {
        while true {
            let candidate = promptPrefix(kind: "Screenshot", ext: "png", default: prefix)
            do {
                prefix = try validatePrefix(candidate)
                break
            } catch {
                print("🔴 \(error)")
            }
        }
    }

    let shadow = promptYesNo("Drop window shadow on screenshots?", default: existing?.disableShadow ?? true)

    print("""
    Rename screen recordings to short random names?
      yes → e.g. \(recordRenameExample(existing?.recordPrefix ?? ""))
      no  → keep macOS name, e.g. Screen Recording 2026-07-07 at 5.30.00 PM.mov
    """)
    let recordRename = promptYesNo("Rename screen recordings", default: existing?.recordRename ?? true)
    var recordPrefix = existing?.recordPrefix ?? ""
    if recordRename {
        while true {
            let candidate = promptPrefix(kind: "Recording", ext: "mov", default: recordPrefix)
            do {
                recordPrefix = try validatePrefix(candidate)
                break
            } catch {
                print("🔴 \(error)")
            }
        }
    }
    let recordClipboard = promptYesNo("Copy recordings to clipboard (file URL)?", default: existing?.recordClipboard ?? true)

    let config = Clip2CopyConfig(
        location: location,
        rename: rename,
        renamePrefix: prefix,
        disableShadow: shadow,
        recordRename: recordRename,
        recordPrefix: recordPrefix,
        recordClipboard: recordClipboard
    )
    try config.save()
    try ScreenshotSettings.apply(config: config)

    let macOSLoc = ScreenshotSettings.effectiveLocation()
    let synced = expandPath(config.location) == expandPath(macOSLoc)

    print("""
    🟢 clip2copy configured

      Save location : \(config.location)
      macOS saves   : \(macOSLoc)
      in sync       : \(synced ? "yes" : "NO — run: clip2copy config apply")
      Rename shots  : \(renameLabel(config))
      Rename recs   : \(recordRenameLabel(config))
      Rec clipboard : \(config.recordClipboard ? "on (file URL)" : "off")
      Drop shadow   : \(config.disableShadow ? "yes" : "no")
      Config file   : \(Clip2CopyConfig.configURL().path)
    """)

    if !synced {
        fputs("error: location apply did not stick\n", stderr)
        throw ConfigError.invalidValue("macOS location out of sync after setup")
    }

    ensureWatcherRunning()
    print("Verify: clip2copy status")
}

func cmdSetup() throws {
    try cmdSetupPlain()
}

func cmdConfigShow() {
    let config = Clip2CopyConfig.loadOrDefault()
    let hasConfig = Clip2CopyConfig.load() != nil
    print("clip2copy config")
    print("─────────────────────────────────────")
    print("Config file : \(Clip2CopyConfig.configURL().path)\(hasConfig ? "" : " (defaults — run setup)")")
    print("location    : \(config.location)")
    print("rename      : \(renameLabel(config))")
    print("prefix      : \(prefixDisplay(config.renamePrefix))")
    print("record-rename : \(recordRenameLabel(config))")
    print("record-prefix : \(prefixDisplay(config.recordPrefix))")
    print("record-clipboard : \(config.recordClipboard ? "on" : "off")")
    print("shadow off  : \(config.disableShadow)")
    print("")
    print("macOS screencapture")
    print("─────────────────────────────────────")
    print("location    : \(ScreenshotSettings.effectiveLocation())")
    if let shadow = ScreenshotSettings.disableShadowEnabled() {
        print("shadow off  : \(shadow)")
    } else {
        print("shadow off  : (system default)")
    }
}

func parseBool(_ value: String) throws -> Bool {
    switch value.lowercased() {
    case "1", "true", "yes", "on": return true
    case "0", "false", "no", "off": return false
    default: throw ConfigError.invalidValue("Expected on/off, got: \(value)")
    }
}

func cmdConfigGet(_ key: String) throws {
    let config = Clip2CopyConfig.loadOrDefault()
    switch key {
    case "location":
        print(config.location)
    case "rename":
        print(config.rename ? "1" : "0")
    case "shadow":
        print(config.disableShadow ? "1" : "0")
    case "prefix":
        print(config.renamePrefix)
    case "record-rename":
        print(config.recordRename ? "1" : "0")
    case "record-prefix":
        print(config.recordPrefix)
    case "record-clipboard":
        print(config.recordClipboard ? "1" : "0")
    case "macos-location":
        print(ScreenshotSettings.effectiveLocation())
    case "config-path":
        print(Clip2CopyConfig.configURL().path)
    default:
        throw ConfigError.invalidKey(key)
    }
}

func cmdConfigSet(_ key: String, _ value: String) throws {
    var config = Clip2CopyConfig.loadOrDefault()
    switch key {
    case "location":
        config.location = try validateLocation(value, createIfMissing: true)
    case "rename":
        config.rename = try parseBool(value)
    case "prefix":
        config.renamePrefix = try validatePrefix(value)
    case "shadow":
        config.disableShadow = try parseBool(value)
    case "record-rename":
        config.recordRename = try parseBool(value)
    case "record-prefix":
        config.recordPrefix = try validatePrefix(value)
    case "record-clipboard":
        config.recordClipboard = try parseBool(value)
    default:
        throw ConfigError.invalidKey(key)
    }
    if config.rename {
        config.renamePrefix = try validatePrefix(config.renamePrefix)
    }
    if config.recordRename {
        config.recordPrefix = try validatePrefix(config.recordPrefix)
    }
    try config.save()
    if !isNoApply() {
        try ScreenshotSettings.apply(config: config)
    }
    if !isQuiet() {
        print("🟢 \(key) = \(value)")
        print("Restart watcher: brew services restart clip2copy")
    }
}

func cmdConfigApply() throws {
    let config = Clip2CopyConfig.loadOrDefault()
    try ScreenshotSettings.apply(config: config)
    print("🟢 Applied macOS screenshot location: \(config.location)")
    ensureWatcherRunning()
}

func cmdStatus() {
    let config = Clip2CopyConfig.loadOrDefault()
    let systemLoc = ScreenshotSettings.effectiveLocation()
    let aligned = (expandPath(config.location) == expandPath(systemLoc))

    print("clip2copy status")
    print("─────────────────────────────────────")
    print("version     : \(VERSION)")
    print("watch dir   : \(config.location)")
    print("macOS saves : \(systemLoc)")
    print("in sync     : \(aligned ? "yes" : "NO — run: clip2copy config apply")")
    print("rename      : \(renameLabel(config))")
    print("prefix      : \(prefixDisplay(config.renamePrefix))")
    print("record-rename : \(recordRenameLabel(config))")
    print("record-prefix : \(prefixDisplay(config.recordPrefix))")
    print("record-clipboard : \(config.recordClipboard ? "on" : "off")")
    print("config      : \(Clip2CopyConfig.configURL().path)")

    let svc = Shell.run("/bin/zsh", ["-lc", "brew services list 2>/dev/null | grep clip2copy || true"])
    var serviceOk = false
    if !svc.output.isEmpty {
        print("service     : \(svc.output)")
        serviceOk = svc.output.contains("started")
    } else {
        print("service     : (brew services not found or clip2copy not installed)")
    }
    if !aligned {
        print("🔴 location out of sync — captures land outside the watch dir; rename/clipboard will miss them")
    }
    if !serviceOk {
        print("🔴 watcher not started — run: brew services start clip2copy")
    }
}

func isMoviePath(_ path: String) -> Bool {
    let ext = (path as NSString).pathExtension.lowercased()
    return ext == "mov" || ext == "mp4" || ext == "m4v"
}

func cmdCopyFileURL(_ path: String) -> Int32 {
    let url = URL(fileURLWithPath: path)
    let pb = NSPasteboard.general
    pb.clearContents()
    guard pb.writeObjects([url as NSURL]) else {
        fputs("clip2copy: pasteboard file-URL write failed\n", stderr)
        return 1
    }
    print("copied")
    return 0
}

func pngData(from image: NSImage) -> Data? {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return nil }
    return rep.representation(using: .png, properties: [:])
}

func cmdCopyImage(_ img: NSImage, label: String, pngOverride: Data? = nil) -> Int32 {
    let png = pngOverride ?? pngData(from: img)
    let item = NSPasteboardItem()
    if let png {
        item.setData(png, forType: .png)
    }
    if let tiff = img.tiffRepresentation {
        item.setData(tiff, forType: .tiff)
    }
    guard !item.types.isEmpty else {
        fputs("clip2copy: pasteboard write failed: \(label)\n", stderr)
        return 1
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    guard pb.writeObjects([item]) else {
        fputs("clip2copy: pasteboard write failed: \(label)\n", stderr)
        return 1
    }
    print("copied")
    return 0
}

func cmdCopyImagePath(_ path: String) -> Int32 {
    guard let img = NSImage(contentsOfFile: path) else {
        fputs("clip2copy: decode failed: \(path)\n", stderr)
        return 1
    }
    let ext = (path as NSString).pathExtension.lowercased()
    var pngOverride: Data?
    if ext == "png" {
        pngOverride = try? Data(contentsOf: URL(fileURLWithPath: path))
    }
    return cmdCopyImage(img, label: path, pngOverride: pngOverride)
}

func cmdCopyStdin() -> Int32 {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard !data.isEmpty else {
        fputs("clip2copy: empty stdin\n", stderr)
        return 1
    }
    guard let img = NSImage(data: data) else {
        fputs("clip2copy: decode failed: stdin\n", stderr)
        return 1
    }
    return cmdCopyImage(img, label: "stdin")
}

func cmdCopy(_ path: String) -> Int32 {
    if path == "-" {
        return cmdCopyStdin()
    }
    let expanded = expandPath(path)
    guard FileManager.default.isReadableFile(atPath: expanded) else {
        fputs("clip2copy: not readable: \(expanded)\n", stderr)
        return 1
    }
    if isMoviePath(expanded) {
        return cmdCopyFileURL(expanded)
    }
    return cmdCopyImagePath(expanded)
}

func main() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty else {
        printUsage()
        return 1
    }

    switch args[0] {
    case "--help", "-h":
        printUsage()
        return 0
    case "--version", "-v":
        print("clip2copy \(VERSION)")
        print("Author: \(AUTHOR) (\(HOMEPAGE))")
        print("Source: \(REPO)")
        return 0
    case "setup":
        do { try cmdSetup() } catch {
            fputs("error: \(error)\n", stderr)
            return 1
        }
        return 0
    case "config":
        guard args.count >= 2 else {
            fputs("error: config requires a subcommand\n", stderr)
            return 1
        }
        do {
            switch args[1] {
            case "show":
                cmdConfigShow()
            case "get":
                guard args.count >= 3 else { throw ConfigError.missingArgument("config get <key>") }
                try cmdConfigGet(args[2])
            case "set":
                guard args.count >= 4 else { throw ConfigError.missingArgument("config set <key> <value>") }
                try cmdConfigSet(args[2], args[3])
            case "apply":
                try cmdConfigApply()
            case "validate":
                guard args.count >= 4 else { throw ConfigError.missingArgument("config validate <key> <value>") }
                try cmdConfigValidate(args[2], args[3])
            default:
                throw ConfigError.invalidKey(args[1])
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            return 1
        }
        return 0
    case "status":
        cmdStatus()
        return 0
    default:
        if args[0] == "-" {
            return cmdCopy("-")
        }
        if args[0].hasPrefix("-") {
            printUsage()
            return 1
        }
        return cmdCopy(args[0])
    }
}

exit(main())
