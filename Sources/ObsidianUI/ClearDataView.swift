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
