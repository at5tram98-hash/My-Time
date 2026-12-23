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
        // 週の帯だけ（日を変えても高さは変わらない。Smart HDR は日の中身と一緒にすべる）
        VStack(spacing: 0) {
            PagedWeekStrip(selected: $selected, now: now)
            Divider()
        }
        .background(Color(.systemBackground))
    }
}

/// 週の帯（純正カレンダーと同じ）：曜日の行と日付。選んだ日は塗りの円（今日は赤）、今日は赤い数字。
/// 左右になぞると1週ずつページでめくれ、めくった先の同じ曜日を選ぶ
struct PagedWeekStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selected: Date
    var now: EpochMs
    /// 表示している週（今週を 0 とした番号）
    @State private var page: Int?
    /// 週の番号の基準（開いたときの今週）。日付が週をまたいでも番号と中身がずれないよう固定する
    @State private var anchor: EpochMs?
    @Namespace private var pick
    private let range = -260...260

    var body: some View {
        let day = model.time.startOfDay(model.time.ms(selected))
        let thisWeek = anchor ?? weekStart(model.time.startOfDay(now))
        VStack(spacing: 2) {
            // 曜日の行（めくっても動かない）
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(DomainTime.weekdayJa[i]).font(.caption2.weight(.semibold))
                        // 日曜は赤、土曜は青（月の表示とそろえる）
                        .foregroundStyle(i == 0 ? Color.red.opacity(0.75) : i == 6 ? Color.blue.opacity(0.75) : .secondary)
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
            .modifier(PageSettled(page: page) { pickPage() })
            .frame(height: 46)
            // めくる位置が決まるまでは出さない（はじめに別の週が一瞬見えるのを防ぐ）
            .opacity(page == nil ? 0 : 1)
        }
        .padding(.top, 2).padding(.bottom, 6)
        .onAppear {
            if anchor == nil { anchor = thisWeek }
            page = weekIndex(of: day, thisWeek: thisWeek)
        }
        // 日が変わったら（今日へ・月から開いた等）その週へめくる
        .onChange(of: day) { _, d in
            let w = weekIndex(of: d, thisWeek: thisWeek)
            if w != page { withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { page = w } }
        }
        .sensoryFeedback(.selection, trigger: day)
        .accessibilityAction(named: "前の週") { selected = model.time.date(model.time.addDays(day, -7)) }
        .accessibilityAction(named: "次の週") { selected = model.time.date(model.time.addDays(day, 7)) }
    }

    /// めくり終えたら、その週の同じ曜日を選ぶ（指を付けたままの途中では変えない）
    private func pickPage() {
        guard let w = page else { return }
        let day = model.time.startOfDay(model.time.ms(selected))
        let thisWeek = anchor ?? weekStart(model.time.startOfDay(now))
        guard w != weekIndex(of: day, thisWeek: thisWeek) else { return }
        let target = model.time.addDays(model.time.addDays(thisWeek, w * 7), model.time.weekday(day))
        withAnimation(reduceMotion ? nil : .snappy) { selected = model.time.date(target) }
    }

    private func weekStart(_ d: EpochMs) -> EpochMs { model.time.addDays(d, -model.time.weekday(d)) }
    private func weekIndex(of d: EpochMs, thisWeek: EpochMs) -> Int {
        Int(((Double(weekStart(d) - thisWeek) / Double(DAY)) / 7).rounded())
    }

    private func weekRow(start: EpochMs, selectedDay: EpochMs) -> some View {
        // 予定のある日：1週分を1回で調べる（日ごとに7回調べると、めくるたびに重くなる）
        let busy = Set(model.visibleEvents(from: start, to: model.time.addDays(start, 7)).flatMap { o in
            (0..<7).map { model.time.addDays(start, $0) }.filter { d in o.start < model.time.addDays(d, 1) && o.end > d }
        })
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                let d = model.time.addDays(start, i)
                let on = d == selectedDay
                let today = model.time.isSameDay(d, now)
                let weekend = i == 0 || i == 6
                DayPressButton {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { selected = model.time.date(d) }
                } onHold: { router.open(.dashboard(d)) } label: {
                    VStack(spacing: 2) {
                        Text("\(model.time.calendar.component(.day, from: model.time.date(d)))")
                            .font(.title3.weight(on || today ? .semibold : .regular)).monospacedDigit()
                            // 過ぎた日は薄く（今日から先が目に入る）
                            .foregroundStyle(on ? AnyShapeStyle(today ? Color.white : Color(.systemBackground)) : today ? AnyShapeStyle(Color.red) : d < model.time.startOfDay(now) ? AnyShapeStyle(.tertiary) : weekend ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                            .frame(width: 38, height: 38)
                            .background {
                                if on {
                                    // 選んだ印は、日から日へすべって動く
                                    Circle().fill(today ? Color.red : Color.primary)
                                        .matchedGeometryEffect(id: "pick", in: pick)
                                }
                            }
                            // 選んだ瞬間に数字が小さくはねる
                            .scaleEffect(on ? 1 : 0.96)
                        // 予定のある日の小さな点（選んだ日は出さない）
                        Circle().fill(Color.secondary.opacity(busy.contains(d) && !on ? 0.7 : 0)).frame(width: 4, height: 4)
                            .scaleEffect(busy.contains(d) && !on ? 1 : 0.2)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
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

/// 横のスクロールが止まったときだけ知らせる。iOS 17 は止まったことが分からないので、位置が変わってから少し待つ
private struct PageSettled: ViewModifier {
    var page: Int?
    var action: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                // 止まったのと同時に変わる位置も読めるよう、次の描画で
                if phase == .idle { DispatchQueue.main.async { action() } }
            }
        } else {
            content.task(id: page) {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { action() }
            }
        }
    }
}
