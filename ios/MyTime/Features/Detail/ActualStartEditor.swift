import SwiftUI
import MyTimeCore

/// Records an explicitly confirmed real timestamp, independently of the scheduled slot.
struct ActualStartEditor: View {
    var task: MTTask
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date

    init(task: MTTask) {
        self.task = task
        _start = State(initialValue: task.actualStart.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(task.title).font(.headline)
                    DatePicker("実際に始めた時刻", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text("入力した時刻から作業時間を記録します。予定の開始・終了時刻はそのまま残ります。")
                }
            }
            .navigationTitle(task.status == .notStarted ? "すでに始めています" : "開始時刻を修正")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("記録") {
                        let at = model.time.ms(start)
                        if model.perform("開始時刻を記録しました", { try model.repo.recordActualTaskStart(task.id, at: at) }) { dismiss() }
                    }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
