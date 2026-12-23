import SwiftUI
import MyTimeCore

/// 予定の詳細の「出発」：いつ・どこから出るか。授業は日ごと・曜日ごとに出発時刻を手で決められる。
/// 前の授業から続く授業は出発しない（選べない）。
struct DepartureSection: View {
    var occurrence: EventOccurrence
    /// 出発（詳細の画面で決めて渡す。設定を変えたときに描き直されるように）
    var leave: DepartureLeave?
    var continues: Bool
    @Environment(AppModel.self) private var model

    private var isClass: Bool { Departure.isClass(occurrence.event) }

    var body: some View {
        if continues || leave != nil || isClass {
            Section {
                if continues {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "figure.walk", tint: .gray)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("出発なし").font(.headline).foregroundStyle(.secondary)
                            Text("前の授業から続くため（間が\(Departure.settings.classGapHours)時間未満）").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                } else {
                    if isClass {
                        NavigationLink { ClassDepartureSheet(occurrence: occurrence, current: leave) } label: { mainRow(leave) }
                    } else {
                        mainRow(leave)
                    }
                    fromRow(leave)
                }
            }
        }
    }

    private func mainRow(_ leave: DepartureLeave?) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: "figure.walk.departure", tint: leave == nil ? .gray : .orange)
            VStack(alignment: .leading, spacing: 2) {
                if let leave {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.hm(leave.at)).font(.title2.weight(.bold)).monospacedDigit()
                        Text("に出発").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text("移動\(leave.minutes)分・\(leave.manual ? "自分で決めた時刻" : "自動の目安")").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("出発の時刻を決める").font(.headline)
                    Text("移動時間を 0 にしているか、既定の移動時間がありません").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isClass {
                Text(leave?.manual == true ? "手動" : "自動")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(leave?.manual == true ? Color.orange : .secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill((leave?.manual == true ? Color.orange : Color.secondary).opacity(0.14)))
            }
        }
        .contentShape(Rectangle())
    }

    /// どこから出発するか（自宅・学校・前の予定の場所・出発しない）
    private func fromRow(_ leave: DepartureLeave?) -> some View {
        let current = occurrence.event.extra?["departFrom"]?["name"]?.stringValue ?? Departure.settings.home
        return Menu {
            ForEach(origins, id: \.self) { name in
                Button { setFrom(name) } label: {
                    if name == current { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
            Divider()
            Button("この予定は出発しない", systemImage: "nosign") { setNoTravel() }
        } label: {
            HStack(spacing: 12) {
                RowIcon(symbol: current == Departure.settings.home ? "house.fill" : "mappin.circle.fill", tint: .blue)
                Text("出発する場所").foregroundStyle(Color.primary)
                Spacer()
                Text(current).foregroundStyle(Color.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var origins: [String] {
        var out = [Departure.settings.home]
        let school = UserDefaults.standard.string(forKey: AccountKeys.school) ?? ""
        out.append(school.isEmpty ? "学校" : school)
        // 同じ日の前の予定の場所
        let day = model.time.startOfDay(occurrence.start)
        for o in model.visibleEvents(from: day, to: occurrence.start) where o.end <= occurrence.start {
            if let p = o.event.placeName, !p.isEmpty, !out.contains(p), p != occurrence.event.placeName { out.append(p) }
        }
        return out
    }

    private func save(_ change: (inout [String: JSONValue]) -> Void) {
        guard let ev = model.events.first(where: { $0.id == occurrence.masterId }) else { return }
        var e = ev
        var x = e.extra?.objectValue ?? [:]
        change(&x)
        e.extra = .object(x)
        _ = model.perform("出発を変えました", undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
    }
    private func setFrom(_ name: String) {
        save { x in
            x["departFrom"] = name == Departure.settings.home ? nil : .object(["name": .string(name)])
            if x["travelMinutes"]?.intValue == 0 { x["travelMinutes"] = nil }
        }
    }
    private func setNoTravel() { save { $0["travelMinutes"] = .number(0) } }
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
                Text(minutes > 0 ? "授業の\(minutes)分前に出発" : "授業より前の時刻にしてください")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(minutes > 0 ? .orange : .red)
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
                    .disabled(model.time.ms(at) >= occurrence.start)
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
