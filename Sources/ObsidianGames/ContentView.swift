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

            if runner.engines.count > 1 {
                Picker("Wine engine", selection: Binding(get: { runner.screen.engineID }, set: { runner.choose(engine: $0) })) {
                    ForEach(runner.engines, id: \.id) { Text($0.choiceTitle).tag($0.id) }
                }
                .disabled(!screen.canChooseEngine)
            }

            ForEach(screen.steps, id: \.title) {
                StepRow(title: $0.title, detail: $0.detail, done: $0.done, current: $0.current)
            }

            progressBox(screen)
            notices(screen)
            buttons(screen)
        }
    }
}
