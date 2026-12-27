import SwiftUI
import MyTimeCore

/// ホーム：今日、いま何をすればいいか。中身は日付の長押しで開く「この日」の画面と同じ部品
struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack {
            // 日付が変わったら見出しも変わるよう、1分ごとに見直す（計算はその1回だけ。ほかのタブを見ている間は計算しない）
            TimelineView(.everyMinute) { _ in
                let day = model.time.startOfDay(model.now)
                ScrollView {
                    VStack(spacing: 14) {
                        DayBriefContent(day: day, active: router.tab == .home)
                        MyWorkShortcuts()
                    }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 28)
                }
                .dockTabBarOnScroll()
                .refreshable { await model.refreshAll() }
                .navigationTitle(model.dayTitle(day))
            }
            .background(Color(.systemGroupedBackground))
            .toolbar { MainToolbar() }
        }
    }
}

/// My Work への入口（朝・夜・清掃・持ち物）。詳しい中身と並び替えはタスクの中
private struct MyWorkShortcuts: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("My Work").font(.headline)
            HStack(spacing: 0) {
                item("朝", "sunrise.fill", .orange, model.morning.active != nil) { router.openTasks(model.morning.active != nil ? .morningRun : .morning) }
                item("夜", "moon.stars.fill", .indigo, model.night.active != nil) { router.openTasks(model.night.active != nil ? .nightRun : .night) }
                item("清掃", "bubbles.and.sparkles.fill", .teal, model.cleaning.active != nil) { router.openTasks(model.cleaning.active != nil ? .cleaningRun : .cleaning) }
                item("持ち物", "bag.fill", .brown, false) { router.openTasks(.belongings) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 20)
    }

    private func item(_ title: String, _ symbol: String, _ tint: Color, _ running: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(tint)
                    .frame(width: 48, height: 48)
                    .background(tint.opacity(0.13), in: Circle())
                Text(running ? "\(title)・進行中" : title).font(.caption.weight(.medium))
                    .foregroundStyle(running ? tint : Color.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("home.work.\(title)")
    }
}
