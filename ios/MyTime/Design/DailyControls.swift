import SwiftUI
import MyTimeCore

struct DailyRow: View {
    var title: String
    var icon: String
    var detail: String? = nil
    var value: String? = nil
    var tint: Color = .accentColor
    var arrow = false

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            RowIcon(symbol: icon, tint: tint)
                .contentTransition(.symbolEffect(.replace))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    trailing
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    trailing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if arrow {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 5)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .betaAnimation(value: icon)
        .betaAnimation(value: detail)
        .betaAnimation(value: value)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.body).foregroundStyle(.primary)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if let value {
            Text(value).font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DailyAction: View {
    var title: String
    var symbol: String
    var tint: Color
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let background: Color = tint == .teal ? Color(hex: "#08786E") : tint
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(enabled ? .white : .secondary)
                .background(enabled ? AnyShapeStyle(background.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle())
        .betaAnimation(value: title)
        .betaAnimation(value: enabled)
    }
}

struct DailyProgress: View {
    var done: Int
    var total: Int
    var tint: Color
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            LabeledContent(title, value: "\(done) / \(total)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            ProgressView(value: Double(done), total: Double(max(1, total))).tint(tint)
        }
        .accessibilityElement(children: .combine)
        .betaAnimation(.smooth(duration: 0.34), value: done)
        .betaAnimation(value: total)
    }
}

extension MTTask {
    func displayTitle(beta: Bool) -> String {
        guard specType == .morning else { return title }
        return beta ? "朝" : MorningMerge.title(title)
    }
}
