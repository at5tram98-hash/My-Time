import SwiftUI

/// 階層の1行目：記号・名前・いちばん大事な値だけ。押すと詳しい画面へ進む（純正の「設定」と同じ見せ方）。
/// 説明や内訳はここに書かず、進んだ先の画面に置く。
struct LayerRow: View {
    var title: String
    var symbol: String
    var tint: Color
    var value: String?
    /// 値を目立たせる（金額・残り日数など、この画面でいちばん見たいもの）
    var strong = false
    /// 値がまだ無いとき（「未設定」など）は薄く
    var valueTint: Color?

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, tint: tint)
            Text(title).foregroundStyle(Color.primary).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 12)
            if let value {
                Text(value)
                    .font(strong ? .body.weight(.semibold) : .body)
                    .foregroundStyle(valueTint ?? (strong ? Color.primary : Color.secondary))
                    .monospacedDigit().lineLimit(1).truncationMode(.tail)
                    .contentTransition(.numericText())
            }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
}

/// 進んだ先の画面のいちばん上：大きな値と、そのひとことの説明
struct LayerHero: View {
    var value: String
    var caption: String
    var tint: Color = .primary

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(caption).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
