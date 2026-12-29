import SwiftUI
import MyTimeCore

/// 予定の「出発」：いつ・どこから・どうやって着くかを1本の線で見せる。
/// いちばん上は時刻と線だけ。間に合わないときだけ1行の知らせを足し、地図・時間・出発地は下で変える。
/// 授業は日ごと・曜日ごとに出発時刻を手で決められる。もうそこにいる予定（続く授業など）は出発しない
struct DepartureSection: View {
    var occurrence: EventOccurrence
    /// 出発（詳細の画面で決めて渡す。設定を変えたときに描き直されるように）
    var decision: DepartureDecision
    @Environment(AppModel.self) private var model

    private var isClass: Bool { Departure.isClass(occurrence.event) }

    /// 予定の詳細の札に出すひとこと。出かけない予定（家・オンライン・場所なし）は nil
    static func caption(_ d: DepartureDecision) -> String? {
        switch d {
        case .leave(let l):
            if l.late > 0 { return l.estimated ? "移動時間を確かめる" : "\(durationLabel(l.late))遅れそう" }
            return "\(l.chained ? "前の予定から" : "移動")\(durationLabel(l.minutes))"
        case .none(let r):
            switch r {
            case .stays, .samePlace: return "もうその場所にいます"
            case .covered: return "移動の予定のあと"
            case .zero: return nil
            case .unknownTime: return "移動時間がありません"
            case .allDay, .cancelled, .home, .online, .noPlace: return nil
            }
        }
    }

    var body: some View {
        switch decision {
        case .leave(let leave): leaving(leave)
        case .none(let reason): staying(reason)
        }
    }

    // MARK: 出発する

    @ViewBuilder
    private func leaving(_ leave: DepartureLeave) -> some View {
        Section {
            if isClass {
                NavigationLink { ClassDepartureSheet(occurrence: occurrence, current: leave) } label: { headline(leave) }
            } else {
                headline(leave)
            }
            TravelFlowDiagram(leave: leave, start: occurrence.start, symbol: symbol(leave))
                .contextMenu { menu(leave) }
                .accessibilityIdentifier("departure.flow")
            if let w = warning(leave) {
                Label(w.text, systemImage: w.symbol)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(w.tint)
                    .accessibilityIdentifier("departure.warning")
            }
        }
        Section {
            TravelRouteCard(occurrence: occurrence, leave: leave)
        }
        Section {
            if !leave.manual { timeRow(leave) }
            originRow(leave)
            if let back = Departure.returnTrip(after: occurrence) {
                LayerRow(title: "帰宅", symbol: "house.fill", tint: .indigo, value: "\(dayPrefix(back.arriveAt))\(model.hm(back.arriveAt))ごろ")
                    .accessibilityIdentifier("departure.return")
            }
        }
    }

    private func headline(_ leave: DepartureLeave) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(dayPrefix(leave.at) + model.hm(leave.at))
                .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.6)
            Text("に出発").font(.headline).foregroundStyle(.secondary)
            Spacer()
            if leave.manual {
                Text("手動").font(.caption.weight(.bold)).foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }
        }
        .contentShape(Rectangle())
    }

    /// 予定と違う日に出る・着くとき（日付をまたぐ）
    private func dayPrefix(_ at: EpochMs) -> String {
        if model.time.isSameDay(at, occurrence.start) { return "" }
        return at < occurrence.start ? "前日 " : "翌日 "
    }

    private func warning(_ l: DepartureLeave) -> (text: String, symbol: String, tint: Color)? {
        if l.late > 0 {
            // 場所どうしの時間が分からないときは、遅れると言い切らない
            if l.estimated { return ("この道の時間を確かめてください", "questionmark.circle.fill", .orange) }
            return ("すぐ出ても\(durationLabel(l.late))遅れます", "exclamationmark.triangle.fill", .red)
        }
        if let t = l.interrupts { return ("「\(t)」の途中で出ます", "scissors", .orange) }
        if l.at < model.now && occurrence.start > model.now { return ("出発の時刻を過ぎています", "clock.badge.exclamationmark.fill", .orange) }
        return nil
    }

    private func symbol(_ leave: DepartureLeave) -> String {
        let legs = Departure.legs(for: occurrence, leave: leave)
        if let ride = legs.first(where: { $0.mode.isRide }) ?? legs.first { return ride.mode.symbol }
        if leave.source == .shared, let c = model.employer(occurrence.event.employerId)?.pay.commute { return c.method.mapsMode.symbol }
        return AppleMaps.preferredMode.symbol
    }

    // MARK: 変える

    private func timeRow(_ leave: DepartureLeave?) -> some View {
        Menu {
            ForEach([5, 10, 15, 20, 30, 40, 45, 50, 60, 75, 90, 120], id: \.self) { m in
                Button { model.setTravelMinutes(m, for: occurrence, leave: leave) } label: {
                    if m == leave?.minutes { Label(durationLabel(m), systemImage: "checkmark") } else { Text(durationLabel(m)) }
                }
            }
            if occurrence.event.travelMinutes != nil || leave?.source == .route {
                Divider()
                Button("いつもの移動時間に戻す", systemImage: "arrow.uturn.backward") {
                    if let leave, leave.source == .route { Prefs.rememberRoute(from: leave.routeFrom, to: leave.routeTo, minutes: nil) }
                    save { x in
                        x["travelMinutes"] = nil
                        x["travelAuto"] = nil
                    }
                }
            }
        } label: { choice("移動時間", "clock.fill", .orange, leave.map { ($0.estimated ? "およそ" : "") + durationLabel($0.minutes) } ?? "決める") }
        .accessibilityIdentifier("departure.minutes")
    }

    /// どこから出発するか（自動・自宅・学校・前の予定の場所・出発しない）
    private func originRow(_ leave: DepartureLeave?) -> some View {
        let chosen = Departure.chosenOrigin(occurrence.event)
        return Menu {
            Button { setFrom(nil) } label: {
                if chosen == nil { Label("自動（前の予定から）", systemImage: "checkmark") } else { Text("自動（前の予定から）") }
            }
            ForEach(origins, id: \.self) { name in
                Button { setFrom(name) } label: {
                    if name == chosen { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
            Divider()
            Button("この予定は出発しない", systemImage: "nosign") { save { $0["travelMinutes"] = .number(0) } }
        } label: { choice("出発する場所", "location.fill", .blue, leave?.from ?? chosen ?? "自動") }
        .accessibilityIdentifier("departure.origin")
    }

    private func choice(_ title: String, _ symbol: String, _ tint: Color, _ value: String) -> some View {
        HStack(spacing: 8) {
            LayerRow(title: title, symbol: symbol, tint: tint, value: value)
            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// 長押し：よく使う操作
    @ViewBuilder
    private func menu(_ leave: DepartureLeave) -> some View {
        if let p = model.travelPlace(of: occurrence.event) {
            ForEach(AppleMaps.Mode.allCases) { m in
                Button("\(m.label)の経路を開く", systemImage: m.symbol) { Task { await AppleMaps.openDirections(to: p, mode: m) } }
            }
        }
        if leave.chained { Button("自宅から出発する", systemImage: "house") { setFrom(Departure.settings.home) } }
        Button("この予定は出発しない", systemImage: "nosign") { save { $0["travelMinutes"] = .number(0) } }
    }

    private var origins: [String] {
        var out = [Departure.settings.home, Departure.settings.classPlace]
        // 同じ日の前の予定の場所
        let day = model.time.startOfDay(occurrence.start)
        for o in model.myEvents(from: day, to: occurrence.start) where o.end <= occurrence.start {
            if let p = o.event.placeName, !p.isEmpty, !out.contains(p), p != occurrence.event.placeName { out.append(p) }
        }
        return out
    }

    private func save(travel: Bool = true, _ change: (inout [String: JSONValue]) -> Void) {
        guard let ev = model.events.first(where: { $0.id == occurrence.masterId }) else { return }
        var x = ev.extra?.objectValue ?? [:]
        change(&x)
        model.saveDeparture("出発を変えました", before: ev, extra: x, occurrence: occurrence, travel: travel)
    }
    private func setFrom(_ name: String?) {
        save(travel: occurrence.event.travelMinutes == 0) { x in
            x["departFrom"] = name.map { .object(["name": .string($0)]) }
            if x["travelMinutes"]?.intValue == 0 { x["travelMinutes"] = nil }
        }
    }

    // MARK: 出発しない

    @ViewBuilder
    private func staying(_ reason: DepartureReason) -> some View {
        Section {
            HStack(spacing: 12) {
                RowIcon(symbol: reason == .unknownTime ? "questionmark" : "figure.stand", tint: .gray)
                VStack(alignment: .leading, spacing: 2) {
                    Text(reason == .unknownTime ? "移動時間を決めてください" : "出発なし").font(.headline)
                    if let text = note(reason) { Text(text).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .accessibilityIdentifier("departure.none")
            switch reason {
            case .zero:
                if occurrence.event.startsWithTravel && occurrence.event.travelMinutes == nil {
                    Text("移動の経路は詳細スケジュールで変更できます。").font(.footnote).foregroundStyle(.secondary)
                } else {
                    timeRow(nil)
                }
            case .unknownTime:
                timeRow(nil)
                if isClass { NavigationLink("出発の時刻を決める") { ClassDepartureSheet(occurrence: occurrence, current: nil) } }
            case .samePlace:
                originRow(nil)
            // 続く授業は選べない。ほかの予定は、いちど家に帰る日だけ「自宅から」にできる
            case .stays where !isClass:
                originRow(nil)
            default: EmptyView()
            }
        }
    }

    private func note(_ reason: DepartureReason) -> String? {
        switch reason {
        case .stays(let title): return "「\(title)」から続けて同じ場所にいます"
        case .covered(let title): return "「\(title)」で移動します"
        case .samePlace: return "出発する場所と行き先が同じです"
        case .home: return "家での予定です"
        case .online: return "オンラインの予定です"
        case .noPlace: return "場所がありません"
        case .zero: return "移動なしにしています"
        case .cancelled: return "中止した予定です"
        case .allDay, .unknownTime: return nil
        }
    }
}

/// 授業の日の出発時刻を手で決める（この日だけ／毎週この曜日）
struct ClassDepartureSheet: View {
    var occurrence: EventOccurrence
    var current: DepartureLeave?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var at = Date()
    @State private var weekly = true

    private var day: EpochMs { model.time.startOfDay(occurrence.start) }
    private var weekday: Int { model.time.weekday(day) }
    private let names = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        Group {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    Text(occurrence.title).font(.headline)
                    Text("\(model.hm(occurrence.start))に開始").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                DatePicker("出発", selection: $at, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden().frame(height: 130).clipped()
                Picker("決め方", selection: $weekly) {
                    Text("毎週\(names[weekday])曜日").tag(true)
                    Text("この日だけ").tag(false)
                }
                .pickerStyle(.segmented)
                let minutes = Int((occurrence.start - model.time.ms(at)) / MINUTE)
                // 使われない早さの時刻は、保存する前に知らせる
                let limit = Departure.manualLimit(weekly: weekly)
                Text(minutes <= 0 ? "授業より前の時刻にしてください" : minutes > limit ? "\(limit / 60)時間前までにしてください" : "授業の\(minutes)分前に出発")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(minutes > 0 && minutes <= limit ? .orange : .red)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.top, 8)
            .navigationTitle("授業の日の出発")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("自動に戻す") {
                        Prefs.setClassDeparture(day: day, minute: nil)
                        // 「この日だけ」を戻すときは、毎週の時刻は残す
                        if weekly { Prefs.setClassDeparture(weekday: weekday, minute: nil) }
                        // 出発を変えたら、その日の朝の準備も新しい出発に合わせて置き直す
                        _ = try? model.repo.releaseAutoMorning(day: day, time: model.time)
                        model.reload(); dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let m = model.time.minutesOfDay(model.time.ms(at))
                        if weekly {
                            Prefs.setClassDeparture(day: day, minute: nil)
                            Prefs.setClassDeparture(weekday: weekday, minute: m)
                        } else {
                            Prefs.setClassDeparture(day: day, minute: m)
                        }
                        // 出発を変えたら、その日の朝の準備も新しい出発に合わせて置き直す
                        _ = try? model.repo.releaseAutoMorning(day: day, time: model.time)
                        model.reload(); dismiss()
                    }
                    .disabled(model.time.ms(at) >= occurrence.start
                              || occurrence.start - model.time.ms(at) > EpochMs(Departure.manualLimit(weekly: weekly)) * MINUTE)
                }
            }
            .onAppear {
                // はじめは今の出発時刻（無ければ自動の目安）
                let base = current?.at ?? Departure.suggestedClassLeave(occurrence)
                let onDay = day + EpochMs(model.time.minutesOfDay(base)) * MINUTE
                at = model.time.date(onDay)
                weekly = Prefs.classDeparture(day: day) == nil
            }
        }
    }
}
