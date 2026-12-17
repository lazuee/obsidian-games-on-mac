import SwiftUI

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

/// An error or warning. Only the icon takes the color: red and orange callout text on a light
/// window fall below 4.5:1 contrast.
struct Notice: View {
    let text: String
    var tint: Color = .red
    var body: some View {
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

extension ContentView {
    @ViewBuilder func progressBox(finished: Bool = true) -> some View {
        let progress = runner.progress
        if !progress.phase.isEmpty && (finished || !progress.done || progress.failed) {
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
                    else if runner.busy { ProgressView().progressViewStyle(.linear) }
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

    /// The header every screen shares: icon, title, what it means.
    func header(_ icon: String, _ title: String, _ means: String) -> some View {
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
}
