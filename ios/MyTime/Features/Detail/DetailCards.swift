import SwiftUI
import MyTimeCore

// 予定・タスクの詳細を組み立てるカード（ヘルスケアのように、色つきの小さな見出し・大きな値・短い補足）。
// 一覧（List）の中に透明な行として並べる。1つの行に複数のカードが入るので、進む先は NavigationLink ではなく Button で開く。

/// カードの見出し：小さな記号と名前（色つき）、右に補足と「進む」しるし
struct DetailCardHeader: View {
    var title: String
    var symbol: String
    var tint: Color
    var trailing: String?
    var trailingTint: Color?
    var chevron = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(tint)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            Spacer(minLength: 6)
            if let trailing {
                Text(trailing).font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(trailingTint ?? .secondary).lineLimit(1).contentTransition(.numericText())
            }
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
    }
}

/// 横に2つ並ぶ小さなカードの中身
struct DetailTile: Identifiable {
    var id: String { title }
    var title: String
    var symbol: String
    var tint: Color
    var value: String
    var caption: String?
    var valueTint: Color?
    /// nil のときは見るだけ
    var action: (() -> Void)?
}

/// 小さなカードを2列に並べる（余った1枚は横いっぱい）
struct DetailTileGrid: View {
    var tiles: [DetailTile]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: 2)), id: \.self) { i in
                HStack(spacing: 10) {
                    tile(tiles[i])
                    if i + 1 < tiles.count { tile(tiles[i + 1]) }
                }
                // 並んだ2枚の高さをそろえる
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func tile(_ t: DetailTile) -> some View {
        let face = VStack(alignment: .leading, spacing: 10) {
            DetailCardHeader(title: t.title, symbol: t.symbol, tint: t.tint, chevron: t.action != nil)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                    .foregroundStyle(t.valueTint ?? .primary).lineLimit(2).minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                if let c = t.caption, !c.isEmpty { Text(c).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity, alignment: .topLeading)
        .card()
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        if let action = t.action {
            Button(action: action) { face }.buttonStyle(PressableStyle())
        } else { face }
    }
}

/// 横いっぱいのカード。action があれば、見出しも中身も押せる
struct DetailCard<Content: View>: View {
    var title: String
    var symbol: String
    var tint: Color
    var trailing: String?
    var trailingTint: Color?
    var action: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        let face = VStack(alignment: .leading, spacing: 10) {
            DetailCardHeader(title: title, symbol: symbol, tint: tint, trailing: trailing, trailingTint: trailingTint, chevron: action != nil)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        if let action { Button(action: action) { face }.buttonStyle(PressableStyle()) } else { face }
    }
}

extension View {
    /// カードを一覧の透明な行にする
    func detailRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            .listRowSeparator(.hidden)
    }
}

/// まだ入れていない項目：押すとその場の小さなシートで足せる
struct DetailAddChips: View {
    struct Item: Identifiable { var id: String { title }; var title: String; var symbol: String; var action: () -> Void }
    var items: [Item]

    var body: some View {
        if !items.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(items) { item in
                    Button(action: item.action) {
                        HStack(spacing: 5) {
                            Image(systemName: item.symbol).imageScale(.small).foregroundStyle(Color.accentColor)
                            Text(item.title)
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                        .padding(.horizontal, 13).frame(minHeight: 36)
                        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// メモ：中身を見せ、押すとその場で直せる
struct DetailNotesCard: View {
    var notes: String
    var action: () -> Void
    var body: some View {
        DetailCard(title: "メモ", symbol: "note.text", tint: .indigo, action: action) {
            Text(notes).font(.body).foregroundStyle(Color.primary).lineLimit(8).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// リンク：1つずつ押して開く。直すのは右上の「編集」
struct DetailLinksCard: View {
    var links: [(title: String, url: URL)]
    var edit: () -> Void

    init(_ extra: JSONValue?, edit: @escaping () -> Void) {
        links = Self.read(extra)
        self.edit = edit
    }

    static func read(_ extra: JSONValue?) -> [(title: String, url: URL)] {
        (extra?["urls"]?.arrayValue ?? []).compactMap { l in
            guard let s = l["url"]?.stringValue, let u = URL(string: s) else { return nil }
            return (l["title"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? u.host() ?? s, u)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DetailEditableHeader(title: "リンク", symbol: "link", tint: .blue, edit: edit)
            ForEach(Array(links.enumerated()), id: \.offset) { i, l in
                if i > 0 { Divider() }
                Link(destination: l.url) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.title).foregroundStyle(Color.primary).lineLimit(1)
                            if let host = l.url.host(), host != l.title { Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                    .frame(minHeight: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .card()
    }
}

/// 中身を押して使うカードの見出し（直すのは右の「編集」）
struct DetailEditableHeader: View {
    var title: String
    var symbol: String
    var tint: Color
    var trailing: String?
    var trailingTint: Color?
    var edit: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            DetailCardHeader(title: title, symbol: symbol, tint: tint, trailing: trailing, trailingTint: trailingTint, chevron: false)
            Button("編集", action: edit).font(.subheadline).buttonStyle(.borderless)
        }
    }
}

/// 持ち物：何を持って行くかを見せ、押すと確認の画面へ
struct DetailBelongingsCard: View {
    var names: [String]
    var checked: Int?
    var open: () -> Void
    var edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DetailEditableHeader(title: "持ち物", symbol: "bag.fill", tint: .brown,
                                 trailing: checked.map { "\($0)/\(names.count)" } ?? "\(names.count)点",
                                 trailingTint: checked == names.count ? .green : nil, edit: edit)
            Button(action: open) {
                HStack(alignment: .center, spacing: 10) {
                    Text(names.prefix(8).joined(separator: "・") + (names.count > 8 ? " ほか\(names.count - 8)点" : ""))
                        .foregroundStyle(Color.primary).lineLimit(3).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(checked == names.count ? "確認済み" : "確認する").font(.subheadline.weight(.semibold))
                        .foregroundStyle(checked == names.count ? AnyShapeStyle(Color.green) : AnyShapeStyle(Color.accentColor)).fixedSize()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .card()
    }
}

/// 自分で作った種類の値
struct DetailStudioCard: View {
    var type: StudioType
    var rows: [(String, String)]
    var progress: (value: Double?, over: Bool, label: String)?
    var action: () -> Void

    var body: some View {
        DetailCard(title: type.name, symbol: IconMap.symbol(type.icon), tint: Color(hex: type.color), action: action) {
            VStack(alignment: .leading, spacing: 8) {
                if let progress {
                    Text(progress.label + (progress.over ? "・目標超え" : "")).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Color.primary)
                    ProgressView(value: progress.value ?? 0).tint(Color(hex: type.color))
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.0).foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Text(r.1).foregroundStyle(Color.primary).multilineTextAlignment(.trailing)
                    }
                    .font(.subheadline)
                }
                if rows.isEmpty && progress == nil { Text("値を入力する").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
    }
}

/// 通知の1行（選んでいなければ、いつもの設定）
@MainActor
func noticeSummary(_ extra: JSONValue?, standard: Int, chosen: Int? = nil) -> (value: String, caption: String?) {
    if let leads = chosenNoticeLeads(extra) {
        guard let first = leads.first else { return ("なし", nil) }
        return (NotifyPicker.label(first), leads.count > 1 ? leads.dropFirst().map { NotifyPicker.label($0) }.joined(separator: "・") : nil)
    }
    return (NotifyPicker.label(chosen ?? standard), chosen == nil ? "いつもの設定" : nil)
}
