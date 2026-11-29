import SwiftUI
import MyTimeCore

/// カレンダーの日の表示の上（純正カレンダーと同じ形）：
/// 曜日と日付の週の帯（左右にめくると前後の週。ページ単位で止まる）→ 今日なら Smart HDR。
/// 日付の行は出さない（週の帯と左上の「< 11月」で分かるため）。下へ送ると Smart HDR は1段に畳まれる
struct CalendarDayHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selected: Date
    var now: EpochMs
    /// Smart HDR を出すか（表示と動きの設定）
    var showToday: Bool

    var body: some View {
        let day = model.time.startOfDay(model.time.ms(selected))
        let isToday = model.time.isSameDay(day, now)
        VStack(spacing: 0) {
            PagedWeekStrip(selected: $selected, now: now)
            if isToday && showToday {
                SmartHDR(now: now, folded: router.tabBarHidden)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.94, anchor: .top).combined(with: .opacity)))
            }
            Divider()
        }
        .background(Color(.systemBackground))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: router.tabBarHidden)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.85), value: isToday)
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
