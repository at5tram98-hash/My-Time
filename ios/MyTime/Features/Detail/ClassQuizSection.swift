import SwiftUI
import MyTimeCore

/// 授業の詳細の「小テスト」：この回にあるかを1回押すだけで付け外しし、範囲を書く。これからの小テストも並べる
struct ClassQuizSection: View {
    var occurrence: EventOccurrence
    @Environment(AppModel.self) private var model
    @State private var scope = ""
    @FocusState private var editing: Bool

    private var master: MTEvent? { model.events.first { $0.id == occurrence.masterId } }

    var body: some View {
        let ev = master ?? occurrence.event
        let here = ClassQuiz.on(ev, day: occurrence.start, time: model.time)
        let upcoming = ClassQuiz.items(ClassQuiz.details(ev), time: model.time)
            .filter { $0.day >= model.time.startOfDay(model.now) && $0.day != model.time.startOfDay(occurrence.start) }
        Section {
            Button { toggle(here == nil) } label: {
                HStack(spacing: 12) {
                    Image(systemName: here != nil ? "pencil.and.list.clipboard" : "pencil.and.list.clipboard")
                        .font(.title3.weight(.semibold)).foregroundStyle(here != nil ? .white : .orange)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(here != nil ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(Color.orange.opacity(0.15))))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(here != nil ? "この回は小テストあり" : "この回に小テストを付ける").font(.headline).foregroundStyle(.primary)
                        Text(dayText(occurrence.start) + (here?.scope.map { "・\($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: here != nil ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title2).foregroundStyle(here != nil ? .orange : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("classQuizToggle")
            if here != nil {
                HStack(spacing: 12) {
                    Image(systemName: "text.book.closed").foregroundStyle(.orange).frame(width: 40)
                    TextField("範囲（例：第5〜6回・単語テスト）", text: $scope)
                        .focused($editing).submitLabel(.done)
                        .onSubmit { saveScope() }
                }
                .onChange(of: editing) { _, now in if !now { saveScope() } }
            }
            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("これからの小テスト").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(upcoming, id: \.day) { q in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(daysLeft(q.day)).font(.caption.weight(.bold)).foregroundStyle(.orange)
                                    Text(dayText(q.day)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                    if let s = q.scope { Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.12)))
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("小テスト")
        } footer: {
            Text("付けた回は、カレンダーに「小テスト」と出て、前の日の20時に知らせます。")
        }
        .onAppear { scope = here?.scope ?? "" }
    }

    private func dayText(_ t: EpochMs) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ja_JP"); f.dateFormat = "M月d日（EEE）"
        return f.string(from: model.time.date(t))
    }
    private func daysLeft(_ day: EpochMs) -> String {
        let n = Int((day - model.time.startOfDay(model.now)) / DAY)
        return n == 0 ? "今日" : n == 1 ? "明日" : "あと\(n)日"
    }

    private func update(on: Bool, scope: String?) {
        guard let ev = master else { return }
        var e = ev
        let d = ClassQuiz.setting(ClassQuiz.details(ev), day: occurrence.start, on: on, scope: scope, now: model.now, time: model.time)
        e.extra = withSpecDetails(e.extra, d, type: .class)
        _ = model.perform(on ? "小テストを付けました" : "小テストを外しました", undo: { try model.repo.saveEvent(ev, isNew: false) }) { try model.repo.saveEvent(e, isNew: false) }
    }
    private func toggle(_ on: Bool) {
        withAnimation(.snappy) { update(on: on, scope: on ? scope : nil) }
        if !on { scope = "" }
    }
    private func saveScope() {
        let s = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ev = master, let here = ClassQuiz.on(ev, day: occurrence.start, time: model.time), (here.scope ?? "") != s else { return }
        update(on: true, scope: s)
    }
}
