import SwiftUI
import MyTimeCore

/// 予定とタスクの検索（カレンダー右上の虫めがねから）。前1年・先1年を、名前・場所・メモ・カテゴリーで探す。
/// 検索欄と範囲の切り替えは画面の下に浮かぶガラス。結果は これからの予定・タスク・終わった予定 に分ける。
/// 探すのは入力が止まってから1回だけ（予定の展開はデータが変わるまで覚えておく）
struct CalendarSearchView: View {
    @Environment(\.myTimeBeta) private var beta
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var found = Found()
    @State private var index = SearchIndex()
    /// 全部を出しているまとまり（ふだんは5件まで）
    @State private var opened: Set<Group.Kind> = []
    @FocusState private var focused: Bool
    /// 最近探した言葉（5つまで。この端末だけ）
    @AppStorage("calendar.recentSearches") private var recentRaw = ""
    /// 探す範囲（すべて・予定・タスク）。次に開いたときも同じ
    @AppStorage("calendar.searchScope") private var scope = "all"
    /// 終わった予定・済んだタスクも出すか
    @AppStorage("calendar.searchPast") private var includePast = true

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    struct Hit: Identifiable {
        var id: String
        var title: String
        var at: EpochMs
        var sub: String
        var color: Color
        var symbol: String
        var route: SheetRoute
        /// ほかの人の予定
        var other = false
        var task: MTTask?
        /// 日付のないタスク
        var undated = false
        var past = false
        /// いま進行中の予定
        var ongoing = false
        /// 探す文字（表記の違いをそろえたもの）
        var hay = ""
    }

    struct Group: Identifiable {
        enum Kind: Hashable { case upcoming, tasks, done, past }
        var kind: Kind
        var hits: [Hit]
        var id: Kind { kind }
        var title: String {
            switch kind {
            case .upcoming: return "これからの予定"
            case .tasks: return "タスク"
            case .done: return "済んだタスク"
            case .past: return "終わった予定"
            }
        }
    }

    struct Found { var words = ""; var groups: [Group] = [] }

    /// 探し直すきっかけ（データが変わったら、出したまま作り直す）
    private struct SearchKey: Equatable { var words: String; var scope: String; var past: Bool; var revision: Int }

    var body: some View {
        // 検索を出したまま予定・タスクが変わったら、結果も合わせる
        let _ = (model.tasks, model.events, model.calendars)
        NavigationStack {
            List {
                if typed.isEmpty {
                    start
                } else if found.words == typed && found.groups.isEmpty {
                    ContentUnavailableView {
                        Label("見つかりませんでした", systemImage: "magnifyingglass")
                    } description: {
                        Text(includePast ? "「\(typed)」を含むものはありません" : "終わったものも含めると、見つかるかもしれません")
                    } actions: {
                        if !includePast { Button("終わったものも探す") { includePast = true } }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    // 入力の途中は、前の結果を出したまま（ちらつかせない）
                    ForEach(found.groups) { section($0) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("検索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Toggle("終わったものも出す", systemImage: "clock.arrow.circlepath", isOn: $includePast)
                    } label: { Image(systemName: includePast ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                        .accessibilityLabel("絞り込み")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        }
        .task(id: SearchKey(words: typed, scope: scope, past: includePast, revision: model.dataRevision)) {
            guard !typed.isEmpty else { found = Found(); return }
            // 打っている間は待つ。範囲の切り替えはすぐ
            if found.words != typed {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                opened = []
            }
            let next = search(typed)
            withAnimation(.easeOut(duration: 0.2)) { found = next }
        }
        .task {
            // 開く動きが終わってからキーボードを出す（動きの途中で引っかからないように）
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled && query.isEmpty { focused = true }
        }
    }

    // MARK: 下に浮かぶ検索欄

    private var controls: some View {
        GlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                GlassSegmented(items: [.init(value: "all", title: "すべて"), .init(value: "event", title: "予定"), .init(value: "task", title: "タスク")], selection: $scope)
                    .frame(maxWidth: 280)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("名前・場所・メモ", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onSubmit { remember(); focused = false }
                        .accessibilityIdentifier("search.field")
                    if !query.isEmpty {
                        Button { query = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                                .frame(width: 40, height: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("検索の文字を消す")
                        .transition(.opacity)
                    }
                }
                .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 4).frame(height: 50)
                .glass(Capsule(), interactive: true)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
        .animation(.snappy(duration: 0.2), value: query.isEmpty)
    }

    // MARK: 最近の検索

    @ViewBuilder
    private var start: some View {
        if recent.isEmpty {
            ContentUnavailableView("予定とタスクを検索", systemImage: "magnifyingglass", description: Text("前後1年から、名前・場所・メモで探せます"))
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(recent, id: \.self) { w in
                    Button { query = w; focused = false } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                            Text(w).foregroundStyle(Color.primary).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("消す", systemImage: "xmark", role: .destructive) { recentRaw = recent.filter { $0 != w }.joined(separator: "\n") } }
                }
            } header: {
                HStack {
                    Text("最近の検索")
                    Spacer()
                    Button("すべて消す") { withAnimation(.snappy) { recentRaw = "" } }.font(.subheadline).textCase(nil)
                }
            }
        }
    }

    // MARK: 結果

    private func section(_ g: Group) -> some View {
        let all = opened.contains(g.kind) || g.hits.count <= 6
        return Section {
            ForEach(all ? g.hits : Array(g.hits.prefix(5))) { row($0) }
            if !all {
                Button { withAnimation(.snappy) { _ = opened.insert(g.kind) } } label: {
                    Text("ほか\(g.hits.count - 5)件を表示").foregroundStyle(.blue)
                }
            }
        } header: {
            HStack {
                Text(g.title)
                Spacer()
                Text("\(g.hits.count)件").monospacedDigit()
            }
        }
    }

    private func row(_ h: Hit) -> some View {
        Button { open(h) } label: {
            HStack(spacing: 12) {
                Image(systemName: h.symbol).font(.body.weight(.medium)).foregroundStyle(h.other || h.past ? Color.secondary : h.color).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(highlighted(h.title)).foregroundStyle(h.other || h.past ? Color.secondary : Color.primary).lineLimit(1)
                    Text(h.sub).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 4)
                if h.ongoing { Text("いま").font(.subheadline.weight(.semibold)).foregroundStyle(h.color) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("開く", systemImage: "arrow.up.forward.app") { open(h) }
            if !h.undated {
                Button("カレンダーで見る", systemImage: "calendar") { remember(); dismiss(); router.openCalendar(at: h.at, model: model) }
            }
        }
        // 左右になぞって、その場で片づける（予定は中止、タスクは完了。振ると元に戻せる）
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let t = h.task, !t.isDone {
                Button { finish(t) } label: { Label(t.kind == .check ? "確認した" : "完了", systemImage: "checkmark") }.tint(.green)
            }
        }
        .swipeActions(edge: .trailing) {
            if case .event(let id) = h.route {
                Button { strike(id) } label: { Label("中止", systemImage: "strikethrough") }.tint(.gray)
            }
        }
    }

    private func open(_ h: Hit) {
        remember()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { router.open(h.route) }
    }

    private func finish(_ t: MTTask) {
        if t.kind == .check {
            model.perform("確認しました", undo: { try model.repo.toggleCheck(t.id) }) { try model.repo.toggleCheck(t.id) }
        } else {
            model.perform("完了しました", undo: {
                if t.specType == .morning { try model.repo.taskAction(t.id, .undoFinish) } else { try model.repo.saveTask(t, isNew: false) }
            }) {
                if t.status == .notStarted && t.specType != .morning { try model.repo.taskAction(t.id, .start) }
                try model.repo.taskAction(t.id, .finish)
            }
        }
    }

    private func strike(_ id: String) {
        let p = parseOccurrenceId(id)
        let master = p?.masterId ?? id
        guard let snap = model.repo.event(master) else { return }
        model.perform("予定を中止にしました", undo: { try model.repo.saveEvent(snap, isNew: false) }) {
            try model.repo.setStruck(eventId: master, originalStart: p?.originalStart, struck: true)
        }
    }

    private func remember() {
        guard !typed.isEmpty else { return }
        recentRaw = ([typed] + recent.filter { $0 != typed }).prefix(5).joined(separator: "\n")
    }

    /// 名前の中の探した言葉に色を付ける（大文字・小文字は区別しない）
    private func highlighted(_ title: String) -> AttributedString {
        var a = AttributedString(title)
        for w in found.words.split(whereSeparator: { $0 == " " || $0 == "　" }) {
            if let r = a.range(of: String(w), options: [.caseInsensitive, .widthInsensitive]) {
                a[r].foregroundColor = .accentColor
                a[r].font = .body.weight(.semibold)
            }
        }
        return a
    }

    // MARK: 探す

    private func search(_ text: String) -> Found {
        let words = TasksScreen.normalize(text).split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        guard !words.isEmpty else { return Found(words: text) }
        let now = model.now
        let hits = index.hits(model: model, beta: beta).filter { h in
            if scope == "event" && h.task != nil || scope == "task" && h.task == nil { return false }
            if !includePast && h.past { return false }
            return words.allSatisfy { h.hay.contains($0) }
        }
        // 予定は今日に近い順。タスクは日付の順で、日付のないものは最後
        let near = { (a: Hit, b: Hit) -> Bool in (abs(a.at - now), a.id) < (abs(b.at - now), b.id) }
        let events = hits.filter { $0.task == nil }, tasks = hits.filter { $0.task != nil }
        let upcoming: [Hit] = events.filter { !$0.past }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        let open: [Hit] = tasks.filter { !$0.past }.sorted { a, b in
            a.undated != b.undated ? b.undated : (a.at, a.id) < (b.at, b.id)
        }
        let past: [Hit] = events.filter(\.past).sorted(by: near), done: [Hit] = tasks.filter(\.past).sorted(by: near)
        // 多すぎるときは、今日に近いものから200件
        let all: [Group] = [Group(kind: .upcoming, hits: Array(upcoming.prefix(200))), Group(kind: .tasks, hits: open),
                            Group(kind: .past, hits: Array(past.prefix(200))), Group(kind: .done, hits: Array(done.prefix(200)))]
        let groups = all.filter { !$0.hits.isEmpty }
        return Found(words: text, groups: groups)
    }

    /// 前後1年の予定とタスクを1回だけ展開して覚える（データが変わったら作り直す）
    @MainActor
    private final class SearchIndex {
        private var revision = -1
        private var items: [Hit] = []

        func hits(model: AppModel, beta: Bool) -> [Hit] {
            if revision == model.dataRevision { return items }
            let t = model.time, now = model.now, today = t.startOfDay(now)
            func day(_ at: EpochMs) -> String {
                let d = t.startOfDay(at)
                return d == today ? "今日" : d == t.addDays(today, 1) ? "明日" : d == t.addDays(today, -1) ? "昨日" : t.dayLabel(at)
            }
            var out: [Hit] = []
            for o in model.visibleEvents(from: t.addDays(now, -365), to: t.addDays(now, 365), includeStruck: true) {
                let place = o.event.placeName.flatMap { $0.isEmpty ? nil : $0 }
                let when = o.event.allDay ? "終日" : "\(t.hm(o.start))〜\(t.hm(o.end))"
                out.append(Hit(id: "e" + o.id, title: o.title, at: o.start,
                               sub: (o.isStruck ? "中止・" : "") + day(o.start) + " " + when + (place.map { "・\($0)" } ?? ""),
                               color: model.occurrenceColor(o), symbol: o.event.specType.map { model.specSymbol($0) } ?? "calendar",
                               route: .event(o.id), other: model.isOtherPerson(o.event.calendarId),
                               past: o.end <= now, ongoing: !o.event.allDay && o.start <= now && now < o.end && !o.isStruck,
                               hay: TasksScreen.normalize(o.title + " " + (place ?? "") + " " + o.event.notes)))
            }
            for task in model.tasks {
                let timed = taskAnchor(task)
                let anchor = timed ?? task.onDay ?? task.deadline
                let sub: String
                if let timed { sub = "\(day(timed)) \(t.hm(timed))" }
                else if let d = task.onDay { sub = "\(day(d))・時刻なし" }
                else if let d = task.deadline { sub = "\(day(d)) \(t.hm(d))締切" }
                else { sub = "日付なし" }
                out.append(Hit(id: "t" + task.id, title: task.displayTitle(beta: beta), at: anchor ?? task.createdAt, sub: sub,
                               color: task.kind == .check ? .checkTask : .doTask, symbol: task.isDone ? "checkmark.circle.fill" : "circle",
                               route: .task(task.id), task: task, undated: anchor == nil, past: task.isDone,
                               hay: TasksScreen.normalize(task.title + " " + task.notes + " " + (task.category ?? ""))))
            }
            items = out; revision = model.dataRevision
            return out
        }
    }
}
