import SwiftUI
import MyTimeCore

// 食事：朝・昼・夜の3つの器。空の器を1回押すと、食べられる時間にそのまま入る

/// 器の図。空・決めた・食べた で中身が変わる
struct MealBowl: View {
    enum Fill { case empty, planned, done, missed }
    var symbol: String
    var tint: Color
    var fill: Fill
    var width: CGFloat = 78

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, cx = w / 2, rim = h * 0.34
            let rx = w * 0.47, ry = h * 0.17
            func oval(_ y: CGFloat, _ x: CGFloat, _ yr: CGFloat) -> Path { Path(ellipseIn: CGRect(x: cx - x, y: y - yr, width: x * 2, height: yr * 2)) }
            let on = fill == .planned || fill == .done
            let color = on ? tint : Color(.systemGray4)
            // 影・高台・器の胴
            ctx.fill(oval(h * 0.93, rx * 0.62, h * 0.05), with: .color(.black.opacity(0.12)))
            ctx.fill(Path(roundedRect: CGRect(x: cx - rx * 0.36, y: h * 0.8, width: rx * 0.72, height: h * 0.13), cornerRadius: 3), with: .color(color))
            ctx.fill(Path(roundedRect: CGRect(x: cx - rx * 0.36, y: h * 0.8, width: rx * 0.72, height: h * 0.13), cornerRadius: 3), with: .color(.black.opacity(0.22)))
            var body = Path()
            body.move(to: CGPoint(x: cx - rx, y: rim))
            body.addCurve(to: CGPoint(x: cx + rx, y: rim), control1: CGPoint(x: cx - rx * 0.86, y: h * 1.06), control2: CGPoint(x: cx + rx * 0.86, y: h * 1.06))
            body.closeSubpath()
            ctx.fill(body, with: .color(on ? color : color.opacity(0.45)))
            ctx.fill(body, with: .linearGradient(Gradient(colors: [.white.opacity(0.22), .black.opacity(0.16)]),
                                                 startPoint: CGPoint(x: cx - rx, y: 0), endPoint: CGPoint(x: cx + rx, y: h)))
            // 縁と中身
            ctx.fill(oval(rim, rx, ry), with: .color(on ? color : Color(.systemGray5)))
            ctx.fill(oval(rim, rx, ry), with: .color(.white.opacity(on ? 0.35 : 0.1)))
            ctx.fill(oval(rim + 1, rx * 0.86, ry * 0.74), with: .color(on ? color : Color(.systemGray4)))
            if on { ctx.fill(oval(rim + 1, rx * 0.86, ry * 0.74), with: .color(.black.opacity(0.18))) }
            if fill == .planned || fill == .done { ctx.fill(oval(rim + ry * 0.16, rx * 0.72, ry * 0.52), with: .color(.white.opacity(0.75))) }
            let mark = fill == .done ? "checkmark" : fill == .empty ? "plus" : fill == .missed ? "minus" : symbol
            var icon = ctx.resolve(Text(Image(systemName: mark)).font(.system(size: h * 0.27, weight: .bold)))
            icon.shading = .color(on ? Color.white : fill == .empty ? tint : Color(.systemGray2))
            ctx.draw(icon, at: CGPoint(x: cx, y: h * 0.62))
        }
        .frame(width: width, height: width * 0.76)
        .accessibilityHidden(true)
    }
}

extension DashboardBrief.Meal {
    var bowl: MealBowl.Fill {
        switch state {
        case .done: return .done
        case .planned: return .planned
        case .open, .tight: return .empty
        case .passed: return .missed
        }
    }
    /// 朝・昼・夜
    var shortName: String { type == .breakfast ? "朝" : type == .lunch ? "昼" : "夜" }
}

struct MealCard: View {
    var board: DayBoard
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    /// いま入れたもの（「取り消す」を出す）
    @State private var added: String?
    @State private var tick = 0

    var body: some View {
        let day = board.brief.day
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button { nav.go(.meals(day)) } label: { HomeCardHead(.meals) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.meals")
                if let added, board.brief.meals.contains(where: { $0.ref == .task(added) }) {
                    Button("取り消す") { withAnimation(Motion.value) { model.removeTask(added); self.added = nil } }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                        .transition(.opacity)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                ForEach(board.brief.meals) { m in bowl(m, day) }
            }
        }
        .padding(16)
        .card(radius: 22)
        .sensoryFeedback(.success, trigger: tick)
        .homeCard(.meals) { Button("食事を開く", systemImage: "fork.knife") { nav.go(.meals(day)) } }
    }

    private func bowl(_ m: DashboardBrief.Meal, _ day: EpochMs) -> some View {
        Button { press(m, day) } label: {
            VStack(spacing: 5) {
                MealBowl(symbol: model.specSymbol(m.type), tint: model.specTint(m.type), fill: m.bowl)
                Text(m.shortName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(time(m)).font(.footnote).monospacedDigit().foregroundStyle(m.bowl == .planned ? Color.primary : Color.secondary)
                    .lineLimit(1).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .contextMenu { MealMenu(meal: m, day: day, model: model, router: router) { add(m, day) } }
        .accessibilityIdentifier("home.meal.\(m.type.rawValue)")
    }

    private func press(_ m: DashboardBrief.Meal, _ day: EpochMs) {
        if m.bowl == .empty { add(m, day) } else { nav.go(.meals(day)) }
    }

    private func add(_ m: DashboardBrief.Meal, _ day: EpochMs) {
        withAnimation(Motion.value) { added = model.addMeal(m, on: day) }
        if added != nil { tick += 1 }
    }

    private func time(_ m: DashboardBrief.Meal) -> String {
        switch m.state {
        case .done: return "食べた"
        case .planned(let at): return at.map(model.hm) ?? "未定"
        case .open(let s): return "\(model.hm(s.start))ごろ"
        case .tight: return "短め"
        case .passed: return "—"
        }
    }
}

/// 器の長押し
struct MealMenu: View {
    var meal: DashboardBrief.Meal
    var day: EpochMs
    var model: AppModel
    var router: Router
    var add: () -> Void

    var body: some View {
        if meal.bowl == .empty { Button("この時間に入れる", systemImage: "plus") { add() } }
        if meal.state != .done, day <= model.now { Button("食べた", systemImage: "checkmark") { withAnimation(Motion.value) { model.eatMeal(meal, on: day) } } }
        if let ref = meal.ref {
            if case .task(let id) = ref {
                if meal.state != .done { Button("時刻を変える", systemImage: "clock") { router.open(.shift(.task(id))) } }
                Button("献立と編集", systemImage: "pencil") { router.open(.editor(EditorSeed(kind: .task, taskId: id))) }
                Button("外す", systemImage: "minus.circle", role: .destructive) { withAnimation(Motion.value) { model.removeTask(id) } }
            } else {
                RefMenu(ref: ref, model: model, router: router)
            }
        } else {
            Button("時刻と献立を決める", systemImage: "square.and.pencil") {
                let slot = DashboardBrief.quickSlot(meal, day: day, now: model.now, time: model.time)
                let start = slot?.start ?? model.defaultStart(on: day)
                router.open(.editor(EditorSeed(kind: .task, start: start, end: slot?.end ?? start + 30 * MINUTE, spec: meal.type)))
            }
        }
    }
}

// MARK: - 詳しい画面

struct DayMealsDetail: View {
    var day: EpochMs
    var tick = Date.distantPast
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HomeNavigator.self) private var nav
    /// 前に食べた献立（開いたときに1回だけ探す）
    @State private var choices: [SpecTypeId: [MealChoice]] = [:]

    var body: some View {
        let b = model.dayBoard(day, now: model.now).brief
        ScrollView {
            VStack(spacing: 14) {
                ForEach(b.meals) { m in card(m, b.day) }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
        }
        .overlay { if b.meals.isEmpty { ContentUnavailableView("過ぎた日の食事は、タスクの記録で見られます", systemImage: "fork.knife") } }
        .navigationTitle("食事")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard choices.isEmpty else { return }
            let now = model.now
            for m in b.meals {
                let probe = DashboardBrief.mealTask(m.type, slot: DashboardBrief.eatenSlot(m.type, day: b.day, now: b.day + DAY, time: model.time), now: now, id: "probe")
                choices[m.type] = MealPlan.choices(for: probe, in: model.tasks, now: now, limit: 6, time: model.time)
            }
        }
    }

    private func card(_ m: DashboardBrief.Meal, _ day: EpochMs) -> some View {
        let tint = model.specTint(m.type)
        return VStack(alignment: .leading, spacing: 14) {
            Button {
                if let ref = m.ref { nav.go(.item(day, ref)) } else if m.bowl == .empty { add(m, day) } else { edit(m, day) }
            } label: {
                HStack(spacing: 16) {
                    MealBowl(symbol: model.specSymbol(m.type), tint: tint, fill: m.bowl, width: 96)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(.subheadline.weight(.semibold)).foregroundStyle(tint.deepened)
                        Text(value(m)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(Color.primary)
                            .contentTransition(.numericText())
                        if let t = m.title, t != m.name { Text(t).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if m.ref != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if m.state != .done {
                HStack(spacing: 10) {
                    if m.bowl == .empty { pill("入れる", "plus", tint) { add(m, day) } }
                    if day <= model.now { pill("食べた", "checkmark", tint) { withAnimation(Motion.value) { model.eatMeal(m, on: day) } } }
                    pill(m.ref == nil ? "時刻と献立" : "編集", "pencil", tint) { edit(m, day) }
                }
            }
            if m.bowl == .empty, let list = choices[m.type], !list.isEmpty {
                // 前に食べた献立を押すと、その献立で入る
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(list) { c in
                            Button { withAnimation(Motion.value) { _ = model.addMeal(m, on: day, menu: c.menu) } } label: {
                                Text(c.menu).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                                    .padding(.horizontal, 14).frame(minHeight: 36)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 22)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contextMenu { MealMenu(meal: m, day: day, model: model, router: router) { add(m, day) } }
    }

    private func pill(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(CompactLabel()).font(.subheadline.weight(.semibold)).foregroundStyle(tint.deepened)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    private func add(_ m: DashboardBrief.Meal, _ day: EpochMs) { withAnimation(Motion.value) { _ = model.addMeal(m, on: day) } }

    private func edit(_ m: DashboardBrief.Meal, _ day: EpochMs) {
        switch m.ref {
        case .task(let id)?: router.open(.editor(EditorSeed(kind: .task, taskId: id)))
        case .event(let id)?: router.open(.editor(EditorSeed(kind: .event, eventId: parseOccurrenceId(id)?.masterId ?? id)))
        case nil:
            let slot = DashboardBrief.quickSlot(m, day: day, now: model.now, time: model.time)
            let start = slot?.start ?? model.defaultStart(on: day)
            router.open(.editor(EditorSeed(kind: .task, start: start, end: slot?.end ?? start + 30 * MINUTE, spec: m.type)))
        }
    }

    private func value(_ m: DashboardBrief.Meal) -> String {
        switch m.state {
        case .done: return "食べました"
        case .planned(let at): return at.map(model.hm) ?? "時刻は未定"
        case .open(let s): return "\(model.hm(s.start))ごろ"
        case .tight: return "時間が短め"
        case .passed: return "記録なし"
        }
    }
}
