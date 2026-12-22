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
            Section {
                NavigationLink { PayrollView() } label: {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "yensign.circle.fill", tint: .green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("給与の見込み")
                            Text(nextPaySummary).font(.caption).foregroundStyle(.secondary).lineLimit(beta ? 2 : 1)
                        }
                    }
                }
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
                Text("勤務の予定に勤務先を選ぶと、ここで決めた時給・休憩・交通費・締め日で給与の見込みを出します。登録できる数に上限はありません。")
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

    private var nextPaySummary: String {
        let list = PayrollMath.nextPayments(model: model)
        guard let first = list.min(by: { $0.period.payday < $1.period.payday }) else { return "勤務先を登録すると表示します" }
        return "次の支給 \(model.time.dayLabel(first.period.payday))・\(yen(list.filter { $0.period.payday == first.period.payday }.reduce(0) { $0 + $1.amount }))"
    }

    private func employerRow(_ e: MTEmployer) -> some View {
        let p = e.pay
        return HStack(spacing: 12) {
            Image(systemName: p.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: p.color).inkOnFill)
                .frame(width: 30, height: 30).background(Color(hex: p.color).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.name).lineLimit(beta ? 3 : nil)
                Text(p.hourlyWage.map { "時給 \(yen(Int($0)))" } ?? "時給 未設定").font(.caption).foregroundStyle(.secondary)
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
            }
            // 勤務先への移動（Apple マップで出発時刻と乗り場を決める）
            do {
                Section {
                    NavigationLink { BetaCommuteSettings(profile: $p, name: name) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("勤務先への移動", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.body.weight(.medium))
                            if let commute = p.commute {
                                Text("\(commute.method.title) · 移動と余裕で\(commute.totalMinutes)分")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .contentTransition(.numericText())
                            }
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("beta.work.open")
                    .betaAnimation(value: p.commute)
                }
            }
            Section {
                LabeledContent("時給") {
                    TextField("円", value: $p.hourlyWage, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                Picker("計算の単位", selection: $p.unitMinutes) {
                    ForEach([1, 5, 10, 15, 30], id: \.self) { Text($0 == 1 ? "1分単位" : "\($0)分単位").tag($0) }
                }
                if p.unitMinutes > 1 {
                    Picker("単位の端数", selection: $p.unitRounding) { ForEach(PayRounding.allCases, id: \.self) { Text($0.label).tag($0) } }
                }
                Picker("円の端数", selection: $p.yenRounding) { ForEach(PayRounding.allCases, id: \.self) { Text($0.label).tag($0) } }
            } header: { Text("給与") } footer: {
                // 例：18:30〜22:00 の勤務でいくらになるか（条件を変えるとすぐ変わる）
                let d0 = model.time.startOfDay(model.now)
                if let r = PayCalculator.shift(start: d0 + 18 * HOUR + 30 * MINUTE, end: d0 + 22 * HOUR, profile: p, time: model.time), p.hourlyWage != nil {
                    Text("例：18:30〜22:00 の勤務なら 給与 \(yen(r.pay))＋交通費 \(yen(r.transport))＝\(yen(r.total))")
                        .contentTransition(.numericText())
                } else {
                    Text("時給を入れると、18:30〜22:00 の勤務でいくらになるかをここに出します。")
                }
            }
            Section {
                Picker("交通費", selection: $p.transportMode) { ForEach(TransportMode.allCases, id: \.self) { Text($0.label).tag($0) } }
                if p.transportMode != .none {
                    LabeledContent(p.transportMode == .oneWay || p.transportMode == .roundTrip ? "片道の運賃" : "金額") {
                        TextField("円", value: $p.transportAmount, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                }
            } header: { Text("交通費") }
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
            } header: { Text("休憩") } footer: {
                Text("「以上」はちょうどの時間も含みます（例：4時間以上なら 4:00 の勤務も休憩あり、4時間を超えたらなら 4:01 から）。勤務時間が長いほうの条件を使います。予定に休憩を入力したときはそちらを優先します。法律では6時間を超えると45分、8時間を超えると60分以上の休憩が必要です（下回る勤務には印を出します）。")
            }
            Section {
                ForEach($p.premiums) { $r in
                    Picker("種類", selection: $r.kind) { ForEach(PremiumRule.Kind.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Stepper("割増 \(Int((r.rate * 100).rounded()))%", value: $r.rate, in: 0...1, step: 0.05)
                    switch r.kind {
                    case .overtime: Stepper("実働 \(r.thresholdMinutes / 60)時間を超えた分", value: $r.thresholdMinutes, in: 60...720, step: 30)
                    case .night:
                        Stepper("\(r.fromMinute / 60)時から", value: $r.fromMinute, in: 0...(23 * 60), step: 60)
                        Stepper("\(r.toMinute / 60)時まで", value: $r.toMinute, in: 0...(23 * 60), step: 60)
                    case .weekday:
                        WeekdayChips(selection: $r.weekdays)
                    }
                }
                .onDelete { p.premiums.remove(atOffsets: $0) }
                Button("割増を追加", systemImage: "plus") { p.premiums.append(PremiumRule(kind: .night, rate: 0.25)) }
            } header: { Text("割増") } footer: {
                Text("勤務先の決まりに合わせて登録します（自動では足しません）。複数の割増は足し合わせます（例：深夜25%＋時間外25%＝50%増し）。深夜の割増は勤務の時間帯で計算し、休憩がどこで取られたかは分からないため差し引きません（休憩が深夜にかかる場合は実際より少し多めになります）。")
            }
            Section {
                GlassSlider(value: $p.closingDay, steps: Array(1...28) + [0], label: { $0 == 0 ? "月末" : "\($0)日" }, tint: .green, symbol: "calendar", title: "締め日")
                Picker("支給", selection: $p.paydayMonthOffset) {
                    Text("当月").tag(0); Text("翌月").tag(1); Text("翌々月").tag(2)
                }
                Picker("支給日", selection: $p.paydayDay) {
                    Text("月末").tag(0)
                    ForEach(1...31, id: \.self) { Text("\($0)日").tag($0) }
                }
            } header: { Text("締め日と支給日") } footer: {
                let per = PaySchedule.period(containing: model.now, profile: p, time: model.time)
                Text("いまの勤務は \(model.time.dayLabel(per.from))〜\(model.time.dayLabel(per.closing)) の分として、\(model.time.dayLabel(per.payday)) に支給されます。")
            }
            Section {
                GlassSlider(value: $p.noticeMinutes, steps: [5, 10, 15, 20, 30, 45, 60, 90, 120], label: { "\($0)分前" }, tint: .orange, symbol: "bell.fill", title: "勤務の")
            } header: { Text("案内") } footer: { Text("ロック画面とダイナミックアイランドに、この時刻から勤務の終わりまで出します（iOS の状態によっては出ないこともあります。そのときは通知で知らせます）。") }
            Section {
                // 持ち物は「持ち物の管理」と同じ画面で決める（その場で保存）
                NavigationLink {
                    SourceBelongingsEditor(source: "workplace:\(employerId)", title: name.isEmpty ? "勤務先" : name, icon: "briefcase.fill", tint: .orange)
                } label: {
                    HStack {
                        Label("勤務時の持ち物", systemImage: "bag")
                        Spacer()
                        let n = model.belongingsSelection(source: "workplace:\(employerId)").count
                        Text(n == 0 ? "なし" : "\(n)点").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("この勤務先のシフトで共通して使います。持ち物センターの「持ち物の管理」からも同じ一覧を開けます。")
            }
            Section("場所とメモ") {
                if !beta { TextField("住所・場所", text: $p.address) }
                TextField("メモ", text: $p.memo, axis: .vertical).lineLimit(2...6)
            }
        }
        .navigationTitle(name.isEmpty ? "勤務先" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
        }
        .sensoryFeedback(.success, trigger: saved)
        .onAppear {
            guard !loaded, let e = model.employer(employerId) else { return }
            name = e.name; p = e.pay; belongings = model.belongingsSelection(source: "workplace:\(employerId)"); loaded = true
        }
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
        let occurrences = expandAll(model.analysisEvents, from: from, to: to, time: model.time)
            .filter { $0.event.calendarId == MTCalendar.selfId && $0.start >= from && $0.start < to }
        return Payroll.lines(occurrences: occurrences, employers: model.employers, time: model.time)
    }

    static func payment(model: AppModel, employer e: MTEmployer, period per: PayPeriod) -> Payment {
        let ls = lines(model: model, from: per.from, to: per.to).filter { $0.employerId == e.id }
        let confirmed = model.confirmedPays.first { $0.employerId == e.id && $0.closing == per.closing }?.amount
        return Payment(employer: e, period: per, amount: Payroll.periodTotal(ls, profile: e.pay), confirmed: confirmed, lines: ls)
    }

    /// 勤務先ごとの次の支給
    static func nextPayments(model: AppModel) -> [Payment] {
        model.employers.map { payment(model: model, employer: $0, period: PaySchedule.nextPayPeriod(after: model.now, profile: $0.pay, time: model.time)) }
    }

    /// 次の支給と、いまの締め期間（支給がその後のとき）を、支給日の順に
    static func upcomingPayments(model: AppModel) -> [Payment] {
        model.employers.flatMap { e -> [Payment] in
            let next = PaySchedule.nextPayPeriod(after: model.now, profile: e.pay, time: model.time)
            let cur = PaySchedule.period(containing: model.now, profile: e.pay, time: model.time)
            return (cur.closing == next.closing ? [next] : [next, cur]).map { payment(model: model, employer: e, period: $0) }
        }
        .sorted { ($0.period.payday, $0.employer.name) < ($1.period.payday, $1.employer.name) }
    }
}

// MARK: - 給与の見込み

struct PayrollView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var editing: PayrollMath.Payment?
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
        let month = Payroll.summary(monthLines)
        let payments = monthOffset == 0
            ? PayrollMath.upcomingPayments(model: model).filter { employerIDs.contains($0.employer.id) }
            : employers.map { employer in
                let period = PaySchedule.period(containing: monthStart, profile: employer.pay, time: time)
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
            Section("勤務日ベースの見込み") {
                LabeledContent("給与・交通費", value: yen(month.total))
                LabeledContent("勤務の回数", value: "\(month.shifts)回")
                LabeledContent("勤務時間", value: formatDuration(EpochMs(month.workMinutes) * MINUTE))
                if monthOffset == 0 {
                    let d0 = time.startOfDay(now)
                    let weekStart = time.addDays(d0, -time.weekday(d0))
                    let today = Payroll.summary(PayrollMath.lines(model: model, from: d0, to: time.addDays(d0, 1))
                        .filter { employerIDs.contains($0.employerId) })
                    let week = Payroll.summary(PayrollMath.lines(model: model, from: weekStart, to: time.addDays(weekStart, 7))
                        .filter { employerIDs.contains($0.employerId) })
                    LabeledContent("今日", value: yen(today.total))
                    LabeledContent("今週", value: yen(week.total))
                }
            }
            Section(monthOffset == 0 ? "これからの支給" : "選んだ月の締めと支給") {
                if payments.isEmpty {
                    ContentUnavailableView {
                        Label("勤務先がありません", systemImage: "briefcase")
                    } actions: {
                        NavigationLink("勤務先を登録") { EmployersView() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                ForEach(payments.sorted { ($0.period.payday, $0.employer.name) < ($1.period.payday, $1.employer.name) }, id: \.key) { payment in
                    Button {
                        editing = payment
                    } label: {
                        paymentRow(payment)
                    }
                    .buttonStyle(.plain)
                }
            }

            if employers.count > 1 {
                Section("勤務先ごとの合計") {
                    ForEach(employers) { employer in
                        let summary = Payroll.summary(monthLines.filter { $0.employerId == employer.id })
                        LabeledContent {
                            Text(yen(summary.total)).monospacedDigit()
                        } label: {
                            Label("\(employer.name)（\(summary.shifts)回）", systemImage: employer.pay.symbol)
                        }
                    }
                }
            }
            Section("選んだ月の勤務") {
                if monthLines.isEmpty {
                    Text("この月の勤務はありません。").foregroundStyle(.secondary)
                }
                ForEach(monthLines) { line in
                    Button { router.open(.event(line.id)) } label: {
                        shiftRow(line)
                    }
                    .buttonStyle(.plain)
                }
            }

            Section {
                Button("給与データを書き出す", systemImage: "square.and.arrow.up") { exportOpen = true }
                    .disabled(employers.isEmpty)
            }
        }
        .navigationTitle("給与の見込み")
        .sheet(item: $editing) { payment in
            ConfirmPaySheet(payment: payment, amountText: payment.confirmed.map(String.init) ?? "")
        }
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

    private func paymentRow(_ payment: PayrollMath.Payment) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent {
                Text(yen(payment.confirmed ?? payment.amount)).monospacedDigit().font(.headline)
            } label: {
                Label(payment.employer.name, systemImage: payment.employer.pay.symbol)
                    .foregroundStyle(Color(hex: payment.employer.pay.color), .primary)
            }
            Text("\(model.time.dayLabel(payment.period.payday))支給・\(model.time.dayLabel(payment.period.from))〜\(model.time.dayLabel(payment.period.closing))締め")
                .font(.caption).foregroundStyle(.secondary)
            if let confirmed = payment.confirmed {
                Text("確定 · 見込み \(yen(payment.amount)) · 差額 \(yen(confirmed - payment.amount))").font(.caption)
            } else {
                Text("見込み · 勤務\(payment.lines.count)回").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func shiftRow(_ line: ShiftLine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(yen(line.best.total)).monospacedDigit()
            } label: {
                Text(model.employer(line.employerId)?.name ?? line.title).font(.subheadline.weight(.semibold))
            }
            let time = model.time
            let end = time.isSameDay(line.start, line.end) ? time.hm(line.end) : time.dayLabel(line.end) + " " + time.hm(line.end)
            Text("\(time.dayLabel(line.start)) \(time.hm(line.start))〜\(end)")
                .font(.caption).foregroundStyle(.secondary)
            Text("実働の見込み \(formatDuration(EpochMs(line.best.workMinutes) * MINUTE))・休憩 \(line.best.breakMinutes)分")
                .font(.caption).foregroundStyle(.secondary)
            if line.best.belowLegalBreak {
                Label("休憩時間を確認", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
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

// MARK: - 予定の詳細：勤務（給与の内訳）

struct ShiftWorkSection: View {
    var event: MTEvent
    var start: EpochMs
    var end: EpochMs
    @Environment(AppModel.self) private var model

    var body: some View {
        let emp = model.employer(event.employerId)
        Section {
            if let emp {
                let brk = event.extra?["spec"]?["details"]?["breakMinutes"]?.intValue.map(Int.init)
                if let r = PayCalculator.shift(start: start, end: end, profile: emp.pay, breakOverride: brk, time: model.time) {
                    if emp.pay.hourlyWage == nil {
                        NavigationLink { EmployerEditor(employerId: emp.id) } label: {
                            Label("時給を入れると給与を計算します", systemImage: "yensign.circle").foregroundStyle(Color.accentColor)
                        }
                    }
                    // 大きな数字＋内訳（休憩を引いた実働 × 時給 ＋ 交通費）
                    VStack(alignment: .leading, spacing: 4) {
                        Text("合計の見込み").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(yen(r.total)).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text("実働 \(hm(r.workMinutes))（予定 \(hm(r.scheduledMinutes)) − 休憩 \(r.breakMinutes)分）" + (r.transport > 0 ? "・交通費 \(yen(r.transport))" : ""))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    if r.belowLegalBreak { Label("休憩が法律の最低限より短い条件です", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
                }
            } else {
                Label("勤務先を選ぶと給与を計算します（右上の「編集」› 勤務先）", systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
            }
        } header: {
            Label(emp?.name ?? "勤務", systemImage: emp?.pay.symbol ?? "briefcase.fill").foregroundStyle(Color(hex: emp?.pay.color ?? "#FF9F0A")).textCase(nil)
        }
    }

    private func hm(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)時間" : "\(m / 60)時間\(m % 60)分" }
}
