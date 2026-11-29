import SwiftUI
import MyTimeCore

/// カレンダーの日の表示の上（純正カレンダーと同じ形）：
/// 曜日と日付の週の帯（左右にめくると前後の週。指に吸い付いてページ単位で止まる）→ 細い線 →
/// 「2026年11月29日・日曜日」→ 今日なら「いま・次」の1行（下へ送ると畳まれ、上へ戻すと開く）
struct CalendarDayHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selected: Date
    var now: EpochMs
    /// 今日の「いま・次」の行を出すか（表示と動きの設定）
    var showToday: Bool

    var body: some View {
        let day = model.time.startOfDay(model.time.ms(selected))
        let isToday = model.time.isSameDay(day, now)
        VStack(spacing: 0) {
            PagedWeekStrip(selected: $selected, now: now)
            Divider()
            dateLine(day: day, isToday: isToday)
            if isToday && showToday && !router.tabBarHidden {
                todayRow(now: now)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .push(from: .top).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)))
            }
            Divider()
        }
        .clipped()
        .background(Color(.systemBackground))
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: router.tabBarHidden)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isToday)
    }

    /// 「2026年11月29日・日曜日」。今日は前に赤い「今日」。日を変えると数字だけが入れ替わる
    private func dateLine(day: EpochMs, isToday: Bool) -> some View {
        let date = model.time.date(day)
        let tasks = tasksForDay(model.tasks, day: day, time: model.time)
        let left = tasks.filter { !$0.isDone }.count
        return HStack(spacing: 8) {
            if isToday {
                Text("今日").font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.red))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Text(date.formatted(.dateTime.year().month().day()) + "・" + date.formatted(.dateTime.weekday(.wide)))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.8)
            // この日のタスクの残り（押すとタスクタブの「今日」へ。今日以外はその日の一覧）
            if !tasks.isEmpty {
                Button {
                    if isToday { router.openTaskFilter("今日") } else { router.calendarAgendaRequest += 1 }
                } label: {
                    Label(left == 0 ? "完了" : "タスク\(left)", systemImage: left == 0 ? "checkmark.circle.fill" : "checklist")
                        .labelStyle(CompactLabel())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(left == 0 ? Color.green : Color.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                        .contentTransition(.numericText())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(left == 0 ? "この日のタスクはすべて完了" : "この日のタスク 残り\(left)件")
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .animation(reduceMotion ? nil : .snappy, value: day)
        .animation(reduceMotion ? nil : .snappy, value: left)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    /// 今日の「いま・次」：次の予定・実行中のタスク・出発を1行で（右にあと何分・開始・完了）
    private func todayRow(now: EpochMs) -> some View {
        let d0 = model.time.startOfDay(now)
        let events = model.myEvents(from: d0, to: model.time.addDays(d0, 2))
        let next = nextAction(events: events, tasks: model.tasks, now: now, time: model.time)
        return NowCard(next: next, now: now, occurrences: events, compact: true)
            .id(next.kind == .free ? "free" : (next.taskId ?? next.eventId ?? next.title))
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: next.taskId ?? next.eventId ?? next.title)
    }
}

/// 週の帯（純正カレンダーと同じ）：曜日の行と日付。選んだ日は塗りの円（今日は赤）、今日は赤い数字。
/// 左右になぞると1週ずつページでめくれ、めくった先の同じ曜日を選ぶ
struct PagedWeekStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selected: Date
    var now: EpochMs
    /// 表示している週（今週を 0 とした番号）
    @State private var page: Int?
    private let range = -260...260

    var body: some View {
        let day = model.time.startOfDay(model.time.ms(selected))
        let thisWeek = weekStart(model.time.startOfDay(now))
        VStack(spacing: 2) {
            // 曜日の行（めくっても動かない）
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(DomainTime.weekdayJa[i]).font(.caption2.weight(.semibold))
                        .foregroundStyle(i == 0 || i == 6 ? Color.secondary.opacity(0.7) : .secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .accessibilityHidden(true)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(range, id: \.self) { w in
                        weekRow(start: model.time.addDays(thisWeek, w * 7), selectedDay: day)
                            .containerRelativeFrame(.horizontal)
                            .id(w)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .frame(height: 46)
        }
        .padding(.top, 2).padding(.bottom, 6)
        .onAppear { page = weekIndex(of: day, thisWeek: thisWeek) }
        // 日が変わったら（今日へ・月から開いた等）その週へめくる
        .onChange(of: day) { _, d in
            let w = weekIndex(of: d, thisWeek: thisWeek)
            if w != page { withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { page = w } }
        }
        // めくり終えたら、その週の同じ曜日を選ぶ
        .onChange(of: page) { _, w in
            guard let w, w != weekIndex(of: day, thisWeek: thisWeek) else { return }
            let target = model.time.addDays(model.time.addDays(thisWeek, w * 7), model.time.weekday(day))
            withAnimation(reduceMotion ? nil : .snappy) { selected = model.time.date(target) }
        }
        .sensoryFeedback(.selection, trigger: day)
        .accessibilityAction(named: "前の週") { selected = model.time.date(model.time.addDays(day, -7)) }
        .accessibilityAction(named: "次の週") { selected = model.time.date(model.time.addDays(day, 7)) }
    }

    private func weekStart(_ d: EpochMs) -> EpochMs { model.time.addDays(d, -model.time.weekday(d)) }
    private func weekIndex(of d: EpochMs, thisWeek: EpochMs) -> Int {
        Int(((Double(weekStart(d) - thisWeek) / Double(DAY)) / 7).rounded())
    }

    private func weekRow(start: EpochMs, selectedDay: EpochMs) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                let d = model.time.addDays(start, i)
                let on = d == selectedDay
                let today = model.time.isSameDay(d, now)
                let weekend = i == 0 || i == 6
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { selected = model.time.date(d) }
                } label: {
                    VStack(spacing: 2) {
                        Text("\(model.time.calendar.component(.day, from: model.time.date(d)))")
                            .font(.title3.weight(on || today ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(on ? (today ? Color.white : Color(.systemBackground)) : today ? Color.red : weekend ? Color.secondary : Color.primary)
                            .frame(width: 38, height: 38)
                            .background {
                                if on {
                                    Circle().fill(today ? Color.red : Color.primary)
                                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                                }
                            }
                        // 予定のある日の小さな点（選んだ日は出さない）
                        Circle().fill(Color.secondary.opacity(hasItems(d) && !on ? 0.7 : 0)).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.time.dayLabel(d) + (today ? "、今日" : ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selectedDay)
    }

    private func hasItems(_ d: EpochMs) -> Bool {
        !model.visibleEvents(from: d, to: model.time.addDays(d, 1)).isEmpty
    }
}
