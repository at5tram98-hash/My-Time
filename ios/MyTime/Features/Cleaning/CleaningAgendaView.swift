import SwiftUI
import MyTimeCore

struct CleaningAgendaView: View {
    @Environment(AppModel.self) private var model
    @State private var days = 7
    @State private var room: String?
    @State private var search = ""
    @State private var presentingRoom: CleaningArea?

    var body: some View {
        let book = model.cleaning
        let now = model.now
        let end = model.time.addDays(now, days)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let backlog = CleaningPlan.dueItems(in: book, at: now, time: model.time).filter {
            matches($0.item, areaID: $0.areaID, areaName: $0.areaName, query: query)
        }
        let scheduled = CleaningPlan.upcoming(in: book, after: now, through: end, time: model.time).filter {
            matches($0.item, areaID: $0.areaID, areaName: $0.areaName, query: query)
        }
        let byDay = Dictionary(grouping: scheduled, by: \.due)
        List {
            Section {
                Picker("見る期間", selection: $days) {
                    Text("7日間").tag(7)
                    Text("30日間").tag(30)
                }.pickerStyle(.segmented)
                Picker("場所", selection: $room) {
                    Text("すべての場所").tag(String?.none)
                    ForEach(book.areas) { area in Text(area.name).tag(Optional(area.id)) }
                }
            }
            if backlog.isEmpty && scheduled.isEmpty {
                ContentUnavailableView(query.isEmpty ? "この期間に清掃の目標はありません" : "一致する清掃はありません",
                                       systemImage: query.isEmpty ? "sparkles" : "magnifyingglass")
            }
            if !backlog.isEmpty {
                Section("今日まで") {
                    ForEach(backlog) { entry in
                        row(entry.item, areaID: entry.areaID, areaName: entry.areaName, timing: entry.timing.label)
                    }
                }
            }
            ForEach(byDay.keys.sorted(), id: \.self) { day in
                Section(model.time.dayLabel(day)) {
                    ForEach(byDay[day] ?? []) { entry in
                        row(entry.item, areaID: entry.areaID, areaName: entry.areaName, timing: nil)
                    }
                }
            }
        }
        .navigationTitle("清掃の目標日")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "場所・箇所で検索")
        .sheet(item: $presentingRoom) { area in CleaningAreaSheet(areaID: area.id) }
        .onChange(of: book.areas.map(\.id)) {
            if let room, !book.areas.contains(where: { $0.id == room }) { self.room = nil }
        }
    }

    private func matches(_ item: CleaningItem, areaID: String, areaName: String, query: String) -> Bool {
        (room == nil || room == areaID) &&
            (query.isEmpty || item.name.localizedStandardContains(query) || areaName.localizedStandardContains(query))
    }

    private func row(_ item: CleaningItem, areaID: String, areaName: String, timing: String?) -> some View {
        Button {
            presentingRoom = model.cleaning.areas.first { $0.id == areaID }
        } label: {
            LabeledContent {
                Text("約\(item.planningMinutes)分").font(.caption).monospacedDigit()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).foregroundStyle(.primary)
                    Text([areaName, timing].compactMap { $0 }.joined(separator: "・"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

}
