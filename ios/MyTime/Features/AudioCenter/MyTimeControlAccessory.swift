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
            content.tabViewBottomAccessory(isEnabled: audio.isEnabled) {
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
            if audio.isEnabled {
                ControlCenterHandle(audio: audio, isPresented: $isPresented)
                    .padding(.horizontal, 16)
                    .background(.bar)
            }
        }
    }
}

private struct ControlCenterHandle: View {
    var audio: AudioCenter
    @Binding var isPresented: Bool
    @GestureState private var lift: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "headphones").foregroundStyle(audio.canPlay ? Color.green : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MyTimeコントロールセンター").font(.subheadline.weight(.semibold))
                    Text(audio.statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(y: reduceMotion ? 0 : lift)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .updating($lift) { value, state, _ in
                    guard abs(value.translation.height) > abs(value.translation.width) else { return }
                    state = max(-44, min(0, value.translation.height))
                }
                .onEnded { value in
                    if value.translation.height < -30 && abs(value.translation.height) > abs(value.translation.width) {
                        isPresented = true
                    }
                }
        )
        .accessibilityLabel("MyTimeコントロールセンターを開く")
        .accessibilityHint("Audio Center のオン・オフと案内の設定。上にスワイプしても開けます")
        .accessibilityValue(audio.statusText)
    }
}
