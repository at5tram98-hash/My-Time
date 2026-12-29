import SwiftUI
import MyTimeCore

/// 1回の勤務の給与。勤務先の条件があればそれで、無ければ予定に入れた時給で計算する
@MainActor
struct ShiftPay {
    var employer: MTEmployer?
    var wage: Double?
    var result: ShiftPayResult

    var total: Int { result.total }

    init?(event: MTEvent, start: EpochMs, end: EpochMs, model: AppModel) {
        let details = event.extra?["spec"]?["details"]
        employer = model.employer(event.employerId)
        wage = employer?.pay.hourlyWage ?? details?["hourlyWage"]?.doubleValue
        guard let r = PayCalculator.shift(event: event, start: start, end: end, employer: employer, time: model.time) else { return nil }
        result = r
    }

    /// 詳細の1行に出す値
    static func summary(_ event: MTEvent, start: EpochMs, end: EpochMs, model: AppModel) -> String? {
        guard let p = ShiftPay(event: event, start: start, end: end, model: model), p.wage != nil else { return nil }
        return yen(p.total)
    }
}

/// 予定の詳細 › 給与：合計 → 内訳（時給 × 実働・割増・交通費）→ 勤務先の条件
struct ShiftPayScreen: View {
    var eventId: String
    var start: EpochMs
    var end: EpochMs
    /// 給与の見込みから来たとき：もとの予定を開く行を出す（予定の詳細から来たときは出さない）
    var openable: String?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        List {
            if let ev = model.analysisEvents.first(where: { $0.id == eventId }) {
                // 繰り返しの1回だけを変えたときは、その回の内容で計算する
                let occ = model.visibleEvents(from: start - 1, to: end + 1, includeStruck: true).first { $0.masterId == ev.id && $0.start == start }
                let shown = occ?.event ?? ev
                let pay = ShiftPay(event: shown, start: start, end: end, model: model)
                if let pay, let wage = pay.wage, let hourly = Int(exactly: wage.rounded()), hourly >= 0 {
                    let r = pay.result
                    Section {
                        LayerHero(value: yen(r.total), caption: "この勤務の見込み", tint: .green)
                    }
                    .listRowBackground(Color.clear)
                    Section("内訳") {
                        line("基本給", "\(yen(hourly)) × \(durationLabel(r.workMinutes))", yen(r.basePay))
                        if r.premiumPay > 0 { line("割増", nil, yen(r.premiumPay)) }
                        if let p = pay.employer?.pay, p.transportMode == .monthly {
                            line("交通費（月額）", "期間の合計にのみ加算", yen(max(0, p.transportAmount)))
                        } else if r.transport > 0 { line("交通費", nil, yen(r.transport)) }
                        if r.breakMinutes > 0 && r.premiumPay > 0, pay.employer?.pay.premiums.contains(where: { $0.kind == .night }) == true,
                           shown.extra?["spec"]?["details"]?["nightBreakMinutes"]?.intValue == nil {
                            Text("深夜の休憩は勤務時間の割合で見積もっています。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    time(r)
                } else {
                    Section {
                        ContentUnavailableView("時給がまだありません", systemImage: "yensign.circle",
                                               description: Text("勤務先を選んで時給を決めると、給与の見込みが出ます。"))
                    }
                    .listRowBackground(Color.clear)
                    if let pay { time(pay.result) }
                }
                if let openable, !ev.isArchived {
                    Section { Button { router.open(.event(openable)) } label: { LayerRow(title: "予定を開く", symbol: "calendar", tint: .red, value: model.time.dayLabel(start)) } }
                }
                Section("勤務先") {
                    if model.employers.isEmpty {
                        NavigationLink { EmployersView() } label: { LayerRow(title: "勤務先を登録", symbol: "plus", tint: .blue) }
                    } else {
                        Picker("勤務先", selection: Binding(get: { ev.employerId }, set: { setEmployer(ev, $0) })) {
                            Text("なし").tag(String?.none)
                            ForEach(model.employers, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                        if let emp = model.employer(ev.employerId) {
                            NavigationLink { EmployerEditor(employerId: emp.id) } label: {
                                LayerRow(title: "時給と条件", symbol: "yensign", tint: .green,
                                         value: emp.pay.hourlyWage.flatMap { Int(exactly: $0.rounded()) }.map { yen($0) } ?? "未設定")
                            }
                        }
                    }
                }
                if let occ, !ev.isArchived {
                    Section {
                        Toggle(isOn: Binding(get: { isShiftPending(shown) }, set: { model.setShiftPending([occ], pending: $0) })) {
                            LayerRow(title: "調整中", symbol: "hourglass", tint: .orange)
                        }
                        .tint(.orange)
                    } footer: { Text("まだ決まっていないシフトに付けておく印です。") }
                }
            } else {
                ContentUnavailableView("予定が見つかりません", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("給与")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ title: String, _ how: String?, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let how { Text(how).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
            }
            Spacer()
            Text(value).fontWeight(.semibold).monospacedDigit().contentTransition(.numericText())
        }
    }

    @ViewBuilder
    private func time(_ r: ShiftPayResult) -> some View {
        Section {
            LabeledContent("勤務", value: "\(model.hm(start))〜\(model.hm(end))").monospacedDigit()
            LabeledContent("休憩", value: r.breakMinutes == 0 ? "なし" : durationLabel(r.breakMinutes))
            LabeledContent("実働", value: durationLabel(r.workMinutes))
        } header: { Text("時間") } footer: {
            if r.belowLegalBreak {
                Label("休憩が法律の最低限より短い条件です", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    private func setEmployer(_ ev: MTEvent, _ id: String?) {
        guard ev.employerId != id else { return }
        var e = ev
        e.employerId = id
        withAnimation(.snappy) {
            _ = model.perform("勤務先を変えました", undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
        }
    }
}
