import ObsidianCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let runner: Runner
    @State private var confirmUninstall = false
    @State private var choosing = false

    private var engineOK: Bool { runner.status?.engine == true }
    private var gameOK: Bool { runner.status?.game == true }
    private var outOfSync: Bool { runner.status?.needsSync == true }
    private var changes: [String] { runner.status?.unpatched ?? [] }
    private var engineName: String {
        guard let status = runner.status else { return "" }
        return [status.title, status.name].joined(separator: ", ")
    }

    private func runInstaller() {
        if !engineOK { runner.start(.engine) }
        else if let file = runner.setupFile { runner.start(.game(file)) }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.message = "Choose the downloaded installer zip, its extracted folder, or ROSOrigin-Full-Setup….exe"
        panel.allowedContentTypes = [UTType.zip, UTType(filenameExtension: "exe"), .folder].compactMap { $0 }
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        choosing = true
        if panel.runModal() == .OK, let url = panel.url { runner.pick(url) }
        choosing = false
    }

    private var syncDialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("arrow.triangle.2.circlepath", "Out of sync",
                   "Sync updates Wine and the launcher without downloading anything. Your game, data and settings stay in place.")

            if runner.wineRunning && !runner.busy {
                Label("Obsidian Games or Wine is still running. Sync closes it first.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Files and settings to update").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.bottom, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(changes, id: \.self) { file in
                                Text(file)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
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
                if runner.synced {
                    Button("Relaunch") { runner.relaunch() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.working)
                } else {
                    Button("Sync \(changes.count) item\(changes.count == 1 ? "" : "s")") { runner.start(.sync) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.working)
                    if runner.failed {
                        Button("Open Anyway") { runner.launch() }.disabled(runner.working)
                    }
                }
                Spacer()
                Button("Collect Logs") { runner.start(.collectLogs) }
                    .disabled(runner.working)
            }
        }
    }

    var body: some View {
        Group {
            if runner.status == nil && runner.failed {
                progressBox()
            } else if runner.status == nil {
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
        .task { await runner.findDownload() }
        .confirmationDialog("Remove everything this app installed?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { runner.start(.uninstall) }
        } message: {
            Text("Removes the engine, the Wine prefix and the game's files (C:\\ObsidianGames). The downloaded zip stays.")
        }
    }

    private var installerTitle: String {
        if runner.busy { return "Installing…" }
        if engineOK && runner.checkingSetup { return "Checking…" }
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
                        : (runner.setupFile.map { "\($0.lastPathComponent)\(runner.setupProblem.isEmpty ? "" : " — not accepted")" }
                           ?? "Download the installer zip, then choose it here."),
                    done: gameOK, current: engineOK && !gameOK)

            progressBox(finished: runner.showResult)

            if !runner.setupProblem.isEmpty {
                // wraps over as many lines as it needs instead of being cut off
                Label(runner.setupProblem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !runner.launchFailure.isEmpty {
                Label(runner.launchFailure, systemImage: "exclamationmark.triangle.fill")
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
                        .disabled(runner.busy || (engineOK && (runner.checkingSetup || runner.setupFile == nil || !runner.setupProblem.isEmpty)))
                    // gone while it installs
                    if engineOK && !runner.busy {
                        Button(choosing ? "Choosing…" : "Choose File…") { choose() }
                    }
                } else {
                    Button(runner.launching ? "Launching…" : (runner.launched ? "Launched" : "Launch")) { runner.launch() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.working)
                }
                Spacer()
                Button("Uninstall…") { confirmUninstall = true }
                    .disabled(runner.working)
                Button("Collect Logs") { runner.start(.collectLogs) }
                    .disabled(runner.working)
            }
        }
    }
}
