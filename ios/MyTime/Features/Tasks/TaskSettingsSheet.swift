import SwiftUI
import MyTimeCore

/// タスクの設定（タスクタブの右上の歯車）。並び・まとめ方・一番上に出すもの・生活の項目を選ぶ
struct TaskSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tasks.sort") private var sort = "time"
    @AppStorage("tasks.group") private var grouping = "when"
    @AppStorage("tasks.showNext") private var showNext = true
    @AppStorage("tasks.showLife") private var showLife = true
    @AppStorage("life.showMorning") private var showMorning = true
    @AppStorage("life.showCleaning") private var showCleaning = true
    @AppStorage("life.showBelongings") private var showBelongings = true
    @AppStorage("life.showNight") private var showNight = true
    @AppStorage("life.showFocus") private var showFocus = true
    @AppStorage("life.showJob") private var showJob = true
    @AppStorage("life.order") private var order = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("並びとまとめ方") {
                    Picker(selection: $sort) {
                        Text("時刻の順").tag("time"); Text("締切の順").tag("deadline")
                        Text("追加した順").tag("created"); Text("名前の順").tag("title")
                    } label: { Label("並び", systemImage: "arrow.up.arrow.down") }
                    Picker(selection: $grouping) {
                        Text("いつ（今日・明日…）").tag("when"); Text("カテゴリー").tag("category"); Text("まとめない").tag("none")
                    } label: { Label("まとめ方", systemImage: "square.stack") }
                }
                Section {
                    Toggle(isOn: $showNext) { Label("次にやること", systemImage: "play.circle") }
                    Toggle(isOn: $showLife.animation(.snappy)) { Label("My Work", systemImage: "square.grid.2x2") }
                } header: { Text("一番上に出すもの") } footer: {
                    if !showLife { Text("出さないものも、なくなりはしません。あとでいつでも戻せます。") }
                }
                if showLife {
                    Section {
                        ForEach(LifeTile.ordered(order)) { t in
                            Toggle(isOn: shown(t)) { lifeLabel(t.title, t.symbol, t.tint) }
                        }
                        .onMove { from, to in
                            var x = LifeTile.ordered(order); x.move(fromOffsets: from, toOffset: to)
                            order = x.map(\.rawValue).joined(separator: ",")
                        }
                    } header: { Text("My Work に出すもの") } footer: {
                        Text("長押しして動かすと、並び順を変えられます。出さないものも、なくなりはしません。")
                    }
                }
            }
            .navigationTitle("タスクの設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } }
            }
            .sensoryFeedback(.selection, trigger: [sort, grouping])
        }
        .presentationDetents([.medium, .large])
    }

    private func shown(_ t: LifeTile) -> Binding<Bool> {
        switch t {
        case .morning: return $showMorning
        case .night: return $showNight
        case .cleaning: return $showCleaning
        case .belongings: return $showBelongings
        case .focus: return $showFocus
        case .job: return $showJob
        }
    }

    private func lifeLabel(_ t: String, _ s: String, _ c: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: s).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(c.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(t)
        }
        .padding(.leading, 8)
    }
}
