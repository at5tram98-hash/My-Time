import SwiftUI
import MyTimeCore

/// アカウントの設定。名前・学校・学年、自宅と学校の住所（場所の候補に出る）、この端末のデータ
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AccountKeys.name) private var name = ""
    @AppStorage(AccountKeys.school) private var school = ""
    @AppStorage(AccountKeys.grade) private var grade = ""
    @AppStorage(AccountKeys.home) private var home = ""
    @AppStorage(AccountKeys.schoolAddress) private var schoolAddress = ""

    var body: some View {
        Form {
            Section {
                labeled("名前", "person.fill", .blue) { TextField("名前", text: $name).multilineTextAlignment(.trailing).textContentType(.name) }
                labeled("学校", "graduationcap.fill", .indigo) { TextField("学校名", text: $school).multilineTextAlignment(.trailing).textContentType(.organizationName) }
                Picker(selection: $grade) {
                    Text("未設定").tag("")
                    ForEach(["中学1年", "中学2年", "中学3年", "高校1年", "高校2年", "高校3年", "大学1年", "大学2年", "大学3年", "大学4年", "大学院", "社会人"], id: \.self) { Text($0).tag($0) }
                } label: { rowLabel("学年", "number", .teal) }
            } header: { Text("プロフィール") } footer: { Text("この iPhone の中だけに保存します。") }

            Section {
                NavigationLink { SchoolCommuteView() } label: {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "tram.fill", tint: .teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("移動と通学")
                            Text(home.isEmpty && schoolAddress.isEmpty ? "自宅・学校の住所と移動時間" : [home.isEmpty ? nil : "自宅", schoolAddress.isEmpty ? nil : (school.isEmpty ? "学校" : school)].compactMap { $0 }.joined(separator: "・") + "の住所を登録済み")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("よく行く場所") } footer: { Text("自宅と学校の住所は「移動と通学」で決めます。予定の「場所と移動」で、最初に候補として出ます。") }

            Section {
                LabeledContent("予定", value: "\(model.events.count)件")
                LabeledContent("タスク", value: "\(model.tasks.count)件")
                LabeledContent("カレンダー", value: "\(model.calendars.count)個")
                LabeledContent("保存した場所", value: "\(model.settings.placeHistory.count)件")
            } header: { Text("この端末のデータ") } footer: {
                Text("データはこの iPhone の中に保存されます。「AI連携」で ChatGPT とつないだときだけ、連携に使う予定とタスクを送ります。")
            }
        }
        .navigationTitle("アカウント")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rowLabel(_ title: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 12) { RowIcon(symbol: symbol, tint: tint); Text(title) }
    }

    private func labeled<C: View>(_ title: String, _ symbol: String, _ tint: Color, @ViewBuilder _ field: () -> C) -> some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            Text(title).fixedSize()
            field()
        }
    }
}
