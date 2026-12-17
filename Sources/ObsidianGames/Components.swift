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
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct ErrorLabel: View {
    let text: String
    var body: some View {
        // wraps over as many lines as it needs instead of being cut off
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout).foregroundStyle(.red)
            .textSelection(.enabled)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ContentView {
    @ViewBuilder func progressBox(finished: Bool = true) -> some View {
        if !runner.phase.isEmpty && (finished || !runner.done || runner.failed) {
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
    func header(_ icon: String, _ title: String, _ means: String) -> some View {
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
}
