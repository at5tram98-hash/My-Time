import SwiftUI
import MyTimeCore

/// アシスタント（ChatGPT のように、話すように書くだけで予定・タスクにする）。
/// 端末の中だけで読み取り（Web 版 quickadd と同じ規則）、外へは送らない。
/// 書いた文章は右の吹き出し、読み取った結果は左のカード。カードの「追加する」で保存し、そのまま続けて話せる。
/// 検索・ずらす・移す・組み直しも同じ入力欄から。
struct QuickAddView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var turns: [Turn] = []
    @State private var thinking = false
    @State private var sent = 0
    @State private var saved = 0
    @FocusState private var focused: Bool
    /// 最近の文章（3つまで。この端末だけ）
    @AppStorage("quickAdd.recent") private var recentRaw = ""
    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }

    /// 始めの提案（ChatGPT の「こんなことができます」と同じ）
    private let starters: [(String, String, String)] = [
        ("明日10時からゼミ", "予定を入れる", "calendar"),
        ("金曜までにレポート 2時間ぐらい", "締切つきのタスク", "flag.checkered"),
        ("土曜日はGU 18:30〜22:00、時給1,300円", "バイトのシフト", "briefcase.fill"),
        ("今日の課題を明日に移して", "空いている時間へ移す", "arrow.uturn.right"),
    ]

    struct Turn: Identifiable {
        let id = UUID()
        var text: String
        var reply: Reply
    }
    enum Reply {
        case create([Candidate], selected: Set<String>, saved: Bool)
        case notes([String])
        case search(String, [SearchHit])
        case proposal(Proposal?, applied: Bool)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if turns.isEmpty { welcome.padding(.top, 24) }
                        ForEach($turns) { $turn in turnView($turn).id(turn.id) }
                        if thinking { thinkingBubble.id("thinking") }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                // 会話は下に寄せる（キーボードが出ても、最後の答えが見えたまま）
                .defaultScrollAnchor(.bottom)
                .onChange(of: turns.count) { _, _ in
                    // 並べ終わってから一番下へ（カードの高さが決まる前だと入力欄の裏に残る）
                    withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .onChange(of: thinking) { _, _ in withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 8) {
                        if turns.isEmpty && !thinking { starterChips.transition(.opacity.combined(with: .move(edge: .bottom))) }
                        composer
                    }
                    .animation(.snappy, value: turns.isEmpty)
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle("アシスタント")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                if !turns.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button { withAnimation(.snappy) { turns = []; text = "" }; focused = true } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("新しい会話")
                    }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: sent)
            .sensoryFeedback(.success, trigger: saved)
            .onAppear { focused = true }
        }
    }

    // MARK: 始めの画面

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [Color(hex: "#6E5BF0"), Color(hex: "#3D8BFF")], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                Text("何を入れますか？").font(.title2.weight(.bold))
                Text("話すように書くだけで、予定とタスクにします。読み取りはこの iPhone の中だけです。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最近").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(recent, id: \.self) { w in
                        Button { send(w) } label: {
                            Label(w, systemImage: "clock.arrow.circlepath").font(.subheadline).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                    }
                }
            }
        }
    }

    /// 入力欄のすぐ上に、横に流れる提案（キーボードを出していても見える）
    private var starterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(starters, id: \.0) { s in
                    Button { send(s.0) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(s.1, systemImage: s.2).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                                .labelStyle(StarterLabelStyle())
                            Text(s.0).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: 230, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollClipDisabled()
    }

    // MARK: 入力欄（下に浮かぶ）

    private var composer: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("例：明日10時からゼミ", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { send(text) }
                // 複数行の入力欄では改行キーが改行になるので、改行が入ったら送る（行の途中の貼り付けはそのまま）
                .onChange(of: text) { old, new in
                    if new.hasSuffix("\n") && new.count > old.count { send(String(new.dropLast())) }
                }
                .padding(.leading, 16).padding(.vertical, 11)
                .accessibilityIdentifier("assistant.input")
            Button { send(text) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(empty ? Color.secondary : Color(.systemBackground))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(empty ? Color(.tertiarySystemFill) : Color.primary))
            }
            .disabled(empty || thinking)
            .padding(.trailing, 6).padding(.bottom, 5)
            .accessibilityLabel("送る")
            .accessibilityIdentifier("assistant.send")
        }
        .glass(RoundedRectangle(cornerRadius: 23, style: .continuous), interactive: true)
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
        .animation(.snappy(duration: 0.2), value: empty)
    }

    // MARK: 吹き出しとカード

    @ViewBuilder
    private func turnView(_ turn: Binding<Turn>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 書いた文章（右の吹き出し）
            HStack {
                Spacer(minLength: 48)
                Text(turn.wrappedValue.text)
                    .font(.body)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .contextMenu { Button("もう一度書く", systemImage: "pencil") { text = turn.wrappedValue.text; focused = true } }
            }
            // 読み取った結果（左）
            HStack(alignment: .top, spacing: 10) {
                avatar
                reply(turn).frame(maxWidth: .infinity, alignment: .leading)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var avatar: some View {
        Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(LinearGradient(colors: [Color(hex: "#6E5BF0"), Color(hex: "#3D8BFF")], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
    }

    private var thinkingBubble: some View {
        HStack(spacing: 10) {
            avatar
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Color.secondary).frame(width: 7, height: 7)
                        .phaseAnimator([0.3, 1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.45).delay(Double(i) * 0.12) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Color(.secondarySystemBackground), in: Capsule())
        }
    }

    @ViewBuilder
    private func reply(_ turn: Binding<Turn>) -> some View {
        switch turn.wrappedValue.reply {
        case .create(let cs, let selected, let isSaved):
            VStack(alignment: .leading, spacing: 10) {
                Text(isSaved ? "入れておきました。" : cs.count == 1 ? "こう読み取りました。追加しますか？" : "\(cs.count)件 読み取りました。追加するものを選んでください。")
                    .font(.body)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(cs) { c in
                        CandidateRow(candidate: c, selected: isSaved ? true : selected.contains(c.id)) {
                            guard !isSaved else { return }
                            var sel = selected
                            if sel.contains(c.id) { sel.remove(c.id) } else { sel.insert(c.id) }
                            turn.wrappedValue.reply = .create(cs, selected: sel, saved: false)
                        }
                        .disabled(isSaved)
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                if isSaved {
                    Label("\(selected.count)件を追加しました", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                } else {
                    HStack(spacing: 8) {
                        Button {
                            save(turn, cs: cs, selected: selected)
                        } label: {
                            Label(selected.count == cs.count ? "追加する" : "\(selected.count)件を追加", systemImage: "plus")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        .disabled(selected.isEmpty)
                        .accessibilityIdentifier("assistant.add")
                        if cs.count == 1, let c = cs.first {
                            // 細かく決めたいときは、読み取った内容を入れた編集画面へ
                            Button { edit(c) } label: { Text("編集して追加").font(.subheadline.weight(.semibold)) }
                                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                }
                if cs.contains(where: { !$0.timeCertain && $0.start != nil }) && !isSaved {
                    Text("時刻に「候補」と付いたものは推定です。追加した後でも変えられます。").font(.caption).foregroundStyle(.secondary)
                }
            }
        case .notes(let notes):
            VStack(alignment: .leading, spacing: 6) {
                Text("うまく読み取れませんでした。日付や時刻を足してもう一度どうぞ。").font(.body)
                ForEach(notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                Text("例：「明日10時からゼミ」「金曜までにレポート」").font(.footnote).foregroundStyle(.secondary)
            }
        case .search(let label, let hits):
            VStack(alignment: .leading, spacing: 10) {
                Text(hits.isEmpty ? "「\(label)」は見つかりませんでした。" : "「\(label)」が \(hits.count)件 見つかりました。").font(.body)
                if !hits.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(hits.prefix(8).enumerated()), id: \.element.id) { i, h in
                            if i > 0 { Divider().padding(.leading, 40) }
                            Button { router.replace(h.entity == .event ? .event(h.id) : .task(h.id)) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: h.entity == .event ? "calendar" : "checklist").foregroundStyle(.secondary).frame(width: 20)
                                    Text(h.title).foregroundStyle(.primary).lineLimit(1)
                                    Spacer()
                                    if let at = h.at { Text(model.relativeDayLabel(at) + " " + model.hm(at)).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 10).padding(.horizontal, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        case .proposal(let p, let applied):
            if let p {
                ProposalCard(proposal: p, applied: applied) { chosen in
                    var u = ProposalUndo()
                    if model.perform("変更しました", undo: { try model.repo.undoProposal(u) }, { u = try model.repo.applyProposal(chosen) }) {
                        turn.wrappedValue.reply = .proposal(chosen, applied: true)
                        saved += 1
                    }
                }
            } else {
                Text("対象が見つかりませんでした。日付や名前を足してもう一度どうぞ。").font(.body)
            }
        }
    }

    // MARK: 操作

    private func context() -> ParseContext {
        let now = model.now
        return ParseContext(now: now, events: model.visibleEvents(from: model.time.addDays(now, -1), to: model.time.addDays(now, 30)), tasks: model.tasks, subtasks: model.subtasks,
                            employers: model.employers, opts: model.planOptions, time: model.time)
    }

    private func send(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !thinking else { return }
        text = ""
        sent += 1
        if !starters.contains(where: { $0.0 == t }) {
            let line = t.replacingOccurrences(of: "\n", with: " ")
            recentRaw = ([line] + recent.filter { $0 != line }).prefix(3).joined(separator: "\n")
        }
        let reply = answer(t)
        // ひと呼吸おいてから答える（読み取ったと分かるように。待たせすぎない）
        thinking = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            thinking = false
            // 選んで押す答え（追加・変更）が来たら、キーボードを下げてボタンを見せる
            switch reply { case .create, .proposal: focused = false; default: break }
            withAnimation(.snappy) { turns.append(Turn(text: t, reply: reply)) }
        }
    }

    private func answer(_ t: String) -> Reply {
        let ctx = context()
        switch parseInput(t, ctx: ctx) {
        case .create(let cs, let notes):
            return cs.isEmpty ? .notes(notes) : .create(cs, selected: Set(cs.map(\.id)), saved: false)
        case .search(let q):
            let hits = searchItems(q, events: model.visibleEvents(from: q.from ?? model.time.addDays(ctx.now, -30), to: q.to ?? model.time.addDays(ctx.now, 60)), tasks: model.tasks)
            var label = q.label
            for suffix in ["を探して", "を探す", "を検索", "探して", "どこ"] where label.hasSuffix(suffix) { label = String(label.dropLast(suffix.count)); break }
            return .search(label.isEmpty ? q.label : label, hits)
        case .shift(let q, let delta):
            let evs = model.visibleEvents(from: q.from ?? model.time.startOfDay(ctx.now), to: q.to ?? model.time.addDays(ctx.now, 14))
            // 動かすのは、自分のこれからのものだけ（終えたもの・過ぎたもの・ほかの人の予定は選ばない）
            let today = model.time.startOfDay(ctx.now)
            let mine = evs.filter { !model.isOtherPerson($0.event.calendarId) }
            let open = model.tasks.filter { t in !t.isDone && !t.isCancelled && !model.isOtherPerson(t.calendarId ?? MTCalendar.selfId) && (q.from != nil || (t.plannedEnd ?? 0) >= today) }
            guard let h = searchItems(q, events: mine, tasks: open).first(where: { $0.at != nil }) else { return .proposal(nil, applied: false) }
            let busy = busyItems(events: evs, tasks: model.tasks, subtasks: model.subtasks)
            if h.entity == .task, let t = model.tasks.first(where: { $0.id == h.id }), let s = t.plannedStart, let e = t.plannedEnd {
                return .proposal(shiftProposal(entity: .task, id: t.id, title: t.title, start: s, end: e, deltaMin: delta, tasks: model.tasks, busy: busy), applied: false)
            } else if h.entity == .event, let o = evs.first(where: { $0.id == h.id }), o.originalStart == nil {
                return .proposal(shiftProposal(entity: .event, id: o.id, title: o.title, start: o.start, end: o.end, deltaMin: delta, tasks: model.tasks, busy: busy), applied: false)
            }
            return .proposal(nil, applied: false)
        case .move(let q, let toDay):
            let targets = searchItems(q, events: [], tasks: model.tasks).compactMap { h in model.tasks.first { $0.id == h.id && !$0.isDone && $0.kind == .do } }
            guard !targets.isEmpty else { return .proposal(nil, applied: false) }
            var busy = busyItems(events: model.visibleEvents(from: toDay, to: model.time.addDays(toDay, 1)), tasks: model.tasks.filter { t in !targets.contains { $0.id == t.id } }, subtasks: model.subtasks).slots
            var changes: [PlanChange] = []
            for t in targets {
                let minutes = t.plannedStart.flatMap { s in t.plannedEnd.map { Int(($0 - s) / MINUTE) } } ?? t.estimateMinutes ?? 30
                if let slot = findSlots(minutes: minutes, busy: busy, from: max(ctx.now, toDay), until: model.time.addDays(toDay, 1), opts: model.planOptions, time: model.time).first {
                    busy.append(slot)
                    changes.append(PlanChange(entity: .task, id: t.id, title: t.title, before: (t.plannedStart, t.plannedEnd), after: (slot.start, slot.end)))
                }
            }
            guard !changes.isEmpty else { return .proposal(nil, applied: false) }
            return .proposal(Proposal(id: "move:\(toDay)", title: "\(model.time.dayLabel(toDay))の空き時間へ移す", reason: "予定を避けて、その日の空いている時間に置きます", changes: changes), applied: false)
        case .replan(let day, let spec):
            let evs = model.visibleEvents(from: model.time.addDays(day, -1), to: model.time.addDays(day, 2))
            return .proposal(replanDay(day, events: evs, tasks: model.tasks, subtasks: model.subtasks, now: ctx.now, filter: spec.map { s in { $0.specType == s } }, opts: model.planOptions, time: model.time), applied: false)
        }
    }

    private func save(_ turn: Binding<Turn>, cs: [Candidate], selected: Set<String>) {
        // 続けて押しても1回だけ追加する
        if case .create(_, selected: _, saved: true) = turn.wrappedValue.reply { return }
        let chosen = cs.filter { selected.contains($0.id) }
        let repo = model.repo
        // 追加した分（準備のタスクも含む）を覚えて、振って取り消せるようにする
        var addedEvents: [String] = [], addedTasks: [String] = []
        if model.perform("\(chosen.count)件を追加しました", undo: {
            try repo.store.transaction {
                for id in addedTasks { try repo.deleteTask(id) }
                for id in addedEvents { try repo.deleteEvent(id) }
            }
        }, {
            let events = Set(repo.events().map(\.id)), tasks = Set(repo.tasks().map(\.id))
            try repo.createFromCandidates(chosen)
            addedEvents = repo.events().map(\.id).filter { !events.contains($0) }
            addedTasks = repo.tasks().map(\.id).filter { !tasks.contains($0) }
        }) {
            withAnimation(.snappy) { turn.wrappedValue.reply = .create(cs, selected: selected, saved: true) }
            saved += 1
        }
    }

    /// 読み取った1件を編集画面で開く（題名・日時・締切・所要時間・種類の項目を入れた状態）
    private func edit(_ c: Candidate) {
        var seed = EditorSeed(kind: c.entity == .event ? .event : .task, start: c.start, end: c.end)
        seed.title = c.title
        seed.spec = c.spec
        seed.candidate = c
        router.replace(.editor(seed))
    }
}

private struct StarterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.foregroundStyle(Color.accentColor); configuration.title }
    }
}

/// 変更の提案（変更前→変更後）。会話の中のカード
private struct ProposalCard: View {
    @Environment(AppModel.self) private var model
    let proposal: Proposal
    let applied: Bool
    let apply: (Proposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(applied ? "変更しました。" : "こう変えるのはどうですか？").font(.body)
            ForEach(applied ? [proposal] : [proposal] + proposal.alternatives) { p in
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.title).font(.subheadline.weight(.semibold))
                    ForEach(p.changes) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).font(.subheadline)
                            HStack(spacing: 6) {
                                Text(range(c.before.start, c.before.end)).strikethrough().foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(.tertiary)
                                Text(range(c.after.start, c.after.end)).foregroundStyle(Color.accentColor)
                            }
                            .font(.caption).monospacedDigit()
                        }
                    }
                    ForEach(p.warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    }
                    Text(p.reason).font(.caption).foregroundStyle(.secondary)
                    if applied {
                        Label("変更しました", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                    } else if !p.changes.isEmpty || !p.sessions.isEmpty {
                        Button { apply(p) } label: { Label("この内容で変更する", systemImage: "checkmark").font(.subheadline.weight(.semibold)) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func range(_ s: EpochMs?, _ e: EpochMs?) -> String {
        guard let s, let e else { return "未割当" }
        return "\(model.relativeDayLabel(s)) \(model.hm(s))〜\(model.hm(e))"
    }
}

/// 候補1件（選択・種類・日時・根拠・準備・作業枠）
private struct CandidateRow: View {
    @Environment(AppModel.self) private var model
    let candidate: Candidate
    let selected: Bool
    let toggle: () -> Void

    var body: some View {
        let c = candidate
        let def = c.spec.flatMap { SPEC_BY_ID[$0] }
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Color.accentColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: def?.symbol ?? (c.entity == .event ? "calendar" : "checklist")).foregroundStyle(def?.tint ?? .secondary)
                        Text(c.title).font(.headline).foregroundStyle(.primary)
                        Text(c.entity == .event ? "予定" : "タスク").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color(.tertiarySystemFill))).foregroundStyle(.secondary)
                    }
                    Text(whenText(c)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    // 会話の中は短く：種類の説明（記号でわかる）は出さず、理由は1行で
                    ForEach(c.reasons.filter { !$0.hasPrefix("種類") }.prefix(1), id: \.self) { r in
                        Label(r, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon).lineLimit(1)
                    }
                    if !c.prep.isEmpty {
                        Text("準備：" + c.prep.map { "\($0.title) \(model.hm($0.start))" }.joined(separator: "・")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !c.sessions.isEmpty {
                        Text("作業枠：" + c.sessions.map { "\($0.title) \(md($0.start))" }.joined(separator: "・")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        // 選ばなかった候補は薄く（保存されないことが一目でわかる）
        .opacity(selected ? 1 : 0.5)
        .animation(.snappy, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func md(_ t: EpochMs) -> String { model.relativeDayLabel(t) + " " + model.hm(t) }

    private func whenText(_ c: Candidate) -> String {
        var parts: [String] = []
        if c.allDay, let s = c.start { parts.append("\(model.relativeDayLabel(s))・終日") }
        else if let s = c.start, let e = c.end { parts.append("\(model.relativeDayLabel(s)) \(model.hm(s))〜\(model.hm(e))" + (c.timeCertain ? "" : "（候補）")) }
        else { parts.append("時刻を決めない（未割当）") }
        if let d = c.due { parts.append("締切 \(model.relativeDayLabel(d)) \(model.hm(d))") }
        if let m = c.estimateMinutes { parts.append("見積 \(lateText(m))") }
        if let w = c.details["hourlyWage"]?.doubleValue, let s = c.start, let e = c.end, let pay = shiftPay(start: s, end: e, hourlyWage: w, breakMinutes: Int(c.details["breakMinutes"]?.doubleValue ?? 0)) {
            parts.append("給与見込み \(yen(pay.pay))（税引前）")
        }
        return parts.joined(separator: "・")
    }
}

/// 提案（変更前→変更後）と承認ボタン。別案があれば並べる
struct ProposalSection: View {
    @Environment(AppModel.self) private var model
    let proposal: Proposal
    let apply: (Proposal) -> Void

    var body: some View {
        ForEach([proposal] + proposal.alternatives) { p in
            Section {
                ForEach(p.changes) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.subheadline.weight(.semibold))
                        HStack(spacing: 6) {
                            Text(range(c.before.start, c.before.end)).strikethrough().foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(.tertiary)
                            Text(range(c.after.start, c.after.end)).foregroundStyle(Color.accentColor)
                        }
                        .font(.caption).monospacedDigit()
                    }
                }
                ForEach(p.sessions, id: \.start) { s in
                    Label("\(s.title) \(range(s.start, s.end))", systemImage: "plus.circle").font(.caption).monospacedDigit()
                }
                ForEach(p.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                if !p.changes.isEmpty || !p.sessions.isEmpty {
                    Button { apply(p) } label: { Label("この内容で変更する", systemImage: "checkmark") }
                }
            } header: {
                Text(p.title)
            } footer: {
                Text(p.reason)
            }
        }
    }

    private func range(_ s: EpochMs?, _ e: EpochMs?) -> String {
        guard let s, let e else { return "未割当" }
        return "\(model.relativeDayLabel(s)) \(model.hm(s))〜\(model.hm(e))"
    }
}
