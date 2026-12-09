import SwiftUI
import MyTimeCore

/// カレンダーの検索（純正と同じく右上の虫めがねから）。前1年・先1年の予定とタスクを、名前・場所・メモで探す。
/// 結果は日付ごとにまとめ、近い日から。押すとその予定・タスクを開く
struct CalendarSearchView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// 打っている間は少し待ってから探す（その間は行の形の仮の表示）
    @State private var settled = ""
    /// 最近探した言葉（5つまで。この端末だけ）
    @AppStorage("calendar.recentSearches") private var recentRaw = ""
    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    /// 探す範囲（すべて・予定・タスク）。次に開いたときも同じ
    @AppStorage("calendar.searchScope") private var scope = "all"
    /// 終わった予定・済んだタスクも出すか
    @AppStorage("calendar.searchPast") private var includePast = true

    private struct Hit: Identifiable {
        var id: String
        var title: String
        var at: EpochMs
        var sub: String
        var color: Color
        var route: SheetRoute
        var other: Bool
        var task: Bool
        /// 日付のないタスク（作った日ではなく「日付なし」にまとめる）
        var undated = false
        var past = false
    }

    var body: some View {
        NavigationStack {
            List {
                let hits = results()
                if query != settled && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section { ForEach(0..<4, id: \.self) { _ in SkeletonRow() } }
                } else if query.trimmingCharacters(in: .whitespaces).isEmpty && !recent.isEmpty {
                    Section {
                        ForEach(recent, id: \.self) { w in
                            Button { query = w } label: { Label(w, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary) }
                                .swipeActions { Button("消す", systemImage: "xmark", role: .destructive) { recentRaw = recent.filter { $0 != w }.joined(separator: "\n") } }
                        }
                    } header: {
                        HStack {
                            Text("最近の検索")
                            Spacer()
                            // 最近の検索をまとめて消す
                            Button("すべて消す") { withAnimation(.snappy) { recentRaw = "" } }
                                .font(.caption.weight(.semibold)).textCase(nil)
                        }
                    }
                } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("予定とタスクを検索", systemImage: "magnifyingglass", description: Text("名前・場所・メモで探せます"))
                        .listRowBackground(Color.clear)
                } else if hits.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    let dated = hits.filter { !$0.undated }
                    let days = Dictionary(grouping: dated) { model.time.startOfDay($0.at) }
                    // 日付のないタスクは最後に「日付なし」
                    let undated = hits.filter(\.undated)
                    let keys = days.keys.sorted { abs($0 - model.now) < abs($1 - model.now) } + (undated.isEmpty ? [] : [EpochMs.min])
                    Section {} header: {
                        Text("\(hits.count)件").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(nil)
                    }
                    ForEach(keys, id: \.self) { d in
                        Section(d == .min ? "日付なし" : sectionTitle(d)) {
                            ForEach(d == .min ? undated : days[d]!.sorted { $0.at < $1.at }) { h in
                                Button {
                                    // 開いた検索の言葉を「最近の検索」に残す
                                    remember()
                                    dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { router.open(h.route) }
                                } label: {
                                    HStack(spacing: 10) {
                                        if h.task {
                                            Image(systemName: "circle").font(.footnote.weight(.semibold)).foregroundStyle(h.color)
                                        } else {
                                            RoundedRectangle(cornerRadius: 2).fill(h.other ? Color.secondary.opacity(0.4) : h.color).frame(width: 4, height: 30)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            // 探した言葉を太く、色を付けて
                                            Text(highlighted(h.title)).foregroundStyle(h.other || h.past ? .secondary : .primary).lineLimit(1)
                                            Text(h.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                                        }
                                    }
                                }
                                .tint(.primary)
                                .appearIn(rise: 6)
                                // 長押し：カレンダーのその日・時刻で見る
                                .contextMenu {
                                    Button("開く", systemImage: "arrow.up.forward.app") { remember(); dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { router.open(h.route) } }
                                    if !h.undated {
                                        Button("カレンダーで見る", systemImage: "calendar") { remember(); dismiss(); router.openCalendar(at: h.at, model: model) }
                                    }
                                }
                                // 左右になぞって、その場で片づける（予定は取り消し、タスクは完了）
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if h.task, let t = model.tasks.first(where: { "t" + $0.id == h.id }), !t.isDone {
                                        // 確認のタスクは「確認した」に（実行のタスクは完了）
                                        Button {
                                            if t.kind == .check {
                                                model.perform("確認しました", undo: { try model.repo.toggleCheck(t.id) }) { try model.repo.toggleCheck(t.id) }
                                            } else {
                                                model.perform("完了しました", undo: { try model.repo.taskAction(t.id, .undoFinish) }) { try model.repo.taskAction(t.id, .finish) }
                                            }
                                        } label: {
                                            Label(t.kind == .check ? "確認した" : "完了", systemImage: "checkmark")
                                        }.tint(.green)
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    // 中止（灰色と線だけ。振ると元に戻せる）
                                    if !h.task, case .event(let oid) = h.route {
                                        let p = parseOccurrenceId(oid)
                                        let master = p?.masterId ?? oid
                                        Button {
                                            guard let snap = model.repo.event(master) else { return }
                                            model.perform("予定を中止にしました", undo: { try model.repo.saveEvent(snap, isNew: false) }) {
                                                try model.repo.setStruck(eventId: master, originalStart: p?.originalStart, struck: true)
                                            }
                                        } label: { Label("中止", systemImage: "strikethrough") }.tint(.gray)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: scope == "event" ? "予定" : scope == "task" ? "タスク" : "予定・タスク")
            .searchScopes($scope, activation: .onSearchPresentation) {
                Text("すべて").tag("all")
                Text("予定").tag("event")
                Text("タスク").tag("task")
            }
            // 改行で探したときも「最近の検索」に残す
            .onSubmit(of: .search) { remember() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Toggle(isOn: $includePast.animation()) { Label("終わったものも", systemImage: "clock.arrow.circlepath") }
                        .toggleStyle(.button)
                        .accessibilityLabel("終わった予定と済んだタスクも出す")
                }
            }
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { settled = query }
            }
            .navigationTitle("検索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
        }
    }

    private func remember() {
        let w = query.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        recentRaw = ([w] + recent.filter { $0 != w }).prefix(5).joined(separator: "\n")
    }

    /// 日付の見出し：今日・明日・昨日は言葉を添える
    private func sectionTitle(_ d: EpochMs) -> String {
        let d0 = model.time.startOfDay(model.now)
        let rel = d == d0 ? "（今日）" : d == model.time.addDays(d0, 1) ? "（明日）" : d == model.time.addDays(d0, -1) ? "（昨日）" : ""
        return model.time.dayLabel(d) + rel
    }

    /// 名前の中の探した言葉に色を付ける（大文字・小文字は区別しない）
    private func highlighted(_ title: String) -> AttributedString {
        var a = AttributedString(title)
        for w in settled.split(whereSeparator: { $0 == " " || $0 == "　" }) {
            if let r = a.range(of: String(w), options: [.caseInsensitive, .widthInsensitive]) {
                a[r].foregroundColor = .accentColor
                a[r].font = .body.weight(.semibold)
            }
        }
        return a
    }

    private func results() -> [Hit] {
        let words = TasksScreen.normalize(settled).split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        guard !words.isEmpty else { return [] }
        func match(_ s: String) -> Bool { let h = TasksScreen.normalize(s); return words.allSatisfy { h.contains($0) } }
        let t = model.time
        var out: [Hit] = []
        let now = model.now
        for o in scope == "task" ? [] : model.visibleEvents(from: includePast ? t.addDays(now, -365) : t.startOfDay(now), to: t.addDays(now, 365), includeStruck: true)
        where match(o.title + " " + (o.event.placeName ?? "") + " " + o.event.notes) && (includePast || o.end > now) {
            let place = o.event.placeName.map { "・\($0)" } ?? ""
            out.append(Hit(id: "e" + o.id, title: o.title, at: o.start,
                           sub: (o.event.allDay ? "終日" : "\(t.hm(o.start))〜\(t.hm(o.end))") + place,
                           color: model.occurrenceColor(o), route: .event(o.id), other: model.isOtherPerson(o.event.calendarId), task: false,
                           past: !o.event.allDay && o.end <= now))
            if out.count > 200 { break }
        }
        // タスクはカテゴリーでも探せる（タスクの一覧の検索と同じ）
        for task in scope == "event" ? [] : model.tasks where match(task.title + " " + task.notes + " " + (task.category ?? "")) && (includePast || !task.isDone) {
            let anchor = taskAnchor(task) ?? task.onDay ?? task.deadline
            out.append(Hit(id: "t" + task.id, title: task.displayTitle(beta: beta), at: anchor ?? task.createdAt,
                           sub: task.isDone ? "済み" : taskAnchor(task).map { t.hm($0) } ?? (task.onDay != nil ? "時刻なし" : task.deadline.map { "締切 " + t.hm($0) } ?? "タスク"),
                           color: task.kind == .check ? .checkTask : .doTask, route: .task(task.id), other: false, task: true,
                           undated: anchor == nil, past: task.isDone))
        }
        return out
    }
}
