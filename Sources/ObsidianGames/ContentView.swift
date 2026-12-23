import ObsidianCore
import ObsidianUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let runner: Runner
    @State private var confirmUninstall = false
    @State private var choosing = false

    func choose() {
        let panel = NSOpenPanel()
        panel.message = "Choose the downloaded installer zip, its extracted folder, or ROSOrigin-Full-Setup….exe"
        panel.allowedContentTypes = [UTType.zip, UTType(filenameExtension: "exe"), .folder].compactMap { $0 }
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        choosing = true
        if panel.runModal() == .OK, let url = panel.url { runner.send(.picked(url)) }
        choosing = false
    }

    private func run(_ command: InstallerScreen.Command) {
        switch command {
        case .start(let action): runner.send(.start(action))
        case .launch: runner.send(.launch)
        case .relaunch: runner.send(.relaunch)
        case .choose: choose()
        case .uninstall: confirmUninstall = true
        }
    }

    private func button(_ model: InstallerScreen.Button) -> some View {
        Button(model.command == .choose && choosing ? "Choosing…" : model.title) {
            if let command = model.command { run(command) }
        }
        .disabled(!model.enabled)
    }

    private func buttons(_ screen: InstallerScreen) -> some View {
        HStack {
            if let primary = screen.primary { button(primary).keyboardShortcut(.defaultAction) }
            if let secondary = screen.secondary { button(secondary) }
            Spacer()
            ForEach(screen.trailing, id: \.title) { button($0) }
        }
    }

    private func notices(_ screen: InstallerScreen) -> some View {
        ForEach(Array(screen.notices.enumerated()), id: \.offset) {
            Notice(text: $0.element.text, tint: $0.element.warning ? .orange : .red)
        }
    }

    private func syncDialog(_ screen: InstallerScreen) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header("arrow.triangle.2.circlepath", "Out of sync",
                   "Sync updates Wine and the launcher without downloading anything. Your game, data and settings stay in place.")

            notices(screen)

            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Files and settings to update").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.bottom, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(screen.changes, id: \.self) { file in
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

            progressBox(screen)
            buttons(screen)
        }
    }

    var body: some View {
        let screen = runner.screen
        Group {
            switch screen.kind {
            case .failedToCheck: progressBox(screen)
            case .checking:
                ProgressView("Checking the engine…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            case .outOfSync: syncDialog(screen)
            case .installer: installer(screen)
            }
        }
        .padding(20)
        .frame(width: 540)
        .animation(.easeInOut(duration: 0.2), value: screen.kind == .outOfSync)
        .task { runner.send(.appeared) }
        .sheet(isPresented: $confirmUninstall) {
            UninstallSheet { runner.send(.start(.clearData($0))) }
        }
    }

    /// The installer: the engine, then the game, then Launch.
    private func installer(_ screen: InstallerScreen) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header("gamecontroller.fill", "Obsidian Games on Mac",
                   "Sets up a Wine engine and runs the Obsidian Games launcher in it. Unofficial: not made, endorsed or supported by Obsidian Games.")

            ForEach(screen.steps, id: \.title) {
                StepRow(title: $0.title, detail: $0.detail, done: $0.done, current: $0.current)
            }

            progressBox(screen)
            notices(screen)
            buttons(screen)
        }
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
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        // VoiceOver hears the state the icon shows only by shape and color
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Done" : current ? "Next step" : "Not started")
    }
}

extension ContentView {
    @ViewBuilder func progressBox(_ screen: InstallerScreen) -> some View {
        if let progress = screen.progress {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        // the phase beside it already says Done or Failed
                        Group {
                            if progress.failed {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            } else if progress.done {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                        }
                        .accessibilityHidden(true)
                        Text(progress.phase).font(.headline)
                        Spacer()
                    }
                    if let f = progress.fraction { ProgressView(value: f) }
                    else if screen.busy { ProgressView().progressViewStyle(.linear) }
                    if !progress.step.isEmpty { Text(progress.step).font(.callout).foregroundStyle(.secondary) }
                    if !progress.warning.isEmpty && !progress.failed { Notice(text: progress.warning, tint: .orange) }
                    if progress.failed && !progress.problem.isEmpty {
                        // wraps inside the box instead of drawing one long line over its edges
                        Text(progress.problem).font(.callout)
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
}

/// Uninstall…: what Clear Data offers, starting from what Uninstall always removed.
struct UninstallSheet: View {
    let remove: (Set<DataItem>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = DataItem.uninstall

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("trash", "Uninstall", "Choose what to remove. Downloaded installer zips stay where they are.")
            GroupBox {
                ClearDataList(isOn: { item in
                    Binding(get: { selection.contains(item) },
                            set: { if $0 { selection.insert(item) } else { selection.remove(item) } })
                }, disabled: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Remove", role: .destructive) {
                    dismiss()
                    remove(selection)
                }
                .disabled(selection.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
