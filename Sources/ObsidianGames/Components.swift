import ObsidianCore
import ObsidianUI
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
