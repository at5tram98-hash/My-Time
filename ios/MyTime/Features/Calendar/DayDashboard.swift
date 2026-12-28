import SwiftUI
import MyTimeCore

/// 日付を長押しで開く「この日」の画面。中身はホームと同じ部品（DayBriefContent）で、過ぎた日・先の日にも合わせて変わる
struct DayDashboard: View {
    var day: EpochMs
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var nav = HomeNavigator()

    var body: some View {
        let d0 = model.time.startOfDay(day)
        @Bindable var path = nav
        NavigationStack(path: $path.path) {
            TimelineView(.everyMinute) { ctx in
                ScrollView {
                    VStack(spacing: 14) { DayBriefContent(day: d0, tick: ctx.date) }
                        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(model.dayTitle(d0))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("予定を追加", systemImage: "calendar.badge.plus") { add(.event, d0) }
                        Button("タスクを追加", systemImage: "checklist") { add(.task, d0) }
                    } label: { Image(systemName: "plus") }
                        .accessibilityLabel("この日に追加")
                }
            }
            .navigationDestination(for: HomeRoute.self) { HomeDestination(route: $0) }
        }
        .environment(nav)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func add(_ kind: EditorSeed.Kind, _ d: EpochMs) {
        let st = model.defaultStart(on: d)
        router.open(.editor(EditorSeed(kind: kind, start: st, end: st + HOUR)))
    }
}

/// 日付のボタン：押すと今までどおり、長押しで「この日」の画面（長押しのあと、離しても押したことにしない）
struct DayPressButton<Label: View>: View {
    var action: () -> Void
    var onHold: () -> Void
    @ViewBuilder var label: Label
    @State private var held = false
    @State private var buzz = 0

    var body: some View {
        Button { if held { held = false } else { action() } } label: { label }
            // 次に押し始めたときに戻す（長押しのまま長く置いてから離しても、押したことにならない）
            .buttonStyle(PressReset { held = false })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                held = true; buzz += 1; onHold()
            })
            .sensoryFeedback(.impact(weight: .medium), trigger: buzz)
            .accessibilityAction(named: "この日の画面を開く", onHold)
    }
}

private struct PressReset: ButtonStyle {
    var onPress: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
            .onChange(of: configuration.isPressed) { _, on in if on { onPress() } }
    }
}
