import SwiftUI
import MyTimeCore

/// 新しい予定・タスクの「持ち物」の欄（1枚のカードにまとめる）。
/// 上：いつもの（毎日・勤務先・授業で自動で入る物。ここでは見るだけ）
/// 中：この予定で持っていく物の札（× で外す）
/// 下：その場で名前を入れて追加・候補の札を押して追加・一覧から選ぶ
struct EditorBelongingsCard: View {
    @Binding var selection: [BelongingItem]
    var spec: SpecTypeId?
    var title: String
    var employerId: String?
    @Binding var includeWorkplace: Bool
    var tint: Color
    /// 作成画面では1行（持って行く物と点数）だけ。中身は進んだ先で
    var asRow = false
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var added = 0
    @FocusState private var typing: Bool

    /// いつもの（この予定に自動で入る物）
    private var regular: [(source: String, items: [BelongingItem])] {
        var out: [(String, [BelongingItem])] = []
        if spec == .class {
            let all = model.belongingsSelection(source: "class:all")
            let mine = model.belongingsSelection(source: Repository.classBelongingsSource(title))
            let xs = all + mine.filter { m in !all.contains { $0.id == m.id } }
            if !xs.isEmpty { out.append(("授業", xs)) }
        }
        if let employerId, let e = model.employer(employerId) {
            let xs = model.belongingsSelection(source: "workplace:\(employerId)")
            if !xs.isEmpty { out.append((e.name, xs)) }
        }
        if model.everydayBring.enabled {
            let xs = model.belongingsSelection(source: "everyday")
            if !xs.isEmpty { out.append(("毎日", xs)) }
        }
        return out
    }

    /// 押すと入る候補（種類ごとのよく使う物＋前に使った物。入れた物は出さない）
    private var suggestions: [String] {
        let picked = Set(selection.map { name($0) })
        let regularNames = Set(regular.flatMap(\.items).map(\.name))
        var seen = Set<String>(), out: [String] = []
        let recent = model.belongingsBook.items.filter { $0.archivedAt == nil }.map(\.name)
        for n in BelongingSuggest.forSpec(spec) + recent where !picked.contains(n) && !regularNames.contains(n) && seen.insert(n).inserted {
            out.append(n)
            if out.count >= 8 { break }
        }
        return out
    }

    private func name(_ i: BelongingItem) -> String { model.belongingsBook.item(i.id)?.name ?? i.name }

    private func add(_ raw: String) {
        let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !selection.contains(where: { name($0) == n }) else { draft = ""; return }
        // 同じ名前の持ち物があれば、それを使う（同じ物が2つに分かれないように）
        let item = model.belongingsBook.items.first { $0.name == n && $0.archivedAt == nil } ?? BelongingItem(name: n)
        withAnimation(.snappy) { selection.append(item) }
        draft = ""
        added += 1
    }

    /// 1行に出す値：この予定の物があれば名前、なければ点数
    private var summary: String {
        let total = selection.count + regular.flatMap(\.items).count
        guard total > 0 else { return "なし" }
        guard let first = selection.first else { return "\(total)点" }
        return total == 1 ? name(first) : "\(name(first)) ほか\(total - 1)点"
    }

    var body: some View {
        if asRow {
            Section {
                NavigationLink {
                    // 名前を打ったまま戻っても、入れた物として残す
                    Form { card }
                    .onDisappear { add(draft) }
                    .navigationTitle("持ち物")
                    .navigationBarTitleDisplayMode(.inline)
                } label: { LayerRow(title: "持ち物", symbol: "bag.fill", tint: .brown, value: summary) }
                    .accessibilityIdentifier("editor.belongings")
            }
        } else { card }
    }

    private var card: some View {
        Section {
            // いつもの
            let reg = regular
            if !reg.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(reg, id: \.source) { r in
                        let isWork = employerId != nil && r.source == model.employer(employerId)?.name
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(r.source).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color(.tertiarySystemFill)))
                            Text(r.items.map(\.name).joined(separator: "・"))
                                .font(.subheadline).foregroundStyle(isWork && !includeWorkplace ? .tertiary : .secondary)
                                .strikethrough(isWork && !includeWorkplace)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                            if isWork {
                                Toggle("", isOn: $includeWorkplace).labelsHidden().controlSize(.mini).scaleEffect(0.8)
                            }
                        }
                    }
                    Text("いつもの物は自動で入ります").font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }

            // この予定で持っていく物
            if !selection.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(selection) { item in
                        HStack(spacing: 4) {
                            Text(name(item)).font(.subheadline.weight(.medium)).lineLimit(1)
                            Button {
                                withAnimation(.snappy) { selection.removeAll { $0.id == item.id } }
                            } label: {
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                                    .frame(width: 18, height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(name(item))を外す")
                        }
                        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
                        .background(Capsule().fill(tint.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.5))
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.vertical, 4)
            }

            // その場で追加
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(tint)
                TextField("持ち物を追加（例：充電器）", text: $draft)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { add(draft); typing = !draft.isEmpty }
                    .accessibilityIdentifier("editor.addBelonging")
                if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("追加") { add(draft) }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                }
            }

            // 候補（押すと入る）
            let sg = suggestions
            if !sg.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sg, id: \.self) { n in
                            Button { add(n) } label: {
                                Text("＋\(n)").font(.caption.weight(.medium))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(Color(.tertiarySystemFill)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 0))
            }

            NavigationLink { BelongingsPicker(selection: $selection, spec: spec) } label: {
                Text("一覧から選ぶ").font(.subheadline).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("この予定で持って行く物")
                Spacer()
                let total = selection.count + regular.flatMap(\.items).count
                if total > 0 {
                    Text("\(total)点").monospacedDigit().contentTransition(.numericText())
                }
            }
        }
        .sensoryFeedback(.selection, trigger: added)
    }
}
