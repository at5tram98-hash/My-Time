import SwiftUI
import MyTimeCore

/// 食事・お風呂・薬の詳細の中身。種類ごとに、その場で使うカードを出す
struct DailyCareCards: View {
    var task: MTTask

    static func handles(_ spec: SpecTypeId?) -> Bool { spec.map { $0.isMeal || $0 == .bath || $0 == .medicine } ?? false }

    var body: some View {
        if task.specType?.isMeal == true { MealCards(task: task) }
        else if task.specType == .bath { BathCard(task: task).detailRow() }
        else if task.specType == .medicine { MedicineCard(task: task).detailRow() }
    }
}

extension AppModel {
    /// 種類の項目だけを変えて保存する（ほかの項目は、保存する時点の値を残す）
    @discardableResult
    func updateSpecDetails(_ taskId: String, message: String? = nil, _ change: (inout [String: JSONValue]) -> Void) -> Bool {
        guard let before = repo.task(taskId) else { return false }
        var d = before.extra?["spec"]?["details"]?.objectValue ?? [:]
        change(&d)
        var t = before
        t.extra = withSpecDetails(t.extra, d, type: before.specType)
        return perform(message, undo: { try self.repo.saveTask(before, isNew: false) }) { try self.repo.saveTask(t, isNew: false) }
    }
}

/// チェックの付く一覧（材料・薬）と、その下の追加の欄
private struct CareChecklist: View {
    var taskId: String
    var key: String
    var items: [JSONValue]
    var tint: Color
    var placeholder: String
    var editable: Bool
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var tick = 0
    @FocusState private var focused: Bool

    private func name(_ x: JSONValue) -> String { x["name"]?.stringValue ?? x.stringValue ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, x in
                let done = x["done"]?.boolValue == true
                Button { toggle(i, name(x)) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(done ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                            .contentTransition(.symbolEffect(.replace))
                        Text(name(x)).foregroundStyle(done ? Color.secondary : .primary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 42).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { Button("外す", systemImage: "trash", role: .destructive) { remove(i, name(x)) } }
                Divider().padding(.leading, 36)
            }
            if editable {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(tint)
                    TextField(placeholder, text: $draft).submitLabel(.next).focused($focused).onSubmit(add)
                }
                .frame(minHeight: 42)
            }
        }
        .sensoryFeedback(.selection, trigger: tick)
    }

    private func update(_ body: (inout [JSONValue]) -> Void) {
        model.updateSpecDetails(taskId) { d in
            var xs = d[key]?.arrayValue ?? []
            body(&xs)
            d[key] = xs.isEmpty ? nil : .array(xs)
        }
    }

    private func toggle(_ i: Int, _ n: String) {
        tick += 1
        update { xs in
            guard xs.indices.contains(i), name(xs[i]) == n else { return }
            var o = xs[i].objectValue ?? MealPlan.checkItem(n).objectValue ?? [:]
            o["done"] = .bool(xs[i]["done"]?.boolValue != true)
            xs[i] = .object(o)
        }
    }

    private func remove(_ i: Int, _ n: String) {
        update { xs in if xs.indices.contains(i), name(xs[i]) == n { xs.remove(at: i) } }
    }

    /// 「卵、牛乳」のように続けて書いたものは分けて入れる
    private func add() {
        let names = draft.split(whereSeparator: { "、,，\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return }
        update { xs in
            for n in names where !xs.contains(where: { name($0) == n }) { xs.append(MealPlan.checkItem(n)) }
        }
        draft = ""
        focused = true
    }
}

// MARK: - 食事

private struct MealCards: View {
    var task: MTTask
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var editing = false
    @State private var cache = Cache()

    /// 献立の候補と作った買い物は、予定・タスクが変わったときだけ探し直す
    private final class Cache {
        var key: String?
        var choices: [MealChoice] = []
        var shopping: MTTask?
    }

    private var details: [String: JSONValue] { task.extra?["spec"]?["details"]?.objectValue ?? [:] }
    private var tint: Color { task.specType.flatMap { SPEC_BY_ID[$0]?.tint } ?? .orange }

    private func lookup() -> Cache {
        // 記録の番号は画面の更新を起こさないので、元の一覧も読んでおく
        let tasks = model.tasks
        let key = "\(model.dataRevision)|\(task.id)"
        if cache.key != key {
            cache.key = key
            cache.choices = MealPlan.choices(for: task, in: tasks, now: model.now, time: model.time)
            cache.shopping = tasks.first { $0.extra?["fromMeal"]?.stringValue == task.id && !$0.isDone && !$0.isCancelled && !$0.isArchived }
        }
        return cache
    }

    var body: some View {
        let found = lookup()
        menuCard(found.choices).detailRow()
            .sheet(isPresented: $editing) { MealMenuSheet(task: task, choices: found.choices, tint: tint).environment(model) }
        ingredientsCard(found.shopping).detailRow()
    }

    @ViewBuilder
    private func menuCard(_ choices: [MealChoice]) -> some View {
        let menu = MealPlan.menu(details)
        let suggestions = choices.filter { !$0.isNear }.prefix(4)
        VStack(alignment: .leading, spacing: 12) {
            Button { editing = true } label: {
                VStack(alignment: .leading, spacing: 8) {
                    DetailCardHeader(title: "献立", symbol: "fork.knife", tint: tint, trailing: details["style"]?.stringValue)
                    Text(menu ?? "献立を決める").font(.title2.weight(.bold)).foregroundStyle(menu == nil ? Color.accentColor : .primary)
                        .lineLimit(3).multilineTextAlignment(.leading)
                    if let at = MealPlan.cookStart(eatAt: task.plannedStart, details: details) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(model.hm(at)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(tint)
                                .contentTransition(.numericText())
                            Text("に作り始める").font(.subheadline).foregroundStyle(Color.primary)
                            Spacer(minLength: 8)
                            if let m = details["cookMinutes"]?.intValue { Text("作る時間 \(durationLabel(Int(m)))").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                        }
                    } else if let m = details["cookMinutes"]?.intValue, m > 0 {
                        Text("作る時間 \(durationLabel(Int(m)))・食べる時刻を決めると、作り始める時刻が出ます").font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if menu == nil, !task.isDone, !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最近の献立から").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    FlowLayout(spacing: 8) {
                        ForEach(Array(suggestions)) { c in
                            Button { model.updateSpecDetails(task.id, message: "献立を「\(c.menu)」にしました") { $0 = MealPlan.applying(c, to: $0) } } label: {
                                Text(c.menu).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                                    .padding(.horizontal, 13).frame(minHeight: 36)
                                    .background(Capsule().fill(Color(.tertiarySystemFill)))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
        }
        .padding(14)
        .card()
    }

    @ViewBuilder
    private func ingredientsCard(_ shopping: MTTask?) -> some View {
        let items = details["ingredients"]?.arrayValue ?? []
        let missing = MealPlan.missing(details)
        // 買い物にまだ入っていない物
        let listed = Set((shopping?.extra?["spec"]?["details"]?["items"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue })
        let rest = missing.filter { !listed.contains($0) }
        if !task.isDone || !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                DetailCardHeader(title: "材料", symbol: "carrot.fill", tint: .green,
                                 trailing: items.isEmpty ? nil : missing.isEmpty ? "そろっています" : "足りない物 \(missing.count)点",
                                 trailingTint: missing.isEmpty ? .green : .orange, chevron: false)
                CareChecklist(taskId: task.id, key: "ingredients", items: items, tint: .green, placeholder: "材料を追加", editable: !task.isDone)
                if !task.isDone && !items.isEmpty { Text("家にある物を押してチェック").font(.caption).foregroundStyle(.secondary) }
                if !task.isDone, !rest.isEmpty {
                    Button(action: makeShopping) {
                        Label(shopping == nil ? "足りない\(rest.count)点を買い物へ" : "\(rest.count)点を買い物に足す", systemImage: "cart.badge.plus")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("meal.shopping")
                }
                if let shopping {
                    Button { router.open(.task(shopping.id)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "cart.fill").foregroundStyle(.secondary)
                            Text(shopping.title).foregroundStyle(Color.primary).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("買い物を開く").foregroundStyle(Color.accentColor)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .font(.subheadline).frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .card()
        }
    }

    private func makeShopping() {
        var made: MealShopping?
        model.perform("買い物に入れました", undo: { if let made { try model.repo.undoMealShopping(made) } }) {
            made = try model.repo.createMealShopping(task.id, time: model.time)
        }
    }
}

/// 献立・用意のしかた・作る時間を決める。前に作った献立からも選べる
private struct MealMenuSheet: View {
    var task: MTTask
    var choices: [MealChoice]
    var tint: Color
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var menu = ""
    @State private var style = ""
    @State private var minutes = 0
    /// 選んだ献立の材料も入れるため
    @State private var picked: MealChoice?
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var styles: [String] { task.specType.flatMap { SPEC_BY_ID[$0]?.fields.first { $0.key == "style" }?.options } ?? [] }
    private static let steps = [0, 5, 10, 15, 20, 30, 40, 45, 60, 75, 90, 120]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("献立（例：カレー・サラダ）", text: $menu).font(.title3.weight(.semibold)).focused($focused)
                    Picker("用意のしかた", selection: $style) {
                        Text("なし").tag("")
                        ForEach(styles, id: \.self) { Text($0).tag($0) }
                        // 前に入れた、一覧に無い値も残す
                        if !style.isEmpty && !styles.contains(style) { Text(style).tag(style) }
                    }
                    Picker("作る時間", selection: $minutes) {
                        ForEach(Self.steps.contains(minutes) ? Self.steps : (Self.steps + [minutes]).sorted(), id: \.self) { Text($0 == 0 ? "なし" : durationLabel($0)).tag($0) }
                    }
                } footer: {
                    if minutes > 0, let at = task.plannedStart { Text("\(model.hm(at))に食べるなら、\(model.hm(at - EpochMs(minutes) * MINUTE))に作り始めます。").monospacedDigit() }
                }
                if !choices.isEmpty {
                    Section("最近の献立") {
                        ForEach(choices) { c in
                            Button { pick(c) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.menu).foregroundStyle(Color.primary)
                                        Text(c.isNear ? "前後の日と同じです" : model.time.dayLabel(c.lastAt)).font(.caption)
                                            .foregroundStyle(c.isNear ? Color.orange : .secondary).monospacedDigit()
                                    }
                                    Spacer()
                                    if picked == c && menu == c.menu { Image(systemName: "checkmark").foregroundStyle(tint) }
                                }
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
            .navigationTitle("献立")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.semibold) }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let d = task.extra?["spec"]?["details"]?.objectValue ?? [:]
            menu = d["menu"]?.stringValue ?? ""
            style = d["style"]?.stringValue ?? ""
            minutes = Int(d["cookMinutes"]?.intValue ?? 0)
            if menu.isEmpty && choices.isEmpty { focused = true }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private func pick(_ c: MealChoice) {
        picked = c
        menu = c.menu
        if let s = c.style { style = s }
        if let m = c.cookMinutes { minutes = m }
        focused = false
    }

    private func save() {
        let name = menu.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = model.updateSpecDetails(task.id, message: "献立を変えました") { d in
            if let picked, picked.menu == name { d = MealPlan.applying(picked, to: d) }
            d["menu"] = name.isEmpty ? nil : .string(name)
            d["style"] = style.isEmpty ? nil : .string(style)
            d["cookMinutes"] = minutes > 0 ? .number(Double(minutes)) : nil
        }
        if ok { dismiss() }
    }
}

// MARK: - お風呂

private struct BathCard: View {
    var task: MTTask
    @Environment(AppModel.self) private var model

    /// どの日の夜か
    private var day: EpochMs { model.time.startOfDay(task.plannedStart ?? task.onDay ?? model.now) }
    private var bedAt: EpochMs? { task.extra?["spec"]?["details"]?["bedAt"]?.intValue }
    private var minutes: Int {
        if let s = task.plannedStart, let e = task.plannedEnd, e > s { return Int((e - s) / MINUTE) }
        return task.estimateMinutes ?? 30
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailCardHeader(title: "入る時刻の目安", symbol: "bathtub.fill", tint: .cyan, chevron: false)
            if let bed = bedAt {
                let start = BathPlan.start(bedAt: bed, minutes: minutes)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.hm(start)).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit().contentTransition(.numericText())
                    Text("ごろに入る").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("寝る1時間半前に上がると、体が落ち着いて眠りやすくなります。").font(.caption).foregroundStyle(.secondary)
                Divider()
                DatePicker("寝る時刻", selection: Binding(get: { model.time.date(bed) }, set: { setBed($0) }), displayedComponents: .hourAndMinute)
                    .disabled(task.isDone)
                if task.status == .notStarted, start > model.now, task.plannedStart != start {
                    Button { fit(start) } label: {
                        Text("この時刻に合わせる").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
            } else {
                Button { save(model.time.addDays(day, 1)) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("寝る時刻を決める").font(.title3.weight(.semibold)).foregroundStyle(Color.accentColor)
                            Text("寝る時刻から、入る時刻の目安を出します").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(task.isDone)
            }
        }
        .padding(14)
        .card()
        .animation(Motion.value, value: bedAt)
    }

    /// 正午より前の時刻は、次の日の時刻として扱う（0:30 に寝る、など）
    private func setBed(_ d: Date) {
        let t = model.time.ms(d)
        let clock = t - model.time.startOfDay(t)
        save((clock < 12 * HOUR ? model.time.addDays(day, 1) : day) + clock)
    }

    private func save(_ bed: EpochMs) { model.updateSpecDetails(task.id) { $0["bedAt"] = .number(Double(bed)) } }

    private func fit(_ start: EpochMs) {
        guard let before = model.repo.task(task.id) else { return }
        var t = before
        t.plannedStart = start
        t.plannedEnd = start + EpochMs(max(5, minutes)) * MINUTE
        t.estimateMinutes = nil
        if t.extra?["onDay"] != nil { t.extra = (t.extra ?? .object([:])).merging(.object(["onDay": .null])) }
        model.perform("\(model.hm(start))に合わせました", undo: { try model.repo.saveTask(before, isNew: false) }) { try model.repo.saveTask(t, isNew: false) }
    }
}

// MARK: - 薬

private struct MedicineCard: View {
    var task: MTTask
    @Environment(AppModel.self) private var model
    @State private var taken = 0

    private var details: [String: JSONValue] { task.extra?["spec"]?["details"]?.objectValue ?? [:] }
    private var timings: [String] { SPEC_BY_ID[.medicine]?.fields.first { $0.key == "timing" }?.options ?? [] }

    var body: some View {
        let items = details["medicines"]?.arrayValue ?? []
        let done = items.filter { $0["done"]?.boolValue == true }.count
        VStack(alignment: .leading, spacing: 8) {
            DetailCardHeader(title: "飲む薬", symbol: "pills.fill", tint: .blue,
                             trailing: items.isEmpty ? nil : done == items.count ? "すべて飲みました" : "\(done)/\(items.count)",
                             trailingTint: !items.isEmpty && done == items.count ? .green : nil, chevron: false)
            CareChecklist(taskId: task.id, key: "medicines", items: items, tint: .blue, placeholder: "薬の名前を追加", editable: !task.isDone)
            Picker("飲むとき", selection: Binding(get: { details["timing"]?.stringValue ?? "" }, set: { v in
                model.updateSpecDetails(task.id) { $0["timing"] = v.isEmpty ? nil : .string(v) }
            })) {
                Text("未設定").tag("")
                ForEach(timings, id: \.self) { Text($0).tag($0) }
                if let t = details["timing"]?.stringValue, !t.isEmpty, !timings.contains(t) { Text(t).tag(t) }
            }
            .pickerStyle(.menu)
            .disabled(task.isDone)
            if task.kind == .do && !task.isDone {
                Button(action: takeAll) {
                    Label(done == items.count && !items.isEmpty ? "完了にする" : "飲んだ", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(14)
        .card()
        .sensoryFeedback(.success, trigger: taken)
    }

    /// 薬のチェックをすべて付けて、タスクも完了にする（1回の取り消しで両方戻る）
    private func takeAll() {
        guard let before = model.repo.task(task.id), !before.isDone else { return }
        var t = before
        var d = details
        if let xs = d["medicines"]?.arrayValue, !xs.isEmpty {
            d["medicines"] = .array(xs.map { x in
                var o = x.objectValue ?? MealPlan.checkItem(x.stringValue ?? "").objectValue ?? [:]
                o["done"] = .bool(true)
                return .object(o)
            })
            t.extra = withSpecDetails(t.extra, d, type: .medicine)
        }
        let ok = model.perform("飲みました", undo: { try model.repo.saveTask(before, isNew: false) }) {
            try model.repo.store.transaction {
                try model.repo.saveTask(t, isNew: false)
                if before.status == .notStarted { try model.repo.taskAction(before.id, .start) }
                try model.repo.taskAction(before.id, .finish)
            }
        }
        if ok { taken += 1 }
    }
}
