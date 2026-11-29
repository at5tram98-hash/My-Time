import SwiftUI

/// The grab area sits above the system tab bar, outside the system Home gesture region.
/// The native sheet supplies interactive drag, detents, accessibility, and dismissal.
struct MyTimeControlAccessory: ViewModifier {
    var audio: AudioCenter
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        accessory(content)
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    AudioControlCenterView(audio: audio)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("閉じる") { isPresented = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
    }

    @ViewBuilder
    private func accessory(_ content: Content) -> some View {
        #if compiler(>=6.2.1)
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: audio.showsAccessory) {
                ControlCenterHandle(audio: audio, isPresented: $isPresented)
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if audio.showsAccessory {
                ControlCenterHandle(audio: audio, isPresented: $isPresented)
                    .padding(.horizontal, 16)
                    .background(.bar)
            }
        }
    }
}

/// タブバーの上の小さな表示（純正の「再生中」と同じ形）。イヤホンをつないでいるときだけ出る。
/// 左に案内の状態の丸、真ん中に次の案内（いつ・何）、押すと案内の設定を開く
private struct ControlCenterHandle: View {
    var audio: AudioCenter
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 10) {
                Image(systemName: audio.currentAnnouncement != nil ? "waveform" : "headphones")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(audio.canPlay ? Color.green : Color.secondary)
                    .symbolEffect(.variableColor.iterative, isActive: audio.currentAnnouncement != nil)
                    .frame(width: 22)
                Text(line).font(.subheadline).lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.25), value: line)
        .accessibilityLabel("音声案内")
        .accessibilityValue(line)
        .accessibilityHint("案内の設定を開きます")
    }

    /// 1行で：案内中ならその内容、そうでなければ次の案内、無ければ状態
    private var line: String {
        if let c = audio.currentAnnouncement { return "案内中：\(c.title)" }
        if audio.canPlay, let n = audio.nextAnnouncement { return "次の案内 \(model.hm(n.scheduledAt))・\(n.title)" }
        return audio.statusText
    }
}
