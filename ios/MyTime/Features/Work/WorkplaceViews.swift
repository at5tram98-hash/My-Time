import SwiftUI
import UniformTypeIdentifiers
import MyTimeCore

// MARK: - 勤務先の一覧

struct EmployersView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var newName = ""
    @State private var confirmDelete: MTEmployer?

    var body: some View {
        List {
            if model.employers.isEmpty {
                Section {
                    NavigationLink { PayrollView() } label: { LayerRow(title: "給与の見込み", symbol: "yensign", tint: .green, value: "今月 \(yen(0))", strong: true) }
                }
            } else {
                WorkSummarySections(summary: PayrollMath.summary(model: model))
            }
            Section {
                ForEach(model.employers, id: \.id) { e in
                    NavigationLink { EmployerEditor(employerId: e.id) } label: { employerRow(e) }
                        .accessibilityIdentifier("workplace.\(e.id)")
                        .swipeActions { Button("削除", systemImage: "trash", role: .destructive) { confirmDelete = e } }
                        .contextMenu {
                            Button("削除", systemImage: "trash", role: .destructive) { confirmDelete = e }
                        }
                }
                Button { newName = ""; adding = true } label: { Label("勤務先を追加", systemImage: "plus.circle.fill") }
            } header: { Text("勤務先") } footer: {
                Text("勤務の予定に勤務先を選ぶと、給与の見込みが出ます。")
            }
        }
        .navigationTitle("勤務先と給与")
        .alert("勤務先を追加", isPresented: $adding) {
            TextField("例：GU", text: $newName)
            Button("追加") { model.perform { _ = try model.repo.saveEmployer(name: newName) } }
            Button("キャンセル", role: .cancel) {}
        }
        .alert("「\(confirmDelete?.name ?? "")」を削除しますか？", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("削除", role: .destructive) {
                guard let e = confirmDelete else { return }
                let snapshot = e.json
                model.perform("勤務先を削除しました", undo: { try model.repo.restoreEmployer(snapshot) }) { try model.repo.deleteEmployer(e.id) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("勤務の予定は消えません（勤務先なしになります）。間違えたときは iPhone を振ると戻せます。") }
    }

    private func employerRow(_ e: MTEmployer) -> some View {
        let p = e.pay
        return HStack(spacing: 12) {
            Image(systemName: p.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: p.color).inkOnFill)
                .frame(width: 30, height: 30).background(Color(hex: p.color).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.name).lineLimit(beta ? 3 : nil)
                Text(p.hourlyWage.map { "時給 \(yen(Int($0)))" } ?? "時給 未設定").font(.caption).foregroundStyle(.secondary)
                if let m = PayrollMath.summary(model: model).byEmployer[e.id], m.shifts > 0 {
                    Text("今月 \(m.shifts)回・\(durationLabel(m.minutes))・\(yen(m.total))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if beta, let commute = p.commute {
                    Label("\(commute.method.title) · \(commute.totalMinutes)分", systemImage: commute.method.mapsMode.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.betaReveal)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .betaAnimation(value: p.commute)
    }
}

/// 勤務先の画面の先頭：次の勤務（出発）→ 今月（済み・これから）→ 次の支給
private struct WorkSummarySections: View {
    var summary: PayrollMath.Summary
    @Environment(AppModel.self) private var model

    var body: some View {
        if let n = summary.next {
            Section("次の勤務") {
                NavigationLink {
                    ShiftPayScreen(eventId: parseOccurrenceId(n.id)?.masterId ?? n.id, start: n.start, end: n.end, openable: n.id)
                } label: { nextShift(n) }
                .accessibilityIdentifier("work.next")
            }
        }
        Section {
            NavigationLink { PayrollView() } label: { month }.accessibilityIdentifier("work.month")
            if let p = summary.payday {
                NavigationLink { PaymentScreen(employerID: p.employer.id, period: p.period) } label: {
                    LayerRow(title: "\(model.time.dayLabel(p.period.payday)) 支給", symbol: "banknote.fill", tint: .green,
                             value: yen(p.confirmed ?? p.amount), strong: true)
                }
            }
            LayerRow(title: "今年の勤務（予定を含む）", symbol: "calendar", tint: .indigo, value: yen(summary.year))
        } header: { Text("給与") }
    }

    private func nextShift(_ n: ShiftLine) -> some View {
        let e = model.employer(n.employerId)
        let master = model.events.first { $0.id == (parseOccurrenceId(n.id)?.masterId ?? n.id) }
        let leave = master.flatMap { Departure.leave(for: $0, start: n.start) }
        let working = n.start <= model.now
        return HStack(spacing: 12) {
            RowIcon(symbol: e?.pay.symbol ?? "briefcase.fill", tint: Color(hex: e?.pay.color ?? "#FF9F0A"))
            VStack(alignment: .leading, spacing: 3) {
                Text(e?.name ?? n.title).font(.headline)
                Text("\(model.time.dayLabel(n.start)) \(model.hm(n.start))〜\(model.hm(n.end))").font(.subheadline).monospacedDigit()
                HStack(spacing: 10) {
                    if working { Label("勤務中", systemImage: "circle.fill").foregroundStyle(.green) }
                    else if let leave { Label("\(model.hm(leave.at))に出発", systemImage: "figure.walk").foregroundStyle(.orange) }
                    Text(yen(n.best.total)).foregroundStyle(.secondary)
                }
                .font(.caption.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }

    private var month: some View {
        let ratio = summary.total == 0 ? 0 : Double(summary.done) / Double(summary.total)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("今月の見込み").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(yen(summary.total)).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit().contentTransition(.numericText())
            }
            GeometryReader { g in
                Capsule().fill(Color.green.opacity(0.16))
                    .overlay(alignment: .leading) { Capsule().fill(Color.green).frame(width: g.size.width * ratio) }
            }
            .frame(height: 8)
            HStack {
                Text("働いた分 \(yen(summary.done))")
                Spacer()
                Text("これから \(yen(summary.planned))")
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 勤務先の編集

struct EmployerEditor: View {
    @Environment(\.myTimeBeta) private var beta
    var employerId: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var p = PayProfile()
    @State private var belongings: [BelongingItem] = []
    @State private var loaded = false
    @State private var saved = 0

    private static let symbols = ["briefcase.fill", "bag.fill", "cart.fill", "cup.and.saucer.fill", "fork.knife", "storefront.fill", "building.2.fill", "book.fill", "graduationcap.fill", "shippingbox.fill", "tshirt.fill", "car.fill"]
    private static let colors = ["#FF9F0A", "#FF453A", "#FF375F", "#BF5AF2", "#5E5CE6", "#0A84FF", "#64D2FF", "#30B0C7", "#34C759", "#A2845E", "#8E8E93"]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: p.symbol).font(.title3.weight(.semibold)).foregroundStyle(Color(hex: p.color).inkOnFill)
                        .frame(width: 44, height: 44).background(Color(hex: p.color).gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    TextField("勤務先の名前", text: $name).font(.title3.weight(.semibold))
                }
                NavigationLink { layer("色と記号") { Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Self.symbols, id: \.self) { s in
                            Button { p.symbol = s } label: {
                                Image(systemName: s).frame(width: beta ? 44 : 36, height: beta ? 44 : 36)
                                    .background(Circle().fill(p.symbol == s ? Color(hex: p.color).opacity(0.25) : Color(.tertiarySystemFill)))
                            }
                            .buttonStyle(.plain).accessibilityLabel(s)
                            .accessibilityAddTraits(beta && p.symbol == s ? .isSelected : [])
                            .betaAnimation(value: p.symbol == s)
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.colors, id: \.self) { c in
                        Button { p.color = c } label: {
                            Circle().fill(Color(hex: c)).frame(width: 26, height: 26)
                                .overlay { if p.color == c { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color(hex: c).inkOnFill) } }
                                .frame(width: beta ? 44 : nil, height: beta ? 44 : nil)
                                .contentShape(Rectangle())
                                .betaAnimation(value: p.color == c)
                        }
                        .buttonStyle(.plain).accessibilityLabel("色 \(c)")
                        .accessibilityAddTraits(beta && p.color == c ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
                }
                } } } label: { Text("色と記号") }
            }
            // 1段目は決めた値だけ。変えるときは進んだ先で（戻ると保存される）
            Section {
                NavigationLink { layer("時給と計算") {
            Section {
                LabeledContent("時給") {
                    YenField(value: $p.hourlyWage)
                }
                Picker("計算の単位", selection: $p.unitMinutes) {
                    ForEach([1, 5, 10, 15, 30], id: \.self) { Text($0 == 1 ? "1分単位" : "\($0)分単位").tag($0) }
                }
                if p.unitMinutes > 1 {
                    Picker("単位の端数", selection: $p.unitRounding) { ForEach(PayRounding.allCases, id: \.self) { Text($0.label).tag($0) } }
                }
                Picker("円の端数", selection: $p.yenRounding) { ForEach(PayRounding.allCases, id: \.self) { Text($0.label).tag($0) } }
            } footer: {
                // 例：18:30〜22:00 の勤務でいくらになるか（条件を変えるとすぐ変わる）
                let d0 = model.time.startOfDay(model.now)
                if let r = PayCalculator.shift(start: d0 + 18 * HOUR + 30 * MINUTE, end: d0 + 22 * HOUR, profile: p, time: model.time), p.hourlyWage != nil {
                    Text("例：18:30〜22:00 の勤務なら 給与 \(yen(r.pay))＋交通費 \(yen(r.transport))＝\(yen(r.total))")
                        .contentTransition(.numericText())
                } else {
                    Text("時給を入れると、18:30〜22:00 の勤務でいくらになるかをここに出します。")
                }
            }
                } } label: { LayerRow(title: "時給", symbol: "yensign", tint: .green, value: p.hourlyWage.map { yen(Int($0)) } ?? "未設定", strong: p.hourlyWage != nil) }
                NavigationLink { layer("交通費") {
            Section {
                Picker("交通費", selection: $p.transportMode) { ForEach(TransportMode.allCases, id: \.self) { Text($0.label).tag($0) } }
                if p.transportMode != .none {
                    LabeledContent(p.transportMode == .oneWay || p.transportMode == .roundTrip ? "片道の運賃" : "金額") {
                        YenField(value: Binding(get: { p.transportAmount == 0 ? nil : Double(p.transportAmount) }, set: { p.transportAmount = Int($0 ?? 0) }))
                    }
                }
            }
                } } label: { LayerRow(title: "交通費", symbol: "tram.fill", tint: .teal, value: transportText) }
                NavigationLink { layer("休憩") {
            Section {
                ForEach($p.breakRules) { $r in
                    Stepper("勤務 \(r.overMinutes / 60)時間\(r.overMinutes % 60 == 0 ? "" : "\(r.overMinutes % 60)分")", value: $r.overMinutes, in: 0...720, step: 30)
                    Picker("数え方", selection: $r.inclusive) {
                        Text("を超えたら").tag(false)
                        Text("以上なら").tag(true)
                    }
                    .pickerStyle(.segmented)
                    GlassSlider(value: $r.breakMinutes, steps: Array(stride(from: 0, through: 120, by: 5)), label: { "\($0)分" }, tint: .orange, symbol: "cup.and.saucer.fill", title: "休憩")
                }
                .onDelete { p.breakRules.remove(atOffsets: $0) }
                Button("条件を追加", systemImage: "plus") { p.breakRules.append(BreakRule(overMinutes: 360, breakMinutes: 45)) }
            } footer: {
                Text("「以上」はちょうどの時間も含みます（例：4時間以上なら 4:00 の勤務も休憩あり、4時間を超えたらなら 4:01 から）。勤務時間が長いほうの条件を使います。予定に休憩を入力したときはそちらを優先します。法律では6時間を超えると45分、8時間を超えると60分以上の休憩が必要です（下回る勤務には印を出します）。")
            }
                } } label: { LayerRow(title: "休憩", symbol: "cup.and.saucer.fill", tint: .brown, value: p.breakRules.isEmpty ? "なし" : p.breakRules.map { "\($0.breakMinutes)分" }.joined(separator: "・")) }
                NavigationLink { layer("割増") {
            Section {
                ForEach($p.premiums) { $r in
                    Picker("種類", selection: $r.kind) { ForEach(PremiumRule.Kind.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Stepper("割増 \(Int((r.rate * 100).rounded()))%", value: $r.rate, in: 0...1, step: 0.05)
                    switch r.kind {
                    case .overtime: Stepper("実働 \(durationLabel(r.thresholdMinutes))を超えた分", value: $r.thresholdMinutes, in: 60...720, step: 30)
                    case .night:
                        Stepper("\(r.fromMinute / 60)時から", value: $r.fromMinute, in: 0...(23 * 60), step: 60)
                        Stepper("\(r.toMinute / 60)時まで", value: $r.toMinute, in: 0...(23 * 60), step: 60)
                    case .weekday:
                        WeekdayChips(selection: $r.weekdays)
                    }
                }
                .onDelete { p.premiums.remove(atOffsets: $0) }
                Button("割増を追加", systemImage: "plus") { p.premiums.append(PremiumRule(kind: .night, rate: 0.25)) }
            } footer: {
                Text("勤務先の決まりに合わせて登録します（自動では足しません）。複数の割増は足し合わせます（例：深夜25%＋時間外25%＝50%増し）。深夜の割増は勤務の時間帯で計算し、休憩がどこで取られたかは分からないため差し引きません（休憩が深夜にかかる場合は実際より少し多めになります）。")
            }
                } } label: { LayerRow(title: "割増", symbol: "percent", tint: .pink, value: p.premiums.isEmpty ? "なし" : p.premiums.map { "\($0.kind == .night ? "深夜" : $0.kind == .overtime ? "時間外" : "曜日")\(Int(($0.rate * 100).rounded()))%" }.joined(separator: "・")) }
                NavigationLink { layer("締め日と支給日") {
            Section {
                GlassSlider(value: $p.closingDay, steps: Array(1...28) + [0], label: { $0 == 0 ? "月末" : "\($0)日" }, tint: .green, symbol: "calendar", title: "締め日")
                Picker("支給", selection: $p.paydayMonthOffset) {
                    Text("当月").tag(0); Text("翌月").tag(1); Text("翌々月").tag(2)
                }
                Picker("支給日", selection: $p.paydayDay) {
                    Text("月末").tag(0)
                    ForEach(1...31, id: \.self) { Text("\($0)日").tag($0) }
                }
            } footer: {
                let per = PaySchedule.period(containing: model.now, profile: p, time: model.time)
                Text("いまの勤務は \(model.time.dayLabel(per.from))〜\(model.time.dayLabel(per.closing)) の分として、\(model.time.dayLabel(per.payday)) に支給されます。")
            }
                } } label: { LayerRow(title: "締めと支給", symbol: "calendar", tint: .red, value: paydayText) }
            }
            Section {
                NavigationLink { BetaCommuteSettings(profile: $p, name: name).onDisappear(perform: commit) } label: {
                    LayerRow(title: "勤務先への移動", symbol: "figure.walk", tint: .orange, value: p.commute.map { "\($0.totalMinutes)分" } ?? "未設定")
                }
                .accessibilityIdentifier("beta.work.open")
                NavigationLink {
                    SourceBelongingsEditor(source: "workplace:\(employerId)", title: name.isEmpty ? "勤務先" : name, icon: "briefcase.fill", tint: .orange)
                } label: {
                    let n = model.belongingsSelection(source: "workplace:\(employerId)").count
                    LayerRow(title: "勤務時の持ち物", symbol: "bag.fill", tint: .brown, value: n == 0 ? "なし" : "\(n)点")
                }
                NavigationLink { layer("案内") {
            Section {
                GlassSlider(value: $p.noticeMinutes, steps: [5, 10, 15, 20, 30, 45, 60, 90, 120], label: { "\($0)分前" }, tint: .orange, symbol: "bell.fill", title: "勤務の")
            } footer: { Text("ロック画面とダイナミックアイランドに、この時刻から勤務の終わりまで出します（iOS の状態によっては出ないこともあります。そのときは通知で知らせます）。") }
                } } label: { LayerRow(title: "案内", symbol: "bell.fill", tint: .red, value: "\(p.noticeMinutes)分前") }
                NavigationLink { layer("場所とメモ") {
            Section {
                if !beta { TextField("住所・場所", text: $p.address) }
                TextField("メモ", text: $p.memo, axis: .vertical).lineLimit(2...6)
            }
                } } label: { LayerRow(title: "場所とメモ", symbol: "note.text", tint: .indigo, value: p.memo.split(whereSeparator: \.isNewline).first.map(String.init) ?? (p.address.isEmpty ? nil : p.address)) }
            }
        }
        .navigationTitle(name.isEmpty ? "勤務先" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
        }
        .sensoryFeedback(.success, trigger: saved)
        .onDisappear(perform: commit)
        .onAppear {
            guard !loaded, let e = model.employer(employerId) else { return }
            name = e.name; p = e.pay; belongings = model.belongingsSelection(source: "workplace:\(employerId)"); loaded = true
        }
    }

    /// 進んだ先の画面（戻るときに保存する。純正の「設定」と同じで、保存の押し忘れがない）
    private func layer<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Form { content() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear(perform: commit)
    }

    /// 変わっていれば保存する。名前を消したままなら、名前は前のまま
    private func commit() {
        guard loaded, let before = model.employer(employerId) else { return }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = typed.isEmpty ? before.name : typed
        guard newName != before.name || p != before.pay else { return }
        let bring = model.belongingsSelection(source: "workplace:\(employerId)")
        model.perform(nil, undo: { try model.repo.updateEmployer(employerId, name: before.name, pay: before.pay, belongings: bring) }) {
            try model.repo.updateEmployer(employerId, name: newName, pay: p, belongings: bring)
        }
    }

    private var transportText: String {
        switch p.transportMode {
        case .none: return "なし"
        case .roundTrip: return "往復 \(yen(p.transportAmount * 2))"
        case .oneWay: return "片道 \(yen(p.transportAmount))"
        case .perShift: return "1回 \(yen(p.transportAmount))"
        case .monthly: return "月 \(yen(p.transportAmount))"
        }
    }

    private var paydayText: String {
        let close = p.closingDay == 0 ? "月末" : "\(p.closingDay)日"
        let month = p.paydayMonthOffset == 0 ? "当月" : p.paydayMonthOffset == 1 ? "翌月" : "翌々月"
        return "\(close)・\(month)\(p.paydayDay == 0 ? "末" : "\(p.paydayDay)日")"
    }

    private func save() {
        guard let before = model.employer(employerId) else { return }
        let prevName = before.name, prevPay = before.pay, prevBelongings = model.belongingsSelection(source: "workplace:\(employerId)")
        if model.perform("勤務先を保存しました", undo: { try model.repo.updateEmployer(employerId, name: prevName, pay: prevPay, belongings: prevBelongings) }, {
            try model.repo.updateEmployer(employerId, name: name, pay: p, belongings: model.belongingsSelection(source: "workplace:\(employerId)"))
        }) {
            saved += 1
            dismiss()
        }
    }
}

/// 円を入れる欄。1文字ごとに値へ反映する（確定を待つ欄だと、入力してそのまま戻ったときに消えてしまう）
struct YenField: View {
    @Binding var value: Double?
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 4) {
            TextField("未設定", text: $text).keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
                .focused($focused)
                // 押したら全体を選ぶ（途中に数字が入って「01300」のようにならず、打てばそのまま置き換わる）
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { n in
                    guard let f = n.object as? UITextField else { return }
                    DispatchQueue.main.async { if focused { f.selectAll(nil) } }
                }
            Text("円").foregroundStyle(.secondary)
        }
        .onAppear { text = value.map { String(Int($0)) } ?? "" }
        .onChange(of: text) { _, s in
            // 全角の数字も受け取り、7けたまで
            let digits = String((s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s).filter { ("0"..."9").contains($0) }.prefix(7))
            if digits != s { text = digits }
            let v = Double(digits)
            if v != value.map({ $0.rounded(.down) }) { value = v }
        }
    }
}

/// 曜日を選ぶ（0=日〜6=土）
struct WeekdayChips: View {
    @Binding var selection: [Int]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { d in
                let on = selection.contains(d)
                Button {
                    if on { selection.removeAll { $0 == d } } else { selection.append(d); selection.sort() }
                } label: {
                    Text(DomainTime.weekdayJa[d]).font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .foregroundStyle(on ? .white : (d == 0 ? .red : d == 6 ? .blue : .primary))
                        .background(Circle().fill(on ? Color.accentColor : Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(DomainTime.weekdayJa[d])曜日")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 給与の計算（画面用）

@MainActor
enum PayrollMath {
    struct Payment: Identifiable {
        var employer: MTEmployer; var period: PayPeriod; var amount: Int; var confirmed: Int?; var lines: [ShiftLine]
        var key: String { "\(employer.id)@\(period.closing)" }
        var id: String { key }
    }

    static func lines(model: AppModel, from: EpochMs, to: EpochMs) -> [ShiftLine] {
        let occurrences = model.allOccurrences(from: from, to: to, archived: true)
            .filter { $0.event.calendarId == MTCalendar.selfId && $0.start >= from && $0.start < to }
        return Payroll.lines(occurrences: occurrences, employers: model.employers, time: model.time)
    }

    static func payment(model: AppModel, employer e: MTEmployer, period per: PayPeriod) -> Payment {
        let ls = lines(model: model, from: per.from, to: per.to).filter { $0.employerId == e.id }
        let confirmed = model.confirmedPays.first { $0.employerId == e.id && $0.closing == per.closing }?.amount
        return Payment(employer: e, period: per, amount: Payroll.periodTotal(ls, profile: e.pay), confirmed: confirmed, lines: ls)
    }

    /// 勤務先の画面の先頭に出すまとめ
    struct Summary {
        struct Month { var shifts = 0; var minutes = 0; var total = 0 }
        /// 次の（いま続いている）勤務
        var next: ShiftLine?
        var done = 0, planned = 0
        var year = 0
        var payday: Payment?
        var byEmployer: [String: Month] = [:]
        var total: Int { done + planned }
    }
    private static var memo: (key: String, value: Summary)?

    /// 予定を何か月分も展開するので、データか日時（15分ごと）が変わるまで使い回す
    static func summary(model: AppModel) -> Summary {
        let now = model.now, time = model.time
        _ = (model.events, model.settings, model.employers)   // 覚えた分を返すときも見張る
        let key = "\(ObjectIdentifier(model))|\(model.dataRevision)|\(now / (15 * MINUTE))"
        if let memo, memo.key == key { return memo.value }
        var s = Summary()
        let cal = time.calendar, date = time.date(now)
        if let y = cal.dateInterval(of: .year, for: date), let m = cal.dateInterval(of: .month, for: date) {
            let from = time.ms(m.start), to = time.ms(m.end), yearEnd = time.ms(y.end)
            let all = lines(model: model, from: time.ms(y.start), to: max(yearEnd, now + 60 * DAY))
            let month = all.filter { $0.start >= from && $0.start < to }
            // 月ごとの定額の交通費は、月ごとに1回ずつ足す
            let byMonth = Dictionary(grouping: all.filter { $0.start < yearEnd }) { cal.component(.month, from: time.date($0.start)) }
            s.year = byMonth.values.reduce(0) { $0 + total($1, model.employers) }
            s.done = total(month.filter { $0.end <= now }, model.employers)
            s.planned = max(0, total(month, model.employers) - s.done)
            s.next = all.first { $0.end > now }
            for e in model.employers {
                let mine = month.filter { $0.employerId == e.id }
                s.byEmployer[e.id] = .init(shifts: mine.count, minutes: Payroll.summary(mine).workMinutes, total: total(mine, [e]))
            }
        }
        let today = time.startOfDay(now)
        s.payday = upcomingPayments(model: model).first { $0.period.payday >= today && ($0.confirmed ?? $0.amount) > 0 }
        memo = (key, s)
        return s
    }

    /// 今月の勤務の見込み（勤務した日で数える）
    static func monthTotal(model: AppModel) -> Int {
        guard !model.employers.isEmpty, let m = model.time.calendar.dateInterval(of: .month, for: model.time.date(model.now)) else { return 0 }
        return total(lines(model: model, from: model.time.ms(m.start), to: model.time.ms(m.end)), model.employers)
    }

    /// 合計（月ごとに定額の交通費も入れる。支給の額と同じ数え方）
    static func total(_ lines: [ShiftLine], _ employers: [MTEmployer]) -> Int {
        employers.reduce(0) { sum, e in sum + Payroll.periodTotal(lines.filter { $0.employerId == e.id }, profile: e.pay) }
    }

    /// 次の支給から、いまの締め期間の支給までを、支給日の順に
    static func upcomingPayments(model: AppModel) -> [Payment] {
        model.employers.flatMap { e -> [Payment] in
            let next = PaySchedule.nextPayPeriod(after: model.now, profile: e.pay, time: model.time)
            let cur = PaySchedule.period(containing: model.now, profile: e.pay, time: model.time)
            var periods = [next]
            while let last = periods.last, last.closing < cur.closing, periods.count < 14 {
                periods.append(PaySchedule.period(containing: last.to, profile: e.pay, time: model.time))
            }
            return periods.map { payment(model: model, employer: e, period: $0) }
        }
        .sorted { ($0.period.payday, $0.employer.name) < ($1.period.payday, $1.employer.name) }
    }
}

// MARK: - 給与の見込み

struct PayrollView: View {
    @Environment(AppModel.self) private var model
    @State private var document: TransferDocument?
    @State private var exporting = false
    @State private var monthOffset = 0
    @State private var employerID: String?
    @State private var exportOpen = false
    @State private var pendingExport: PayrollExport?

    var body: some View {
        let time = model.time
        let now = model.now
        let date = time.date(now)
        let currentMonth = time.calendar.dateInterval(of: .month, for: date).map { time.ms($0.start) } ?? time.startOfDay(now)
        let monthStart = time.addMonths(currentMonth, monthOffset)
        let monthEnd = time.addMonths(monthStart, 1)
        let employers = model.employers.filter { employerID == nil || $0.id == employerID }
        let employerIDs = Set(employers.map(\.id))
        let monthLines = PayrollMath.lines(model: model, from: monthStart, to: monthEnd).filter { employerIDs.contains($0.employerId) }
        let month = Payroll.summary(monthLines), monthTotal = PayrollMath.total(monthLines, employers)
        let payments = monthOffset == 0
            ? PayrollMath.upcomingPayments(model: model).filter { employerIDs.contains($0.employer.id) }
            : employers.map { employer in
                let period = PaySchedule.nextPayPeriod(after: monthStart, profile: employer.pay, time: time)
                return PayrollMath.payment(model: model, employer: employer, period: period)
            }
        List {
            Section {
                if model.employers.count > 1 {
                    Picker("勤務先", selection: $employerID) {
                        Text("すべての勤務先").tag(String?.none)
                        ForEach(model.employers) { employer in Text(employer.name).tag(Optional(employer.id)) }
                    }
                }
                HStack {
                    Button("前の月", systemImage: "chevron.left") { monthOffset -= 1 }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                    Spacer()
                    Text(time.date(monthStart).formatted(.dateTime.year().month(.wide))).font(.headline)
                    Spacer()
                    Button("次の月", systemImage: "chevron.right") { monthOffset += 1 }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                if monthOffset != 0 {
                    Button("今月に戻る", systemImage: "calendar") { monthOffset = 0 }
                }
            }
            // 1段目は今月の合計だけ。内訳は勤務・支給・勤務先へ進んで見る
            Section {
                LayerHero(value: yen(monthTotal), caption: "勤務した日で数えた見込み", tint: .green)
                    .animation(.snappy, value: monthTotal)
            }
            .listRowBackground(Color.clear)
            if model.employers.isEmpty {
                Section { NavigationLink { EmployersView() } label: { LayerRow(title: "勤務先を登録", symbol: "plus", tint: .blue) } }
            } else {
                Section {
                    NavigationLink { PayrollShiftsView(from: monthStart, to: monthEnd, employerID: employerID) } label: {
                        LayerRow(title: "勤務", symbol: "briefcase.fill", tint: .orange,
                                 value: month.shifts == 0 ? "なし" : "\(month.shifts)回・\(durationLabel(month.workMinutes))")
                    }
                    if employers.count > 1 {
                        NavigationLink { PayrollByEmployerView(from: monthStart, to: monthEnd) } label: {
                            LayerRow(title: "勤務先ごと", symbol: "building.2.fill", tint: .blue, value: "\(employers.count)か所")
                        }
                    }
                }
                Section(monthOffset == 0 ? "これからの支給" : "この月の支給") {
                    ForEach(payments.sorted { ($0.period.payday, $0.employer.name) < ($1.period.payday, $1.employer.name) }, id: \.key) { p in
                        NavigationLink { PaymentScreen(employerID: p.employer.id, period: p.period) } label: { paymentRow(p) }
                    }
                }
            }

            Section {
                Button("給与データを書き出す", systemImage: "square.and.arrow.up") { exportOpen = true }
                    .disabled(employers.isEmpty)
            }
        }
        .navigationTitle("給与の見込み")
        .sheet(isPresented: $exportOpen, onDismiss: writePendingExport) {
            PayrollExportSheet(employerID: employerID, initialMonth: model.time.date(monthStart)) { pendingExport = $0 }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "my-time-payroll") { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
            document = nil
        }
    }

    private func writePendingExport() {
        guard let pendingExport else { return }
        self.pendingExport = nil
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            document = TransferDocument(text: String(decoding: try encoder.encode(pendingExport), as: UTF8.self))
            exporting = true
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    /// 支給日と金額だけ。締めの期間・差額・勤務は進んだ先で
    private func paymentRow(_ payment: PayrollMath.Payment) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: payment.employer.pay.symbol, tint: Color(hex: payment.employer.pay.color))
            VStack(alignment: .leading, spacing: 1) {
                Text(model.time.dayLabel(payment.period.payday))
                Text(payment.employer.name + (payment.confirmed != nil ? "・確定" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(yen(payment.confirmed ?? payment.amount)).font(.body.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
        }
    }
}

/// 給与の見込み › 勤務：日付と金額の一覧。押すと1回ごとの内訳
struct PayrollShiftsView: View {
    var from: EpochMs
    var to: EpochMs
    var employerID: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = PayrollMath.lines(model: model, from: from, to: to).filter { employerID == nil || $0.employerId == employerID }
        let done = lines.filter { $0.end <= model.now }, next = lines.filter { $0.end > model.now }
        List {
            if lines.isEmpty {
                ContentUnavailableView("この月の勤務はありません", systemImage: "briefcase")
                    .listRowBackground(Color.clear)
            }
            if !next.isEmpty { Section("これから") { ForEach(next) { ShiftPayRow(line: $0) } } }
            if !done.isEmpty { Section("終わった勤務") { ForEach(done.reversed()) { ShiftPayRow(line: $0) } } }
        }
        .navigationTitle("勤務")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 1回の勤務の行：日付・時刻・金額
struct ShiftPayRow: View {
    var line: ShiftLine
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink {
            ShiftPayScreen(eventId: parseOccurrenceId(line.id)?.masterId ?? line.id, start: line.start, end: line.end, openable: line.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.time.dayLabel(line.start))
                    Text("\(model.employer(line.employerId)?.name ?? line.title)・\(model.hm(line.start))〜\(model.hm(line.end))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer()
                if line.best.belowLegalBreak { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
                Text(yen(line.best.total)).fontWeight(.semibold).monospacedDigit()
            }
        }
    }
}

/// 給与の見込み › 勤務先ごと
struct PayrollByEmployerView: View {
    var from: EpochMs
    var to: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = PayrollMath.lines(model: model, from: from, to: to)
        List(model.employers, id: \.id) { e in
            NavigationLink { PayrollShiftsView(from: from, to: to, employerID: e.id) } label: {
                LayerRow(title: e.name, symbol: e.pay.symbol, tint: Color(hex: e.pay.color), value: yen(PayrollMath.total(lines, [e])), strong: true)
            }
        }
        .navigationTitle("勤務先ごと")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 給与の見込み › 支給：金額 → 締めの期間・勤務・実際の支給額
struct PaymentScreen: View {
    var employerID: String
    var period: PayPeriod
    @Environment(AppModel.self) private var model
    @State private var editing: PayrollMath.Payment?

    var body: some View {
        List {
            if let employer = model.employer(employerID) {
                let p = PayrollMath.payment(model: model, employer: employer, period: period)
                Section {
                    LayerHero(value: yen(p.confirmed ?? p.amount),
                              caption: "\(model.time.dayLabel(period.payday)) 支給・\(p.confirmed == nil ? "見込み" : "確定")", tint: .green)
                }
                .listRowBackground(Color.clear)
                Section {
                    LabeledContent("締めの期間", value: "\(model.time.dayLabel(period.from))〜\(model.time.dayLabel(period.closing))")
                    if let c = p.confirmed {
                        LabeledContent("見込み", value: yen(p.amount))
                        LabeledContent("差額", value: yen(c - p.amount))
                    }
                    Button(p.confirmed == nil ? "実際の支給額を記録" : "支給額を直す", systemImage: "square.and.pencil") { editing = p }
                }
                if !p.lines.isEmpty { Section("勤務 \(p.lines.count)回") { ForEach(p.lines) { ShiftPayRow(line: $0) } } }
            } else {
                ContentUnavailableView("勤務先が見つかりません", systemImage: "briefcase")
            }
        }
        .navigationTitle(model.employer(employerID)?.name ?? "支給")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { ConfirmPaySheet(payment: $0, amountText: $0.confirmed.map(String.init) ?? "") }
    }
}

private struct ConfirmPaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let payment: PayrollMath.Payment
    @State var amountText: String
    @State private var confirmRemoval = false

    private var amount: Int? { parsePayrollAmount(amountText) }

    var body: some View {
        NavigationStack {
            Form {
                Section(payment.employer.name) {
                    LabeledContent("締め日", value: model.time.dayLabel(payment.period.closing))
                    LabeledContent("支給日", value: model.time.dayLabel(payment.period.payday))
                    LabeledContent("見込み", value: yen(payment.amount))
                }
                Section("実際の支給額") {
                    TextField("円", text: $amountText).keyboardType(.numberPad)
                    if let amount {
                        LabeledContent("見込みとの差額", value: yen(amount - payment.amount))
                    } else if !amountText.isEmpty {
                        Text("円単位の金額を入力してください。").font(.caption).foregroundStyle(.orange)
                    }
                }
                if payment.confirmed != nil {
                    Button("確定を取り消す", role: .destructive) { confirmRemoval = true }
                }
            }
            .navigationTitle("給与明細を記録")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("確定") {
                        guard let amount else { return }
                        if model.confirmPay(ConfirmedPay(employerId: payment.employer.id, closing: payment.period.closing,
                                                         amount: amount, confirmedAt: model.now)) {
                            dismiss()
                        }
                    }.disabled(amount == nil)
                }
            }
            .confirmationDialog("確定額を取り消しますか？", isPresented: $confirmRemoval) {
                Button("確定を取り消す", role: .destructive) {
                    if model.confirmPay(nil, removing: payment.key) { dismiss() }
                }
            }
        }
    }
}

private struct PayrollExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var employerID: String?
    let initialMonth: Date
    let save: (PayrollExport) -> Void
    @State private var months = 1
    @State private var includeConfirmed = true
    @State private var includeShifts = true

    var body: some View {
        let time = model.time
        let start = time.ms(initialMonth)
        let end = time.addMonths(start, months)
        let employees = model.employers.filter { employerID == nil || $0.id == employerID }
        let lines = PayrollMath.lines(model: model, from: time.addMonths(start, -1), to: time.addMonths(end, 1))
        let payload = PayrollExport.selected(employers: employees, lines: lines, confirmed: includeConfirmed ? model.confirmedPays : [],
                                             from: start, to: end, now: model.now, includeShifts: includeShifts, time: time)
        NavigationStack {
            Form {
                Section("範囲") {
                    LabeledContent("開始月", value: initialMonth.formatted(.dateTime.year().month(.wide)))
                    Picker("書き出す月数", selection: $months) {
                        Text("1か月").tag(1)
                        Text("3か月").tag(3)
                        Text("6か月").tag(6)
                    }
                    Picker("勤務先", selection: $employerID) {
                        Text("すべての勤務先").tag(String?.none)
                        ForEach(model.employers) { employer in Text(employer.name).tag(Optional(employer.id)) }
                    }
                    Toggle("勤務の明細を含める", isOn: $includeShifts)
                    Toggle("確定額を含める", isOn: $includeConfirmed)
                }
                Section("書き出す件数") {
                    LabeledContent("勤務の明細", value: "\(payload.shifts.count)件")
                    LabeledContent("給与の締め期間", value: "\(payload.periods.count)件")
                    LabeledContent("うち確定額あり", value: "\(payload.periods.filter { $0.confirmedAmount != nil }.count)件")
                }
            }
            .navigationTitle("給与データを書き出す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ファイルに保存") {
                        save(payload)
                        dismiss()
                    }.disabled(payload.periods.isEmpty && payload.shifts.isEmpty)
                }
            }
        }
    }

}
