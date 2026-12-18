import ObsidianCore
import SwiftUI

/// One checkbox for each kind of data, with what it holds and its size on disk.
struct ClearDataList: View {
    let isOn: (DataItem) -> Binding<Bool>
    let disabled: Bool
    @State private var sizes: [DataItem: Int64] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(DataItem.allCases, id: \.self) { item in
                Toggle(isOn: isOn(item)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title).font(.headline)
                            if let size = sizes[item] {
                                Text(size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : "Empty")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Text(item.detail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        .disabled(disabled)
        .task {
            let locations = Paths.locations
            sizes = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: DataItem.allCases.map { ($0, $0.size(in: locations)) })
            }.value
        }
    }
}

/// Opened in the helper app by the launcher's Clear Data… button. Nothing is removed until Remove.
package struct ClearDataView: View {
    let runner: ClearDataRunner

    package init(runner: ClearDataRunner) { self.runner = runner }

    package var body: some View {
        let window = runner.window
        VStack(alignment: .leading, spacing: 14) {
            header("trash", "Clear Data",
                   "Quit the game first. Remove closes Obsidian Games, then removes what you check.")
            GroupBox {
                ClearDataList(isOn: { item in
                    Binding(get: { runner.window.selection.contains(item) }, set: { _ in runner.send(.toggle(item)) })
                }, disabled: !window.choosing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            if window.progress.phase.isEmpty {
                Text(window.selection.contains(.game)
                     ? "The installer opens afterward." : "Obsidian Games opens again afterward.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            progress(window)
            HStack {
                if window.phase == .failed {
                    Button("Open Obsidian Games") { runner.send(.reopen) }.keyboardShortcut(.defaultAction)
                    Spacer()
                    Button("Quit") { runner.send(.cancel) }
                } else {
                    Button("Cancel") { runner.send(.cancel) }
                        .keyboardShortcut(.cancelAction)
                        .disabled(!window.choosing)
                    Spacer()
                    Button("Remove", role: .destructive) { runner.send(.clear) }
                        .disabled(!window.canClear)
                }
            }
        }
        .padding(20)
        .frame(width: 540)
        .task { NSApp.activate() }
    }

    @ViewBuilder private func progress(_ window: ClearDataWindow) -> some View {
        let progress = window.progress
        if !progress.phase.isEmpty {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(progress.phase).font(.headline)
                    if window.phase == .closing || window.phase == .clearing {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if !progress.step.isEmpty { Text(progress.step).font(.callout).foregroundStyle(.secondary) }
                    if !progress.warning.isEmpty { Notice(text: progress.warning, tint: .orange) }
                    if progress.failed { Notice(text: progress.problem) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
    }
}

/// The installer's Uninstall…: the same choices, starting from what Uninstall always removed.
package struct UninstallSheet: View {
    let remove: (Set<DataItem>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = DataItem.uninstall

    package init(remove: @escaping (Set<DataItem>) -> Void) { self.remove = remove }

    package var body: some View {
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
