import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CryptoKit

// Obsidian Games.app holds no Wine and no game. Opened once the bottle is set up and everything in
// it is in sync with this app (patched engine files and settings: build.sh status
// patches=ok; the scripts, prebuilt DLLs and icons the bottle's apps hold: AppSync), it turns itself
// into the launcher (exec into scripts/launch.sh). If something is out of sync (an older version of the
// app set it up, an interrupted install, a file replaced since) the Out of sync dialog opens first: it
// closes Wine, copies this app's files over the bottle's, and opens the app again. Before the bottle
// is set up it is the installer. The scripts run Resources/scripts/build.sh and show its
// @phase/@step/@progress/@warn/@error/@done lines.

/// The lines of `build.sh status`.
struct EngineStatus {
    /// The engine this app installs: title and name, from build.sh (config.conf).
    var title = "", name = ""
    var engine = false
    var game = false
    /// "ok": every file is the app's. "update": the engine is in place but some files are not the
    /// app's (Update patches). "engine": no usable engine of this app (install it). nil: the
    /// script printed nothing (it could not run).
    var patches: String? = nil
    /// The files that are not the app's, relative to the bottle's Resources folder.
    var unpatched: [String] = []

    init(_ out: String) {
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("engine_title=") { title = String(line.dropFirst("engine_title=".count)) }
            else if line.hasPrefix("engine_name=") { name = String(line.dropFirst("engine_name=".count)) }
            else if line == "engine=ok" { engine = true }
            else if line == "game=ok" { game = true }
            else if line.hasPrefix("patches=") { patches = String(line.dropFirst("patches=".count)) }
            else if line.hasPrefix("unpatched_file=") { unpatched.append(String(line.dropFirst("unpatched_file=".count))) }
        }
    }

    /// "wine/lib/wine/x86_64-unix/ntdll.so" -> "engine: x86_64-unix/ntdll.so"
    static func shortName(_ file: String) -> String {
        let engine = "wine/lib/wine/"
        if file.hasPrefix(engine) { return "engine: " + String(file.dropFirst(engine.count)) }
        return file
    }
}

/// The bottle's files and processes. Where they are is AppPaths'.
enum Bottle {
    /// Set up once: the engine, the launcher and the marker the installer writes last. (Whether the
    /// engine has the app's patches is `status()`.)
    static var installed: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: AppPaths.support.appendingPathComponent("ready").path)
            && fm.isExecutableFile(atPath: engineWine.path) && fm.fileExists(atPath: AppPaths.launcherExe.path)
    }

    /// `build.sh status` compares the engine's files with the app's prebuilt ones, byte for byte.
    static func status() -> EngineStatus { EngineStatus(capture("build.sh", ["status"])) }

    // MARK: running Wine

    static let engineWine = AppPaths.resources.appendingPathComponent("wine/bin/wine")
    static let prefix = AppPaths.resources.appendingPathComponent("prefix")

    /// Processes running from the engine or the bottle's apps. The launcher execs into
    /// Wine through launch.sh, so closing its window does not end the process.
    static func wineProcesses() -> [pid_t] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "pid=,command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let apps = AppPaths.exeApps + [AppPaths.legacyLauncherApp]
        let marks = [AppPaths.resources.path + "/wine/"] + apps.map { $0.path + "/" }
        let me = getpid()
        var pids: [pid_t] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let t = line.drop(while: { $0 == " " })
            guard let space = t.firstIndex(of: " "), let pid = pid_t(t[..<space]), pid != me else { continue }
            let command = String(t[space...])
            if marks.contains(where: { command.contains($0) }) { pids.append(pid) }
        }
        return pids
    }

    static var wineRunning: Bool { !wineProcesses().isEmpty }

    /// Closes the launcher, a game and the wineserver of the bottle: the wineserver is asked first,
    /// then what is left gets SIGTERM and, after four seconds, SIGKILL.
    static func stopWine() async {
        await Task.detached(priority: .userInitiated) {
            let server = AppPaths.resources.appendingPathComponent("wine/bin/wineserver").path
            if FileManager.default.isExecutableFile(atPath: server) {
                let k = Process()
                k.executableURL = URL(fileURLWithPath: server)
                k.arguments = ["-k"]
                k.environment = AppPaths.environment.merging(["WINEPREFIX": prefix.path]) { $1 }
                k.standardOutput = FileHandle.nullDevice
                k.standardError = FileHandle.nullDevice
                if (try? k.run()) != nil { k.waitUntilExit() }
            }
            for signal in [SIGTERM, SIGKILL] {
                for pid in wineProcesses() { kill(pid, signal) }
                var waited = 0
                while !wineProcesses().isEmpty && waited < 20 { usleep(200_000); waited += 1 }
                if wineProcesses().isEmpty { break }
            }
        }.value
    }

    /// Opens this app again (a new instance, which finds everything in sync and becomes the launcher)
    /// and quits this one. false if macOS would not open it.
    @MainActor
    static func relaunch() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", Bundle.main.bundlePath]
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
        return true
    }

    /// Replaces this process with run.sh, which execs Wine: the launcher's window is this app's.
    /// Only returns if the exec failed.
    static func launchLauncher() {
        let argv = launcherArgv()
        execv(argv[0]!, argv)
    }

    /// `--arm64`: replaces this process with the packaged launch.sh --arm64. The scripts check the
    /// experimental runtime and start nothing unless it is complete; the Intel bottle is never used.
    /// Only returns if the exec failed.
    static func launchARM64() {
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/bash"), strdup(AppPaths.appScript("launch.sh").path), strdup("--arm64"), nil]
        execv("/bin/bash", argv)
        fputs("Obsidian Games: could not run the ARM64 runtime check.\n", stderr)
        exit(1)
    }

    /// What starts the launcher. Through the launcher's app (or, in a bottle without it yet, ROS
    /// Origin.app): the window then wears that app (Dock icon, menu title) instead of coming up as
    /// a bare Wine one. Without either, launch.sh direct.
    static func launcherArgv() -> [UnsafeMutablePointer<CChar>?] {
        for app in [AppPaths.launcherApp, AppPaths.gameApp] {
            let run = app.appendingPathComponent("Contents/MacOS/run")
            if FileManager.default.isExecutableFile(atPath: run.path) { return [strdup(run.path), nil] }
        }
        return [strdup("/bin/bash"), strdup(AppPaths.resources.appendingPathComponent("scripts/launch.sh").path), nil]
    }

    /// launch.sh with its output kept: what `launchLauncher` execs into, run as a child instead, so a
    /// failure is reported in the window instead of taking the app down with it. nil while it runs
    /// (it ends only when Wine does: the launcher's window is Wine's process).
    static func spawnLauncher() -> Process? {
        let p = Process()
        let argv = launcherArgv().compactMap { $0.map { String(cString: $0) } }
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        // launch.sh prints its failure on the last line before leaving
        NotificationCenter.default.addObserver(forName: Process.didTerminateNotification, object: p, queue: .main) { _ in
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard p.terminationStatus != 0 else { return }
            LastLaunchFailure.report(out.isEmpty
                ? "The launcher stopped at once (status \(p.terminationStatus)). Collect Logs and look at ~/Library/Logs/Obsidian Games/."
                : out)
        }
        do { try p.run() } catch { return nil }
        return p
    }

    /// Prepares a script of the app to run: bash, the script, its arguments, the paths.
    /// The working directory is the app's own Resources: the bottle's need not exist yet (on a first
    /// install build.sh makes it), and the scripts address it absolutely.
    static func start(_ script: String, _ args: [String], _ p: Process) {
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [AppPaths.appScript(script).path] + args
        p.currentDirectoryURL = Bundle.main.resourceURL
        p.environment = ProcessInfo.processInfo.environment.merging(AppPaths.environment) { $1 }
    }

    /// Runs a script of the app and returns what it printed (for the quick ones: status, find-download).
    static func capture(_ script: String, _ args: [String]) -> String {
        let p = Process()
        Bottle.start(script, args, p)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Sync: this app's files into the bottle's apps

/// One file of the bottle that is not what Obsidian Games.app holds.
struct SyncItem: Identifiable {
    enum Action { case copy, remove }
    let id = UUID()
    let action: Action
    let source: URL?
    let dest: URL
    /// "missing", "checksum differs", ...
    let reason: String

    /// The file as the dialog shows it, relative to bottle.app/Contents/Resources.
    var label: String {
        let base = AppPaths.resources.path + "/"
        return dest.path.hasPrefix(base) ? String(dest.path.dropFirst(base.count)) : dest.path
    }
}

/// Everything that is out of sync: the files Swift compares itself (scripts, prebuilt, icons) and
/// the patched engine files and settings that build.sh status reports.
struct SyncPlan {
    var items: [SyncItem] = []
    /// bottle.app's Info.plist does not name the app icon (build.sh writes it without one).
    var bottleIconKeys = false
    /// build.sh status' unpatched_file lines (engine and settings), when it says "update".
    var engineFiles: [String] = []

    var isEmpty: Bool { items.isEmpty && !bottleIconKeys && engineFiles.isEmpty }
    var count: Int { items.count + engineFiles.count + (bottleIconKeys ? 1 : 0) }
}

/// What Obsidian Games.app puts into the bottle's apps, and the check that it is all there and
/// unchanged (sha256 of every file):
///
///   Resources/scripts/*        -> bottle.app/Contents/Resources/scripts/*     (copied by build.sh copy-scripts: it keeps their mode)
///   Resources/prebuilt/**      -> bottle.app/Contents/Resources/prebuilt/**   (the DLLs and drivers the scripts patch with)
///   Resources/Assets.car,
///     obsidian-games.icns      -> bottle.app/Contents/Resources/              (+ the icon keys in its Info.plist: the launcher's Dock icon)
///   Resources/ros/*            -> bottle.app/Contents/Resources/ROS Origin.app/Contents/Resources/ (ros64.exe's icon)
///   Resources/agc/*            -> bottle.app/Contents/Resources/AlphaGuard.app/Contents/Resources/ (agc.exe's icon)
///   Resources/Assets.car,
///     obsidian-games.icns      -> bottle.app/Contents/Resources/Obsidian Games.app/Contents/Resources/
///                                 (obs_launcher.exe's icon)
///
/// build.sh (status / patches) manages the patched Wine files and mtld3d in the engine,
/// keeping the originals as .stock.
enum AppSync {
    /// true: the Out of sync dialog starts syncing by itself (it still closes Wine first).
    static let autoStart = false
    static let bottleIcon = "obsidian-games"

    /// Everything out of sync, given what build.sh status said.
    static func plan(_ status: EngineStatus) -> SyncPlan {
        var plan = collect()
        if status.patches == "update" { plan.engineFiles = status.unpatched }
        return plan
    }

    /// The files Swift compares (nothing if the bottle is not set up: the installer makes them).
    static func collect() -> SyncPlan {
        var plan = SyncPlan()
        guard Bottle.installed, let res = Bundle.main.resourceURL else { return plan }
        let fm = FileManager.default
        let target = AppPaths.resources

        // scripts are compared like the rest but copied by build.sh copy-scripts (apply): the bottle
        // gets copies with the app's modes
        for dir in ["scripts", "prebuilt"] { mirror(dir, from: res, to: target, into: &plan) }

        var icons: [(URL, URL)] = [
            (res.appendingPathComponent("Assets.car"), target.appendingPathComponent("Assets.car")),
            (res.appendingPathComponent("\(bottleIcon).icns"), target.appendingPathComponent("\(bottleIcon).icns")),
        ]
        // each of the game's apps that is there: its icon (only into an app build.sh made)
        let appIcons: [(URL, [String])] = [
            (AppPaths.gameApp, ["ros/Assets.car", "ros/ros.icns"]),
            (AppPaths.agcApp, ["agc/Assets.car", "agc/agc.icns"]),
            (AppPaths.launcherApp, ["Assets.car", "\(bottleIcon).icns"]),
        ]
        for (app, names) in appIcons where fm.fileExists(atPath: app.path) {
            let appResources = app.appendingPathComponent("Contents/Resources")
            for name in names {
                icons.append((res.appendingPathComponent(name),
                              appResources.appendingPathComponent((name as NSString).lastPathComponent)))
            }
        }
        for (src, dst) in icons where fm.fileExists(atPath: src.path) {
            if let why = difference(src, dst) {
                plan.items.append(SyncItem(action: .copy, source: src, dest: dst, reason: why))
            }
        }
        plan.bottleIconKeys = !bottleIconKeysSet()
        return plan
    }

    /// Puts the files in (atomically, one by one), takes the stale ones out, names the icon in
    /// bottle.app's Info.plist. progress gets how far it is (0...1) and the file it is on.
    static func apply(_ items: [SyncItem], bottleIconKeys: Bool,
                      progress: ((Double, String) -> Void)? = nil) throws {
        let fm = FileManager.default
        let total = Double(max(1, items.count + (bottleIconKeys ? 1 : 0)))
        var done = 0.0
        var iconsChanged = false

        for item in items {
            progress?(done / total, item.label)
            switch item.action {
            case .copy:
                guard let src = item.source else { break }
                let dir = item.dest.deletingLastPathComponent()
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let tmp = dir.appendingPathComponent(".\(item.dest.lastPathComponent).new.\(getpid())")
                try? fm.removeItem(at: tmp)
                try fm.copyItem(at: src, to: tmp)
                let attrs = try fm.attributesOfItem(atPath: src.path)
                let mode = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
                _ = chmod(tmp.path, mode_t(mode))
                _ = removexattr(tmp.path, "com.apple.quarantine", 0)
                if rename(tmp.path, item.dest.path) != 0 {
                    let code = errno
                    try? fm.removeItem(at: tmp)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
                        NSLocalizedDescriptionKey: "Could not write \(item.label): \(String(cString: strerror(code)))"])
                }
            case .remove:
                try? fm.removeItem(at: item.dest)
                // A retired component can have nested license folders. Prune only
                // empty directories inside the bottle's prebuilt mirror.
                var dir = item.dest.deletingLastPathComponent()
                let prebuilt = AppPaths.resources.appendingPathComponent("prebuilt").path + "/"
                while dir.path.hasPrefix(prebuilt), rmdir(dir.path) == 0 {
                    dir.deleteLastPathComponent()
                }
            }
            if item.dest.pathExtension == "icns" || item.dest.lastPathComponent == "Assets.car" { iconsChanged = true }
            done += 1
        }

        if bottleIconKeys {
            progress?(done / total, "bottle.app/Contents/Info.plist")
            try setBottleIconKeys()
            iconsChanged = true
        }
        // the scripts go in with build.sh, which keeps their mode (Swift cannot copy them)
        let scripts = items.compactMap { $0.action == .copy ? $0.source?.path : nil }
            .filter { $0.contains("/scripts/") }
        if !scripts.isEmpty {
            progress?(done / total, "scripts")
            try copyScripts(scripts)
        }
        // macOS keeps the icon it showed for a bundle until the bundle changes
        if iconsChanged {
            for app in [AppPaths.bottleApp] + AppPaths.exeApps where fm.fileExists(atPath: app.path) {
                try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
            }
        }
        progress?(1, "")
    }

    // MARK: details

    private static func copyScripts(_ paths: [String]) throws {
        let p = Process()
        Bottle.start("build.sh", ["copy-scripts"], p)
        let stdin = Pipe(), stderr = Pipe()
        p.standardInput = stdin
        p.standardError = stderr
        try p.run()
        stdin.fileHandleForWriting.write(paths.map { "\($0)\n" }.joined().data(using: .utf8)!)
        stdin.fileHandleForWriting.closeFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(p.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Could not copy the scripts: "
                    + String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)])
        }
    }

    /// Every file of <name> in the app (source) against the bottle's copy: missing, another size or
    /// permission, another sha256; and files in the bottle's copy that the app no longer has.
    private static func mirror(_ name: String, from res: URL, to target: URL, into plan: inout SyncPlan) {
        let srcRoot = res.appendingPathComponent(name), dstRoot = target.appendingPathComponent(name)
        let wanted = files(under: srcRoot)
        for rel in wanted {
            let src = srcRoot.appendingPathComponent(rel), dst = dstRoot.appendingPathComponent(rel)
            if let why = difference(src, dst) {
                plan.items.append(SyncItem(action: .copy, source: src, dest: dst, reason: why))
            }
        }
        let have = Set(wanted)
        for rel in files(under: dstRoot) where !have.contains(rel) {
            plan.items.append(SyncItem(action: .remove, source: nil, dest: dstRoot.appendingPathComponent(rel),
                                       reason: "no longer part of the app"))
        }
    }

    /// The regular files below root, relative to it (no .DS_Store).
    private static func files(under root: URL) -> [String] {
        let fm = FileManager.default
        guard let subs = try? fm.subpathsOfDirectory(atPath: root.path) else { return [] }
        return subs.filter { name in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDir)
                && !isDir.boolValue && (name as NSString).lastPathComponent != ".DS_Store"
        }.sorted()
    }

    /// Why dst is not src (nil: it is): missing, another size, executable or not, another sha256.
    private static func difference(_ src: URL, _ dst: URL) -> String? {
        let fm = FileManager.default
        guard let have = try? fm.attributesOfItem(atPath: dst.path) else { return "missing" }
        guard let want = try? fm.attributesOfItem(atPath: src.path) else { return nil }
        if (have[.size] as? NSNumber)?.uint64Value != (want[.size] as? NSNumber)?.uint64Value { return "different size" }
        let wantExec = (((want[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o111) != 0
        let haveExec = (((have[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o111) != 0
        if wantExec != haveExec { return wantExec ? "not executable" : "should not be executable" }
        guard let a = sha256(src), let b = sha256(dst) else { return "unreadable" }
        return a == b ? nil : "checksum differs"
    }

    static func sha256(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static var bottlePlist: URL { AppPaths.bottleApp.appendingPathComponent("Contents/Info.plist") }

    /// true if bottle.app's Info.plist names the app icon (or there is no plist: build.sh writes it).
    private static func bottleIconKeysSet() -> Bool {
        guard let plist = NSDictionary(contentsOf: bottlePlist) as? [String: Any] else { return true }
        return (plist["CFBundleIconFile"] as? String) == bottleIcon && (plist["CFBundleIconName"] as? String) == bottleIcon
    }

    private static func setBottleIconKeys() throws {
        guard var plist = NSDictionary(contentsOf: bottlePlist) as? [String: Any] else { return }
        plist["CFBundleIconFile"] = bottleIcon
        plist["CFBundleIconName"] = bottleIcon
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: bottlePlist, options: .atomic)
    }
}

/** The launcher's own last words, when run.sh fails right after this app handed over to it: it is
    otherwise a window that vanishes without a word. Remembered across launches. */
@MainActor
final class LastLaunchFailure {
    static var text: String {
        get { UserDefaults.standard.string(forKey: "lastLaunchFailure") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lastLaunchFailure") }
    }

    /// from the process' termination handler (any thread)
    nonisolated static func report(_ value: String) {
        UserDefaults.standard.set(value, forKey: "lastLaunchFailure")
    }
}

@MainActor
final class Runner: ObservableObject {
    @Published var busy = false
    @Published var phase = "Ready"
    @Published var step = "Install over your Obsidian Games launcher, or remove it again."
    @Published var fraction: Double? = nil
    @Published var problem = ""
    @Published var failed = false
    @Published var done = false
    /// The last @warn line: with Details gone it is the only place a warning is shown.
    @Published var warning = ""

    private var partial = ""

    private var completion: (() -> Void)?

    // The Out of sync run (runSync): the sync owns the phase, and the steps build.sh prints move the
    // bar inside the range of the engine step.
    private var syncing = false
    private var rangeLo = 0.0, rangeHi = 0.0
    private var stepsExpected = 6, stepsSeen = 0

    func run(_ script: String, _ args: [String] = [], completion: (() -> Void)? = nil) {
        guard !busy else { return }
        self.completion = completion
        busy = true; failed = false; done = false; problem = ""
        phase = "Starting"; step = ""; fraction = nil; partial = ""; warning = ""

        let p = Process()
        Bottle.start(script, args, p)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let s = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.consume(s) }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let status = proc.terminationStatus
            Task { @MainActor in
                self?.consume(rest)
                self?.finish(status)
            }
        }
        do { try p.run() } catch { fail("Could not start \(script): \(error.localizedDescription)") }
    }


    // MARK: Out of sync

    /// Runs a script of the app and waits for it (its lines go through handle() as usual).
    private func streamScript(_ script: String, _ args: [String]) async -> Int32 {
        return await withCheckedContinuation { cont in
            let p = Process()
            Bottle.start(script, args, p)
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let data = h.availableData
                guard !data.isEmpty else { return }
                let s = String(decoding: data, as: UTF8.self)
                Task { @MainActor in self?.consume(s) }
            }
            p.terminationHandler = { [weak self] proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let status = proc.terminationStatus
                Task { @MainActor in
                    if let self = self {
                        self.consume(rest)
                        if !self.partial.isEmpty { self.handle(self.partial); self.partial = "" }
                    }
                    cont.resume(returning: status)
                }
            }
            do { try p.run() } catch { cont.resume(returning: -1) }
        }
    }

    /// The Out of sync dialog's Sync: closes Wine (the app is the launcher once it has opened it, and
    /// quitting a window does not end that process), updates the engine and settings
    /// (build.sh patches), copies this app's scripts, prebuilt files and icons over the
    /// bottle's, and checks them all again. It does not open anything: the dialog then offers Relaunch.
    func runSync(_ plan: SyncPlan) {
        guard !busy else { return }
        busy = true; failed = false; done = false; problem = ""; partial = ""; warning = ""
        syncing = true; stepsSeen = 0
        phase = "Closing Wine"; step = "Closing Obsidian Games and Wine"; fraction = 0

        Task {
            // 1. close what is running
            await Bottle.stopWine()
            if Bottle.wineRunning {
                syncing = false
                fail("Obsidian Games or Wine is still running and could not be closed. Quit it in Activity Monitor, then try again.")
                return
            }
            fraction = 0.10

            // 2. the engine's patched files and bottle settings
            let needEngine = !plan.engineFiles.isEmpty
            if needEngine {
                phase = "Updating the engine"; step = "Updating the engine and settings"
                rangeLo = 0.10; rangeHi = 0.60; stepsSeen = 0
                let status = await streamScript("build.sh", ["patches"])
                if status != 0 || failed {
                    syncing = false
                    fail(problem.isEmpty ? "Updating the engine failed (status \(status)). Collect Logs and look at install.log." : problem)
                    return
                }
                fraction = 0.60
            }

            // 3. scripts, prebuilt files and icons. Looked at again here: build.sh patches makes
            // ROS Origin.app anew, and with it its icon.
            phase = "Syncing files"; step = "Comparing files"
            let items = await Task.detached { AppSync.collect() }.value
            let start = needEngine ? 0.60 : 0.10, end = 0.95
            let result: Result<Void, Error> = await Task.detached { [weak self = self] () -> Result<Void, Error> in
                do {
                    try AppSync.apply(items.items, bottleIconKeys: items.bottleIconKeys) { f, label in
                        Task { @MainActor in
                            self?.fraction = start + (end - start) * f
                            if !label.isEmpty { self?.step = "Copying \(label)" }
                        }
                    }
                    return .success(())
                } catch { return .failure(error) }
            }.value
            if case .failure(let error) = result {
                syncing = false
                fail("Syncing the files failed: \(error.localizedDescription)")
                return
            }

            // 4. all of it again
            step = "Checking the files"; fraction = 0.97
            let status = await Task.detached { Bottle.status() }.value
            let left = AppSync.plan(status)
            if !left.isEmpty {
                syncing = false
                let names = (left.items.prefix(4).map { $0.label } + left.engineFiles.prefix(4).map(EngineStatus.shortName))
                    .joined(separator: ", ")
                fail("Still out of sync after copying: \(names). Collect Logs and look at install.log.")
                return
            }

            // 5. done: the dialog now offers Relaunch (which opens the app again; it then finds
            // everything in sync and becomes the launcher)
            syncing = false
            fraction = 1; phase = "Sync finished"; step = "Relaunch to open Obsidian Games again."
            busy = false; done = true
        }
    }

    /// The Out of sync dialog's Relaunch, after a sync: opens this app again and quits this one.
    func relaunch() {
        if !Bottle.relaunch() {
            fail("The files are in sync, but macOS would not open the app again. Open Obsidian Games yourself.")
        }
    }

    private func fail(_ text: String) {
        problem = text; failed = true; busy = false; phase = "Failed"
    }

    private func finish(_ status: Int32) {
        busy = false
        if !partial.isEmpty { handle(partial); partial = "" }
        if status != 0 && !failed {
            failed = true
            if problem.isEmpty { problem = "It stopped unexpectedly (status \(status)). Collect Logs and look at install.log." }
        }
        if failed { phase = "Failed" } else if done { phase = "Done"; fraction = nil }
        completion?(); completion = nil
    }

    private func consume(_ chunk: String) {
        partial += chunk
        var parts = partial.components(separatedBy: "\n")
        partial = parts.removeLast()
        for line in parts { handle(line) }
    }

    private func handle(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { return }
        func rest(_ prefix: String) -> String { String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        if line.hasPrefix("@phase ") { if !syncing { phase = rest("@phase ") } }
        else if line.hasPrefix("@step ") {
            step = rest("@step ")
            if syncing {
                // build.sh patches has no byte counts: each of its steps moves the bar a share of its range
                stepsSeen += 1
                fraction = rangeLo + (rangeHi - rangeLo) * min(1, Double(stepsSeen) / Double(stepsExpected))
            } else { fraction = nil }
        }
        else if line.hasPrefix("@progress ") {
            // @progress <label, may hold spaces> <bytes so far> <bytes in all>
            let t = rest("@progress ").split(separator: " ")
            if t.count >= 3, let got = Double(t[t.count - 2]), let all = Double(t[t.count - 1]), all > 0 {
                fraction = min(1, got / all)
                step = "Downloading " + t.dropLast(2).joined(separator: " ") + " (\(Int(got / 1_048_576)) of \(Int(all / 1_048_576)) MB)"
            }
        }
        else if line.hasPrefix("@warn ") { warning = rest("@warn ") }
        else if line.hasPrefix("@error ") {
            // the error is the whole story now: the step it happened in is not worth keeping up
            problem = rest("@error "); failed = true; phase = "Failed"; step = ""; fraction = nil
        }
        else if line.hasPrefix("@done") { done = true; let r = rest("@done"); if !r.isEmpty { step = r } }

    }
}

struct StepRow: View {
    let title: String
    let detail: String
    let done: Bool
    /// The step the next click starts.
    let current: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : current ? "circle.circle" : "circle")
                .foregroundStyle(done ? Color.green : current ? Color.accentColor : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct ContentView: View {
    @StateObject private var runner = Runner()
    @State private var engineOK = false
    @State private var engineName = ""
    @State private var gameOK = false
    @State private var patches: String? = nil
    @State private var plan = SyncPlan()
    @State private var wineRunning = false
    @State private var checked = false
    @State private var setupFile: String? = nil
    @State private var confirmUninstall = false
    @State private var launchFailure = LastLaunchFailure.text
    @State private var choosing = false
    /// Why the chosen setup is not usable ("" = it is, or it is a zip still to be unpacked)
    @State private var setupProblem = ""
    @State private var launching = false
    /// The launcher was handed over to and has not failed: the button says Launched, disabled,
    /// until the app quits behind it (or the launcher fails, which gives the button back)
    @State private var launched = false

    /// Set up, but something in the bottle is not this app's (patched engine files, scripts,
    /// prebuilt files, icons): the Out of sync dialog.
    /// (No engine of this app at all, patches == "engine", is the installer's: nothing here to sync into.)
    var outOfSync: Bool { gameOK && patches != "engine" && !plan.isEmpty }

    func refresh() {
        let st = Bottle.status()
        engineOK = st.engine
        engineName = [st.title, st.name].filter { !$0.isEmpty }.joined(separator: ", ")
        gameOK = st.game
        patches = st.patches
        plan = AppSync.plan(st)
        wineRunning = Bottle.wineRunning
        launchFailure = LastLaunchFailure.text
        checked = true
        if setupFile == nil {
            let found = Bottle.capture("build.sh", ["find-download"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !found.isEmpty {
                // checked like a chosen file, so a zip without the full client is refused before Run Installer
                setupFile = found
                setupProblem = check(URL(fileURLWithPath: found))
            }
        }
        if outOfSync && AppSync.autoStart && !runner.busy && !runner.failed { runner.runSync(plan) }
    }

    /// Opens the launcher, as a child process: the app stays open behind it and a failure of run.sh
    /// comes back into this window instead of the window vanishing without a word. The app quits
    /// once the launcher is running, so a click that worked does not leave two copies behind.
    func openLauncher() {
        LastLaunchFailure.text = ""
        launchFailure = ""
        _ = Bottle.spawnLauncher()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard LastLaunchFailure.text.isEmpty else {
                // the launcher failed: show why and let Launch be tried again
                launched = false
                launchFailure = LastLaunchFailure.text
                return
            }
            NSApp.terminate(nil)
        }
    }

    /// The main button: the engine first, the chosen setup file after it. The game is only started
    /// once the engine is in (Run Installer waits for a file for that reason).
    func runInstaller() {
        if !engineOK { start("build.sh", ["engine"]) }
        else if let file = setupFile { setupProblem = ""; start("build.sh", ["game", file]) }
    }

    /// Launch, from the button: says Launching… for three seconds, then hands over to the launcher
    /// and says Launched (the button stays disabled) until the app quits behind it.
    func launch() {
        launching = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            launching = false
            launched = true
            openLauncher()
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.message = "Choose the downloaded installer zip, its extracted folder, or ROSOrigin-Full-Setup….exe"
        panel.allowedContentTypes = [UTType.zip, UTType(filenameExtension: "exe"), .folder].compactMap { $0 }
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        choosing = true
        if panel.runModal() == .OK, let url = panel.url { pick(url) }
        choosing = false
    }

    /// Takes the pick, then says at once whether it is usable (not at Run Installer). A zip is left
    /// to build.sh, which unpacks and checks it; a folder is checked here.
    func pick(_ url: URL) {
        setupFile = url.path
        launchFailure = ""
        setupProblem = check(url)
    }

    /// Why a setup file or folder is not usable ("" if it is).
    func check(_ url: URL) -> String {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        return url.pathExtension.lowercased() == "zip"
            ? SetupCheck.problem(inZip: url)
            : SetupCheck.problem(in: isDir ? url : url.deletingLastPathComponent())
    }

    func start(_ script: String, _ args: [String]) {
        runner.run(script, args) {
            // Mirror the app's files after setup or an engine reinstall. This also removes
            // retired prebuilt files from existing bottles. collect() skips an empty bottle.
            if !runner.failed, script == "build.sh", args.first == "game" || args.first == "engine" {
                let fresh = AppSync.collect()
                try? AppSync.apply(fresh.items, bottleIconKeys: fresh.bottleIconKeys)
            }
            refresh()
        }
    }

    /// What the script is doing (or did): phase, progress, step and the problem, if any. Nothing
    /// until the script says something. Finished runs only show with `finished` (the installer has
    /// the game step ticked and the button says Launch there: a "Done" box would repeat it).
    @ViewBuilder private func progressBox(finished: Bool = true) -> some View {
        if !runner.phase.isEmpty && runner.phase != "Ready" && (finished || !runner.done || runner.failed) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        if runner.failed {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        } else if runner.done {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Text(runner.phase).font(.headline)
                        Spacer()
                    }
                    if let f = runner.fraction { ProgressView(value: f) }
                    else if runner.busy { ProgressView().progressViewStyle(.linear) }
                    if !runner.step.isEmpty { Text(runner.step).font(.callout).foregroundStyle(.secondary) }
                    if !runner.warning.isEmpty && !runner.failed {
                        Label(runner.warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if runner.failed && !runner.problem.isEmpty {
                        // wraps inside the box instead of drawing one long line over its edges
                        Text(runner.problem).font(.callout).foregroundStyle(.red)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
    }

    /// The header every screen shares: icon, title, what it means.
    private func header(_ icon: String, _ title: String, _ means: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9).fill(.tint))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(means).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// The Out of sync dialog: the bottle is set up, but some of what this app puts in it is not
    /// this app's (older, missing, or a checksum that does not match).
    private var syncDialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("arrow.triangle.2.circlepath", "Out of sync",
                   "Your install has older or missing files of this app. Syncing copies them over; nothing is downloaded, and the game, its data and your settings stay as they are.")

            if wineRunning && !runner.busy {
                Label("Obsidian Games or Wine is still running. Sync closes it first.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Files that are not this app's").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.bottom, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(plan.engineFiles, id: \.self) { file in
                                Text("\(EngineStatus.shortName(file)): not the app's")
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            ForEach(plan.items) { item in
                                Text("\(item.label): \(item.reason)")
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            if plan.bottleIconKeys {
                                Text("Contents/Info.plist: icon not set")
                                    .font(.system(.caption, design: .monospaced))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                    .frame(height: 90)
                }
                .padding(4)
            }

            progressBox(finished: true)

            HStack {
                if runner.done {
                    Button("Relaunch") { runner.relaunch() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Sync \(plan.count) file\(plan.count == 1 ? "" : "s")") { runner.runSync(plan) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.busy)
                    if runner.failed {
                        // the sync could not be done: the launcher can still be opened as it is
                        Button("Open Anyway") { launched = true; openLauncher() }
                    }
                }
                Spacer()
                Button("Collect Logs") { start("collect-logs.sh", []) }
                    .disabled(runner.busy)
            }
        }
    }

    var body: some View {
        Group {
            if !checked {
                ProgressView("Checking the engine…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else if outOfSync {
                syncDialog
            } else {
                installer
            }
        }
        .padding(20)
        .frame(width: 540)
        .animation(.easeInOut(duration: 0.2), value: outOfSync)
        .onAppear { refresh() }
        .confirmationDialog("Remove everything this app installed?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { start("build.sh", ["uninstall"]) }
        } message: {
            Text("Removes the engine, the Wine prefix and the game's files (C:\\ObsidianGames). The downloaded zip stays.")
        }
    }

    /// What the main button says: the engine first, then the game's installer, then nothing while
    /// it runs (it is disabled throughout).
    private var installerTitle: String {
        if runner.busy { return "Installing…" }
        return engineOK ? "Run Installer" : "Install Engine"
    }

    /// The installer: the engine, then the game, then Launch.
    private var installer: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("gamecontroller.fill", "Obsidian Games on Mac",
                   "Sets up a Wine engine and runs the Obsidian Games launcher in it. Unofficial: not made, endorsed or supported by Obsidian Games.")

            StepRow(title: "1. Wine engine",
                    detail: (engineName.isEmpty ? "CrossOver" : engineName)
                        + (engineOK ? " — Installed"
                           : gameOK ? "\nRestores Wine without reinstalling the game."
                           : "\nDownloads, unpacks and patches Wine."),
                    done: engineOK, current: !engineOK)
            StepRow(title: "2. Obsidian Games files",
                    detail: gameOK ? "Installed in C:\\ObsidianGames\\RosOrigin."
                        : (setupFile.map { "\(($0 as NSString).lastPathComponent)\(setupProblem.isEmpty ? "" : " — not accepted")" }
                           ?? "Download the installer zip, then choose it here."),
                    done: gameOK, current: engineOK && !gameOK)

            progressBox(finished: false)

            if !setupProblem.isEmpty {
                // wraps over as many lines as it needs instead of being cut off
                Label(setupProblem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !launchFailure.isEmpty {
                Label(launchFailure, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                // one button, in order: engine, then the game (needs a chosen file), then Launch
                if !engineOK || !gameOK {
                    Button(installerTitle) { runInstaller() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.busy || (engineOK && (setupFile == nil || !setupProblem.isEmpty)))
                    // gone while it installs
                    if engineOK && !runner.busy {
                        Button(choosing ? "Choosing…" : "Choose File…") { choose() }
                    }
                } else {
                    Button(launching ? "Launching…" : (launched ? "Launched" : "Launch")) { launch() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(launching || launched)
                }
                Spacer()
                Button("Uninstall…") { confirmUninstall = true }
                    .disabled(runner.busy || launching || launched)
                Button("Collect Logs") { start("collect-logs.sh", []) }
                    .disabled(runner.busy || launching || launched)
            }
        }
    }
}

/// Whether a chosen folder holds a usable Obsidian Games setup: the setup .exe and the .bin data
/// files that go with it (ROSOrigin-Full-Setup-1.32.exe -> ROSOrigin-Full-Setup-1.32-1.bin, -2.bin,
/// …), numbered without a gap. Says so the moment the file is picked, not when Run Installer is
/// clicked. (build.sh has the same check for paths that did not come through the window.)
enum SetupCheck {
    private static let company = "OBSIDIAN SOFTWARE DEVELOPMENT"

    /// The same for a zip: its size first (build.sh check-zip: only the installer with the full
    /// client is over 9 GB), then what it holds, by name only (nothing is unpacked to look).
    static func problem(inZip zip: URL) -> String {
        let size = Bottle.capture("build.sh", ["check-zip", zip.path]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard size.isEmpty else { return size }
        let list = Bottle.capture("build.sh", ["list-zip", zip.path]).split(separator: "\n").map(String.init)
        guard !list.isEmpty else { return "Not the installer: the zip cannot be read." }
        let names = list.map { ($0 as NSString).lastPathComponent }
        return problem(in: names)
    }

    static func problem(in folder: URL) -> String {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return "Not the installer: the folder cannot be read."
        }
        let why = problem(in: names)
        guard why.isEmpty else { return why }
        // the signer's company, as the setup's signature names it
        let exe = names.first { $0.lowercased().hasSuffix(".exe") && $0.hasPrefix("ROSOrigin-Full-Setup") }!
        guard let bytes = try? Data(contentsOf: folder.appendingPathComponent(exe), options: .mappedIfSafe),
              bytes.range(of: Data(company.utf8)) != nil else {
            return "Not the installer: it is not made by Obsidian Games."
        }
        return ""
    }

    /// The check itself, on the names only. The company check needs the setup on disk, so
    /// `problem(in folder:)` does it after this, and build.sh does it for a zip after unpacking.
    private static func problem(in names: [String]) -> String {
        guard let exe = names.first(where: { $0.lowercased().hasSuffix(".exe") && $0.hasPrefix("ROSOrigin-Full-Setup") }) else {
            return "Not the installer: there is no setup .exe in it."
        }
        let prefix = exe.dropLast(4), bins = Set(names)
        guard bins.contains("\(prefix)-1.bin") else {
            return "Not the installer: it is incomplete. Choose the zip or its whole folder."
        }
        var n = 1
        while bins.contains("\(prefix)-\(n + 1).bin") { n += 1 }
        for i in 1...n where !bins.contains("\(prefix)-\(i).bin") {
            return "Not the installer: part \(i) of it is missing."
        }
        return ""
    }
}

/// The menu bar, minus what this app cannot do: it is the installer or the Out of sync window, the
/// launcher's own window is Wine's. The app menu (with Quit) and Window stay.
final class AppMenu: NSObject, NSApplicationDelegate {
    private static let appMenu = MenuItemList("h", "s", "h", "")
    private static let fileMenu = MenuItemList("n", "w", "Q")
    private static let editMenu = MenuItemList("z", "x", "c", "v", "$", "a", "d", "")
    private static let viewMenu = MenuItemList("'", "b", "f")
    private static let windowMenu = MenuItemList("m", "", "M", "")
    private static let helpMenu = MenuItemList("?", "s")

    /// Removes them. A tick late: SwiftUI installs its menus after this delegate is asked, and
    /// rewrites only what it knows, so the removal would not stick from applicationDidFinishLaunching.
    /// (Again a second later for the items it adds while opening.)
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.prune() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.prune() }
    }

    private func prune() {
        guard let main = NSApp.mainMenu else { return }
        for (title, list) in [("File", Self.fileMenu), ("Edit", Self.editMenu), ("View", Self.viewMenu),
                              ("Window", Self.windowMenu), ("Help", Self.helpMenu)] {
            guard let entry = main.item(withTitle: title), let menu = entry.submenu else { continue }
            list(menu)
            if menu.items.isEmpty {
                main.removeItem(entry)
            } else {
                // SwiftUI leaves the parent disabled while its own items are checked for it
                entry.isEnabled = true; menu.autoenablesItems = false
            }
        }
        if let app = main.items.first?.submenu { Self.appMenu(app) }
    }
}

/// Removes the items of a menu that take one of these keys, by their key equivalent ("w":
/// Command-W, "W": Command-Shift-W, "": the separators).
struct MenuItemList {
    private let keys: Set<String>
    init(_ keys: String...) { self.keys = Set(keys) }
    func callAsFunction(_ menu: NSMenu) {
        for item in menu.items where keys.contains(key(item)) { menu.removeItem(item) }
    }

    /// The key and the modifiers as the set spells them: Shift makes it an upper-case key, Option
    /// and Control get a ! before it, nothing else is in the app's menus.
    private func key(_ item: NSMenuItem) -> String {
        let mask = item.keyEquivalentModifierMask
        var s = ""
        if mask.contains(.option) { s += "!" }
        if mask.contains(.control) { s += "^" }
        return s + (mask.contains(.shift) ? item.keyEquivalent.uppercased() : item.keyEquivalent)
    }
}

@main
struct ObsidianGamesApp: App {
    @NSApplicationDelegateAdaptor(AppMenu.self) private var appMenu

    init() {
        // --arm64 is the experimental runtime. It is checked before the Intel fast path below, which
        // would start the Intel launcher and ignore the flag.
        if CommandLine.arguments.dropFirst().contains("--arm64") { Bottle.launchARM64() }

        // Set up: this app is the launcher from here on, as long as everything in the bottle is
        // this app's: the patched engine files and settings, and the scripts, prebuilt files and
        // icons the bottle's apps hold (sha256). If not (an older version of the app set it up, a file
        // replaced since) the window opens instead: Out of sync, or the installer if there is no
        // engine of this app. No answer from the script (patches == nil) must not keep the
        // launcher from starting.
        if Bottle.installed {
            let status = Bottle.status()
            let plan = AppSync.plan(status)
            if status.patches == nil || (status.patches == "ok" && plan.isEmpty) { Bottle.launchLauncher() }
        }
    }
    var body: some Scene {
        WindowGroup { ContentView() }
            .windowResizability(.contentSize)
    }
}
