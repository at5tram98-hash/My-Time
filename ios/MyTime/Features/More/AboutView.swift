import SwiftUI
import MyTimeCore

/// このアプリについて：バージョン・データの扱い・使う許可・困ったとき
struct AboutView: View {
    @Environment(AppModel.self) private var model

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "\(v)（\(b)）"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(LinearGradient(colors: [Color(red: 1, green: 0.55, blue: 0.35), Color(red: 0.98, green: 0.3, blue: 0.4)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                    Text("My Time").font(.title2.weight(.bold))
                    Text("バージョン \(version)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    Text("予定とタスク、朝の準備をひとつに。").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                info("iphone", .blue, "データはこの iPhone の中に", "予定・タスク・朝の準備・持ち物などは、この iPhone の中だけに保存します。広告や追跡はしません。")
                info("bubble.left.and.text.bubble.right.fill", .green, "ChatGPT と連携したときだけ送ります", "「AI連携」で ChatGPT とつないだときだけ、連携に使う予定とタスクを連携用のサーバーへ送ります。つながないときは送りません。")
                info("person.crop.circle", .indigo, "プロフィールと住所", "名前・学校・自宅と学校の住所は、場所の候補と移動時間の計算にだけ使います。")
            } header: { Text("データの扱い") }

            Section {
                info("bell.badge.fill", .red, "通知", "予定やタスクの前に知らせるため。オンにしたときだけ許可を求めます。")
                info("alarm.fill", .orange, "アラーム", "起床やタスクの開始を、時計のアラームと同じように鳴らすため（iOS 26 以降）。")
                info("platter.filled.top.iphone", .purple, "ロック画面の表示", "次の予定やいまの準備を、ロック画面とダイナミックアイランドに出すため。")
            } header: { Text("使う許可") } footer: {
                Text("許可は iPhone の「設定」アプリでいつでも変えられます。")
            }

            Section {
                Button {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                } label: { Label("iPhone の設定で許可を見る", systemImage: "gear") }
                NavigationLink { DiagnosticsView() } label: { Label("診断（うまく動かないとき）", systemImage: "stethoscope") }
            } header: { Text("困ったとき") }

            Section {
                LabeledContent("予定", value: "\(model.events.count)件")
                LabeledContent("タスク", value: "\(model.tasks.count)件")
            } header: { Text("保存している件数") }
        }
        .navigationTitle("このアプリについて")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func info(_ symbol: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
