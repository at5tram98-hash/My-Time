import SwiftUI
import MyTimeCore

/// The current day's actions share the calendar's date context. This view is never shown on another date.
struct CalendarTodayFocus: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.myTimeBeta) private var beta
    var now: EpochMs
    @Binding var expanded: Bool
    var showDisclosure = true

    var body: some View {
        let day = model.time.startOfDay(now)
        let events = model.myEvents(from: day, to: model.time.addDays(day, 2))
        let next = nextAction(events: events, tasks: beta ? model.listTasks.filter { $0.specType != .morning || $0.status == .running || ($0.plannedEnd ?? $0.plannedStart ?? now) >= now } : model.listTasks, now: now, time: model.time)
        VStack(spacing: 6) {
            if !showDisclosure {
                HStack { Spacer(); Button("今日の一覧", systemImage: "list.bullet") { router.open(.dayTasks(day)) } }.font(.caption).foregroundStyle(.secondary)
            } else if beta {
                ViewThatFits(in: .horizontal) {
                    HStack { actions(day: day, horizontal: true) }
                    VStack(alignment: .leading, spacing: 0) { actions(day: day, horizontal: false) }
                }
                .foregroundStyle(.secondary)
            } else {
                HStack { actions(day: day, horizontal: true) }.foregroundStyle(.secondary)
            }
            if expanded {
                NowCard(next: next, now: now, occurrences: events)
                    .transition(beta ? .betaReveal : .opacity)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let run = model.morning.active, run.finishedAt == nil {
                            StatusChip(symbol: "sunrise.fill", label: "朝", value: "\(run.doneCount)/\(run.steps.count)", tint: .orange) {
                                router.openTasks(.morningRun)
                            }
                        }
                        let belongings = BelongingsList.leftCount(model: model)
                        if belongings.left > 0 {
                            StatusChip(symbol: "bag", label: "持ち物", value: "残り\(belongings.left)", tint: .brown) { router.openTasks(.belongings) }
                        }
                        if !model.inbox.isEmpty {
                            StatusChip(symbol: "tray", label: "未割当", value: "\(model.inbox.count)", tint: .indigo) { router.open(.inbox) }
                        }
                        StatusChip(symbol: "calendar.badge.exclamationmark", label: "重なりと空き", value: "", tint: .blue) { router.open(.planAssist) }
                    }
                    .padding(.vertical, 2)
                }
                .transition(beta ? .betaReveal : .identity)
            }
        }
    }

    @ViewBuilder
    private func actions(day: EpochMs, horizontal: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
        } label: {
            Label(expanded ? "今日の行動" : "今日の行動を表示", systemImage: expanded ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .frame(minHeight: beta ? 44 : 36)
                .contentTransition(beta ? .symbolEffect(.replace) : .identity)
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "表示中" : "折りたたみ")
        if horizontal { Spacer() }
        Button { router.open(.dayTasks(day)) } label: {
            Label("今日の一覧", systemImage: "list.bullet")
                .font(.caption).frame(minHeight: beta ? 44 : 36)
        }.buttonStyle(.plain)
    }
}
