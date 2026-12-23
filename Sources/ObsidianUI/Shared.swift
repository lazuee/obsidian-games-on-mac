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
    var tint: Color = .red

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

/// One checkbox for each kind of data, with what it holds and its size on disk.
package struct ClearDataList: View {
    let isOn: (DataItem) -> Binding<Bool>
    let disabled: Bool
    @State private var sizes: [DataItem: Int64] = [:]

    package init(isOn: @escaping (DataItem) -> Binding<Bool>, disabled: Bool) {
        self.isOn = isOn
        self.disabled = disabled
    }

    package var body: some View {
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
