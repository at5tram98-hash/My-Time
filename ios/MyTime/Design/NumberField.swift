import SwiftUI

/// 小数も入る数字の欄。1文字ごとに値へ反映する
/// （純正の `TextField(value:format:)` は確定するまで反映せず、入力の途中で「保存」や戻るを押すと消える）
struct NumberField: View {
    var placeholder: String
    @Binding var value: Double?
    @State private var text = ""
    @FocusState private var focused: Bool

    init(_ placeholder: String, value: Binding<Double?>) { self.placeholder = placeholder; _value = value }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
            .focused($focused)
            .onAppear { text = Self.show(value) }
            .onChange(of: text) { _, s in
                guard focused else { return }
                let v = Self.parse(s)
                if v != value { value = v }
            }
            // 打ち終えたら、範囲に収めた後の値を見せる
            .onChange(of: focused) { _, on in if !on { text = Self.show(value) } }
            .onChange(of: value) { _, v in if !focused { text = Self.show(v) } }
    }

    static func parse(_ s: String) -> Double? {
        let half = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return Double(half.filter { "0123456789.-".contains($0) }).flatMap { $0.isFinite ? $0 : nil }
    }
    static func show(_ v: Double?) -> String { v.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...6))) } ?? "" }
}
