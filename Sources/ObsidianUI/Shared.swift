import ObsidianCore
import SwiftUI

/// The header every screen shares: icon, title, what it means.
package func header(_ icon: String, _ title: String, _ means: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
        Image(systemName: icon)
            .font(.system(size: 22))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(RoundedRectangle(cornerRadius: 9).fill(.tint))
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text(means).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
    }
}

/// An error or warning. Only the icon takes the color: red and orange callout text on a light
/// window fall below 4.5:1 contrast.
package struct Notice: View {
    let text: String
    let tint: Color

    package init(text: String, tint: Color = .red) {
        self.text = text
        self.tint = tint
    }

    package var body: some View {
        Label {
            // wraps over as many lines as it needs instead of being cut off
            Text(text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(tint)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What an action is doing, then how it ended.
package struct ProgressBox: View {
    let progress: InstallProgress
    /// Show activity when there is no fraction.
    let busy: Bool

    package init(_ progress: InstallProgress, busy: Bool) {
        self.progress = progress
        self.busy = busy
    }

    package var body: some View {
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
                else if busy { ProgressView().progressViewStyle(.linear) }
                if !progress.step.isEmpty { Text(progress.step).font(.callout).foregroundStyle(.secondary) }
                if progress.failed {
                    // wraps inside the box instead of drawing one long line over its edges
                    Text(progress.problem).font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !progress.warning.isEmpty {
                    Notice(text: progress.warning, tint: .orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}

/// One checkbox for each kind of data, with what it holds and its size on disk.
package struct ClearDataList: View {
    let isOn: (DataItem) -> Binding<Bool>
    @State private var sizes: [DataItem: Int64] = [:]

    package init(isOn: @escaping (DataItem) -> Binding<Bool>) { self.isOn = isOn }

    package var body: some View {
        GroupBox {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
        .task {
            let locations = Paths.locations
            sizes = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: DataItem.allCases.map { ($0, $0.size(in: locations)) })
            }.value
        }
    }
}
