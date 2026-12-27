import SwiftUI
import MyTimeCore

/// 予定 ⇄ タスクの変換（詳細の「…」と、長押しのカードから）
extension AppModel {
    /// 予定をタスクに変える。繰り返しの予定では、渡した回だけを変える
    @discardableResult
    func convertToTask(occurrenceId: String, router: Router) -> Bool {
        let parsed = parseOccurrenceId(occurrenceId)
        let id = parsed?.masterId ?? occurrenceId
        guard let ev = repo.event(id) else { return false }
        var undo: ConversionUndo?
        let ok = perform("タスクに変えました", undo: {
            guard let undo else { return }
            try self.repo.undoConversion(undo)
            // 変えたあとの画面を開いたままなら、元の予定へ戻す
            if router.stack.last == .task(undo.id) { router.replace(.event(occurrenceId)) }
        }) {
            undo = try repo.convertEventToTask(id, originalStart: ev.recurrence == nil ? nil : parsed?.originalStart ?? ev.start, time: time)
        }
        guard ok, let undo else { return false }
        router.showConverted(.task(undo.id), from: .event(occurrenceId))
        return true
    }

    /// タスクを予定に変える。時刻のないタスクは start・end を渡す
    @discardableResult
    func convertToEvent(taskId: String, start: EpochMs? = nil, end: EpochMs? = nil, router: Router) -> Bool {
        var undo: ConversionUndo?
        let ok = perform("予定に変えました", undo: {
            guard let undo else { return }
            try self.repo.undoConversion(undo)
            if router.stack.last == .event(undo.id) { router.replace(.task(taskId)) }
        }) {
            undo = try repo.convertTaskToEvent(taskId, start: start, end: end, time: time)
        }
        guard ok, let undo else { return false }
        router.showConverted(.event(undo.id), from: .task(taskId))
        return true
    }
}

extension Router {
    /// 元の詳細を開いていれば、その場で変えたあとの詳細に入れ替える。開いていなければ重ねて開く
    func showConverted(_ new: SheetRoute, from old: SheetRoute) {
        if stack.last == old { replace(new) } else { open(new) }
    }
}

/// 時刻の決まっていないタスクを予定にするとき、日時だけを選ぶ小さなシート
struct ConvertTimeSheet: View {
    var task: MTTask
    /// 決めた開始と終了
    var onPick: (EpochMs, EpochMs) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date()
    @State private var minutes = 60
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("開始", selection: $start)
                    GlassSlider(value: $minutes, steps: [15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360], label: { durationLabel($0) }, tint: .blue, symbol: "clock", title: "長さ")
                } header: { Text(task.title) } footer: {
                    let s = model.time.ms(start)
                    Text("\(model.time.dayLabel(s)) \(model.hm(s))〜\(model.hm(s + EpochMs(minutes) * MINUTE))の予定になります。").monospacedDigit()
                }
            }
            .navigationTitle("予定に変える")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("変える") {
                        let s = model.time.ms(start) / MINUTE * MINUTE
                        dismiss()
                        onPick(s, s + EpochMs(minutes) * MINUTE)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            start = model.time.date((model.now / (15 * MINUTE) + 1) * 15 * MINUTE)
            if let m = task.estimateMinutes { minutes = [15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360].min { abs($0 - m) < abs($1 - m) } ?? 60 }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
