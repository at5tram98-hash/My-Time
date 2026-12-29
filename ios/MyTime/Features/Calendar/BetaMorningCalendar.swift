import SwiftUI
import MyTimeCore

struct CalendarTimeJump: Equatable {
    let minute: Int
    let id = UUID()
}

struct MorningCalendarEntry {
    let plan: MorningPlan?
    let task: MTTask?
    let run: MorningRun?
    let issue: MorningPlanningIssue?
    let skipped: Bool
    let historical: Bool
    let alarms: [Checkpoint]

    var preparation: EpochMs? { run?.startedAt ?? task?.actualStart ?? task?.plannedStart ?? plan?.start }
    func status(at now: EpochMs) -> String {
        if run?.finishedAt != nil || task?.isDone == true { return "実績あり" }
        if run?.cancelledAt != nil { return "中断" }
        if run?.pausedAt != nil || task?.status == .paused { return "一時停止" }
        if run != nil || task?.status == .running { return "準備中" }
        if skipped && task == nil { return "自動配置をスキップ" }
        if let start = preparation {
            if historical { return "記録なし" }
            return start <= now ? "未開始" : "予定"
        }
        if historical { return "記録なし" }
        return "時間を設定"
    }
}

extension AppModel {
    func calendarMorning(on day: EpochMs) -> MorningCalendarEntry {
        let day = time.startOfDay(day)
        let skipped = repo.isAutoMorningSkipped(day: day, time: time)
        let dayTasks = tasks.filter {
            $0.specType == .morning && !$0.isArchived &&
            ($0.actualStart ?? $0.plannedStart).map { time.isSameDay($0, day) } == true
        }
        let source = dayTasks.sorted {
            ($0.isAutoMorning ? 1 : 0, $0.plannedStart ?? 0, $0.id) < ($1.isAutoMorning ? 1 : 0, $1.plannedStart ?? 0, $1.id)
        }.first
        var runs = morning.history
        if let active = morning.active { runs.append(active) }
        let dayRuns = runs.filter { $0.cancelledAt == nil && time.isSameDay($0.startedAt, day) }
        let run = dayRuns.first { $0.id == morning.active?.id }
            ?? source.flatMap { task in dayRuns.first { $0.taskID == task.id } }
            ?? dayRuns.max { $0.startedAt < $1.startedAt }
        let planning = morningPlanning(on: day)
        let manual = morning.alarms.filter {
            $0.enabled && ($0.weekdays.isEmpty || $0.weekdays.contains(time.weekday(day)))
        }.compactMap { alarm -> EpochMs? in
            guard let date = time.calendar.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: time.date(day)),
                  time.isSameDay(time.ms(date), day)
            else { return nil }
            return time.ms(date)
        }
        let auto = autoWakeAlarms.lazy.filter { self.time.isSameDay($0.at, day) }.map(\.at)
        let alarms = Set(manual + Array(auto)).sorted().map {
            Checkpoint(id: "beta-wake-\($0)", title: "起床", at: $0)
        }
        let historical = day < time.startOfDay(now)
        return MorningCalendarEntry(plan: skipped || historical ? nil : planning.plan, task: source, run: run,
                                    issue: planning.issue, skipped: skipped, historical: historical, alarms: alarms)
    }
}

struct BetaMorningStrip: View {
    @Environment(AppModel.self) private var model
    let entry: MorningCalendarEntry
    let day: EpochMs
    let now: EpochMs
    let jump: (EpochMs) -> Void
    @State private var show = false

    var body: some View {
        Button {
            show = true
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 4)
                    detail
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    detail
                }
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(BetaPressStyle())
        .accessibilityIdentifier("beta.calendar.morning")
        .accessibilityHint("起床から到着までの時刻を確認します")
        .sheet(isPresented: $show) {
            BetaMorningSheet(entry: entry, day: day, jump: jump)
        }
        .betaAnimation(value: day)
    }

    private var heading: some View {
        Label("朝", systemImage: "sun.horizon.fill").labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var detail: some View {
        Group {
            if let time = entry.preparation {
                Text("\(model.hm(time)) · \(entry.status(at: now))")
            } else {
                Text(entry.status(at: now))
            }
        }
        .font(.caption.weight(.medium))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .contentTransition(.numericText())
        .betaAnimation(value: entry.preparation)
        .betaAnimation(value: entry.status(at: now))
    }
}

private struct BetaMorningSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var alarmsExpanded = false
    let entry: MorningCalendarEntry
    let day: EpochMs
    let jump: (EpochMs) -> Void

    struct Stage: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let at: EpochMs
        var note: String?
        var tint: Color = .orange
    }

    private var stages: [Stage] {
        var result: [Stage] = []
        if let first = entry.alarms.first {
            result.append(.init(id: "wake", title: "起床", symbol: "alarm.fill", at: first.at,
                                note: entry.alarms.count > 1 ? "アラーム \(entry.alarms.count)件" : nil))
        }
        if let preparation = entry.preparation {
            result.append(.init(id: "prep", title: "準備開始", symbol: "sunrise.fill", at: preparation,
                                note: entry.run == nil && entry.task?.actualStart == nil ? entry.status(at: model.now) : "実績"))
        }
        if let run = entry.run, let end = run.finishedAt {
            result.append(.init(id: "done", title: "準備完了", symbol: "checkmark.circle.fill", at: end, note: "実績", tint: .teal))
        } else if let at = entry.task?.actualEnd, entry.task?.isDone == true {
            result.append(.init(id: "done", title: "準備完了", symbol: "checkmark.circle.fill", at: at, note: "実績", tint: .teal))
        }
        if let plan = entry.plan {
            let plannedEnd = entry.task?.plannedEnd ?? plan.end
            if plannedEnd <= plan.leaveAt && entry.run?.finishedAt == nil && entry.task?.isDone != true {
                result.append(.init(id: "bag", title: "持ち物チェック", symbol: "bag.fill", at: plannedEnd,
                                    note: "目安 \(plan.belongingsMinutes)分", tint: .brown))
            }
            if (plan.anchor.travelMinutes ?? 0) > 0, plan.leaveAt < plan.anchor.start {
                result.append(.init(id: "leave", title: "出発の目安", symbol: "location.fill", at: plan.leaveAt,
                                    note: "移動 \(plan.anchor.travelMinutes ?? 0)分", tint: .blue))
            }
            result.append(.init(id: "arrive", title: plan.anchor.title, symbol: "calendar",
                                at: plan.anchor.start, note: "最初の予定・タスク", tint: .indigo))
        }
        return result.filter { model.time.isSameDay($0.at, day) }.sorted { $0.at < $1.at }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if stages.isEmpty {
                        ContentUnavailableView("朝の時刻が未設定です", systemImage: "sun.horizon",
                                               description: Text(emptyMessage))
                    }
                    ForEach(stages) { item in
                        stageRow(item)
                    }
                } header: { Text(model.dayTitle(day)) }
                if let current = stages.first(where: { $0.id == selected }) {
                    Section {
                        Button("カレンダーで\(model.hm(current.at))を表示", systemImage: "arrow.up.forward.app") {
                            jump(current.at)
                            dismiss()
                        }
                        .accessibilityIdentifier("beta.calendar.jump")
                        .frame(minHeight: 44)
                    }
                    .transition(.betaReveal)
                }
                if entry.alarms.count > 1 {
                    DisclosureGroup("すべての起床アラーム", isExpanded: $alarmsExpanded) {
                        ForEach(entry.alarms) { alarm in
                            Text(model.hm(alarm.at)).monospacedDigit()
                        }
                    }
                    .betaAnimation(value: alarmsExpanded)
                }
                if let plan = entry.plan, plan.bufferMinutes > 0, entry.run?.finishedAt == nil {
                    Label("準備後のゆとり \(plan.bufferMinutes)分", systemImage: "hourglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    dismiss()
                    router.openTasks(entry.run?.id == model.morning.active?.id && model.morning.active != nil ? .morningRun : .morning)
                } label: { DailyRow(title: "朝を開く", icon: "sun.horizon", tint: .orange, arrow: true) }
                .buttonStyle(.plain)
            }
            .betaAnimation(.snappy(duration: 0.3), value: selected)
            .navigationTitle("朝")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { dismiss() } }
            .accessibilityIdentifier("beta.calendar.morningSheet")
            .sensoryFeedback(.selection, trigger: selected)
        }
    }

    private var emptyMessage: String {
        if entry.skipped { return "この日は朝の自動配置をスキップしています。" }
        if entry.historical { return "この日の準備の実績はありません。" }
        return entry.issue?.message ?? "朝の設定を確認してください。"
    }

    private func stageRow(_ item: Stage) -> some View {
        Button {
            selected = selected == item.id ? nil : item.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.symbol)
                    .foregroundStyle(item.tint)
                    .frame(width: 30, height: 32)
                    .background(item.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                    .scaleEffect(selected == item.id ? 1.1 : 1)
                    .betaAnimation(.snappy(duration: 0.24), value: selected == item.id)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let note = item.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                Text(model.hm(item.at)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("beta.calendar.stage.\(item.id)")
        .accessibilityAddTraits(selected == item.id ? .isSelected : [])
        .listRowBackground(selected == item.id ? item.tint.opacity(0.11) : Color(.secondarySystemGroupedBackground))
    }
}

func betaCalendarSpans(_ task: MTTask, day: EpochMs, now: EpochMs, time: DomainTime) -> [TaskTimeSpan] {
    let spans = taskTimeSpans(task, now: now)
    guard task.specType == .morning, let actual = spans.first(where: { $0.source == .actual }),
          time.overlapsDay(actual.start, max(actual.end, actual.start + MINUTE), day: day)
    else { return spans }
    return [actual]
}

struct BetaCalendarDayControls: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    let day: EpochMs
    let now: EpochMs
    let entry: MorningCalendarEntry
    @Binding var selected: Date
    let showActions: Bool
    let jump: (EpochMs) -> Void
    @State private var actionExpanded = false

    var body: some View {
        VStack(spacing: 3) {
            WeekStrip(selected: $selected, compact: true)
                .transition(.betaReveal)
            HStack(spacing: 6) {
                BetaMorningStrip(entry: entry, day: day, now: now, jump: jump)
                if showActions {
                    Button {
                        if model.time.isSameDay(day, now) { actionExpanded.toggle() }
                        else { router.open(.dayTasks(day)) }
                    } label: {
                        Image(systemName: actionExpanded ? "chevron.up" : "list.bullet")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 46, height: 44)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(BetaPressStyle())
                    .accessibilityLabel(model.time.isSameDay(day, now) ? "今日の行動" : "この日の一覧")
                    .accessibilityValue(actionExpanded ? "表示中" : "")
                    .transition(.betaReveal)
                }
            }
            .betaAnimation(value: showActions)
            if showActions && actionExpanded && model.time.isSameDay(day, now) {
                CalendarTodayFocus(now: now, expanded: $actionExpanded, showDisclosure: false)
                .transition(.betaReveal)
            }
        }
        .onChange(of: day) { actionExpanded = false }
        .betaAnimation(.smooth(duration: 0.29), value: actionExpanded)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

}
