import SwiftUI
import MyTimeCore

struct BetaCleaningMapSection: View {
    @Environment(AppModel.self) private var model
    @State private var dueOnly = false
    let onSelect: (String) -> Void

    var body: some View {
        let book = model.cleaning
        let layout = book.effectiveLayout
        let due = book.areasNeedingCleaning(now: model.now, time: model.time)
        let dueIDs = Set(due.map(\.id))
        let unplaced = book.areas.filter { area in !layout.rooms.contains { $0.areaID == area.id } }
        Section {
            VStack(alignment: .leading, spacing: 9) {
                summary(due.count)
                filter
            }
            .padding(.vertical, 4)
            if book.areas.isEmpty {
                ContentUnavailableView("部屋がありません", systemImage: "square.dashed")
            } else {
                BetaCleaningCanvas(layout: layout, book: book, focus: dueOnly ? dueIDs : nil, onSelect: onSelect)
                    .frame(height: 206)
                    .accessibilityIdentifier("beta.cleaning.map")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { legend }
                    VStack(alignment: .leading, spacing: 4) { legend }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                if dueOnly && due.isEmpty {
                    Label("要清掃の部屋はありません", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .transition(.betaReveal)
                }
                if let next = due.first, dueOnly {
                    Button { onSelect(next.id) } label: {
                        DailyRow(title: next.name, icon: "arrow.right.circle", detail: "要清掃の場所を開く", tint: .teal, arrow: true)
                    }
                    .buttonStyle(BetaPressStyle())
                    .transition(.betaReveal)
                }
                ForEach(unplaced.filter { !dueOnly || dueIDs.contains($0.id) }) { area in
                    Button { onSelect(area.id) } label: {
                        DailyRow(title: area.name, icon: area.symbol, value: "未配置", tint: .secondary, arrow: true)
                    }
                }
            }
            NavigationLink { BetaCleaningLayoutEditor() } label: {
                Label("間取りを編集", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("beta.cleaning.edit")
        } footer: {
            if layout.isSample { Text("表示中の間取りは例です。編集で実際の部屋に合わせられます。") }
        }
        .betaAnimation(value: dueOnly)
    }

    private func summary(_ count: Int) -> some View {
        Label(count == 0 ? "すべて清掃済み" : "要清掃 \(count)部屋", systemImage: "sparkles")
            .font(.subheadline.weight(.semibold)).foregroundStyle(.teal)
            .betaAnimation(value: count)
    }

    @ViewBuilder
    private var legend: some View {
        Label("要清掃", systemImage: "exclamationmark.circle").labelStyle(.titleAndIcon).foregroundStyle(.orange)
        Label("清掃済み", systemImage: "checkmark.circle").labelStyle(.titleAndIcon).foregroundStyle(.green)
        Label("未記録", systemImage: "circle.dashed").labelStyle(.titleAndIcon)
    }

    private var filter: some View {
        Picker("表示する部屋", selection: $dueOnly) {
            Text("すべて").tag(false)
            Text("要清掃").tag(true)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("beta.cleaning.filter")
    }
}

private struct BetaCleaningCanvas: View {
    @Environment(AppModel.self) private var model
    let layout: CleaningLayout
    let book: CleaningBook
    var focus: Set<String>?
    var selected: String?
    var zoom: Double = 1
    let onSelect: (String) -> Void
    var onChange: ((CleaningRoomPlacement) -> Void)?

    var body: some View {
        GeometryReader { geo in
            let unit = max(1, min((geo.size.width - 20) / max(1, layout.width),
                                  (geo.size.height - 20) / max(1, layout.height))) * zoom
            ScrollView([.horizontal, .vertical]) {
                layoutContent(unit: unit)
                    .padding(10)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollDisabled(zoom == 1)
            .scrollIndicators(zoom == 1 ? .hidden : .visible)
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary) }
    }

    private func layoutContent(unit: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                var lines = Path()
                for x in stride(from: 0.0, through: size.width, by: unit) {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: 0.0, through: size.height, by: unit) {
                    lines.move(to: CGPoint(x: 0, y: y))
                    lines.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(lines, with: .color(.secondary.opacity(0.22)), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
            let hall = layout.corridor
            RoundedRectangle(cornerRadius: 4)
                .fill(.secondary.opacity(0.17))
                .overlay {
                    if hall.width * unit > 35, hall.height * unit > 24 {
                        Text("廊下").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: hall.width * unit, height: hall.height * unit)
                .offset(x: hall.x * unit, y: hall.y * unit)
                .accessibilityHidden(true)
            ForEach(layout.rooms) { room in
                if let area = book.areas.first(where: { $0.id == room.id }) {
                    BetaFloorRoom(room: room, corridor: hall, area: area,
                                  state: book.areaState(area, now: model.now, time: model.time),
                                  unit: unit, selected: selected == room.id,
                                  dimmed: focus.map { !$0.contains(room.id) } ?? false,
                                  onSelect: { onSelect(room.id) }, onChange: onChange)
                        .offset(x: room.rect.x * unit, y: room.rect.y * unit)
                        .zIndex(selected == room.id ? 1 : 0)
                        .betaAnimation(.snappy(duration: 0.28), value: room.rect)
                }
            }
        }
        .frame(width: layout.width * unit, height: layout.height * unit)
        .betaAnimation(value: zoom)
        .accessibilityElement(children: .contain)
    }
}

private struct BetaFloorRoom: View {
    let room: CleaningRoomPlacement
    let corridor: CleaningMapRect
    let area: CleaningArea
    let state: CleaningAreaState
    let unit: CGFloat
    let selected: Bool
    let dimmed: Bool
    let onSelect: () -> Void
    let onChange: ((CleaningRoomPlacement) -> Void)?
    @GestureState private var moving: CGSize = .zero
    @State private var sizing: CGSize = .zero

    var body: some View {
        let rect = room.rect
        let tint: Color = switch state {
        case .complete: .green
        case .partial, .due: .orange
        case .inProgress: .teal
        case .unrecorded: .secondary
        }
        let width = max(unit, rect.width * unit + sizing.width)
        let height = max(unit, rect.height * unit + sizing.height)
        Button(action: onSelect) {
            RoundedRectangle(cornerRadius: 5)
                .fill((selected ? Color.accentColor : tint).opacity(0.19))
                .overlay(alignment: doorAlignment) {
                    Capsule()
                        .fill(room.connects(to: corridor) ? Color.teal : Color.orange)
                        .frame(width: room.door == .top || room.door == .bottom ? min(18, width / 2) : 3,
                               height: room.door == .leading || room.door == .trailing ? min(18, height / 2) : 3)
                        .betaAnimation(value: room.door)
                }
                .overlay {
                    if width >= 18 && height >= 17 {
                        ViewThatFits {
                            VStack(spacing: 4) {
                                HStack(spacing: 4) { Image(systemName: area.symbol); Text(area.name) }
                                    .font(.caption2.weight(.semibold))
                                HStack(spacing: 4) { Image(systemName: statusIcon); Text(state.label) }
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .fixedSize()
                            HStack(spacing: 4) { Image(systemName: statusIcon); Text(area.name) }
                                .font(.caption2.weight(.semibold)).fixedSize()
                            Image(systemName: statusIcon).font(.caption2.weight(.semibold))
                        }
                        .padding(3)
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Color.accentColor : tint, lineWidth: selected ? 2 : 1) }
                .frame(width: width, height: height)
        }
        .buttonStyle(BetaPressStyle())
        .foregroundStyle(.primary)
        .accessibilityLabel("\(area.name)、\(state.label)、\(area.items.count)箇所")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("beta.cleaning.room.\(area.id)")
        .overlay {
            if selected && onChange != nil {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                        .updating($moving) { value, offset, _ in offset = value.translation }
                        .onEnded { value in
                            var draft = room
                            draft.rect.x += (value.translation.width / unit).rounded()
                            draft.rect.y += (value.translation.height / unit).rounded()
                            onChange?(draft)
                        })
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if selected && onChange != nil && width >= 44 && height >= 44 {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.weight(.bold))
                    .frame(width: 35, height: 35)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .overlay {
                        PressDragRecognizer(
                            minimumDuration: 0.16,
                            onChanged: { _, translation in sizing = translation },
                            onEnded: { _, translation in
                                sizing = .zero
                                var draft = room
                                draft.rect.width += (translation.width / unit).rounded()
                                draft.rect.height += (translation.height / unit).rounded()
                                onChange?(draft)
                            },
                            onCancelled: { sizing = .zero },
                            windowTranslation: true
                        )
                    }
                    .accessibilityHidden(true)
                    .transition(.scale(scale: 0.75).combined(with: .opacity))
            }
        }
        .opacity(dimmed ? 0.34 : 1)
        .offset(moving)
        .betaAnimation(value: selected)
        .betaAnimation(value: dimmed)
    }

    private var statusIcon: String {
        switch state {
        case .complete: "checkmark.circle"
        case .partial: "circle.lefthalf.filled"
        case .due: "exclamationmark.circle"
        case .inProgress: "clock.fill"
        case .unrecorded: "circle.dashed"
        }
    }

    private var doorAlignment: Alignment {
        switch room.door {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

struct BetaCleaningLayoutEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var layout = CleaningLayout.sample(for: [])
    @State private var selected: String?
    @State private var original: CleaningLayout?
    @State private var storedAtLoad: CleaningLayout?
    @State private var zoom: Double = 1
    @State private var undo: [CleaningLayout] = []
    @State private var redo: [CleaningLayout] = []
    @State private var showDimensions = false
    @State private var showReset = false
    @State private var confirmDiscard = false
    @State private var snapIssue: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var areas: [CleaningArea] { model.cleaning.areas }
    private var validation: String? { layout.validationMessage(areas: areas) }
    private var selection: CleaningRoomPlacement? { layout.rooms.first { $0.id == selected } }
    private var unchanged: Bool { original == layout && !layout.isSample }

    var body: some View {
        VStack(spacing: 0) {
            canvasControls
            Form {
                statusSection
                editingSections
            }
            .contentMargins(.bottom, 52, for: .scrollContent)
        }
        .navigationTitle("間取りを編集")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if let original, layout != original { confirmDiscard = true }
                    else { dismiss() }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("戻る")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save).fontWeight(.semibold).disabled(unchanged || validation != nil)
                    .accessibilityIdentifier("beta.cleaning.save")
            }
        }
        .confirmationDialog("間取りの変更を破棄しますか？", isPresented: $confirmDiscard) {
            Button("変更を破棄して戻る", role: .destructive) { dismiss() }
            Button("編集を続ける", role: .cancel) {}
        }
        .confirmationDialog("編集内容を間取り例に置き換えますか？", isPresented: $showReset) {
            Button("間取り例を読み込む") { record(.sample(for: areas)) }
        } message: { Text("保存するまで清掃マップには反映されません。") }
        .onAppear {
            guard original == nil else { return }
            layout = model.cleaning.effectiveLayout
            original = layout
            storedAtLoad = model.cleaning.layout
        }
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.impact(weight: .light), trigger: undo.count)
    }

    private var canvasControls: some View {
        VStack(spacing: 6) {
            BetaCleaningCanvas(layout: layout, book: model.cleaning, selected: selected, zoom: zoom,
                               onSelect: { selected = $0 }, onChange: update)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 176 : 236)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { historyButtons; Spacer(minLength: 6); zoomButtons }
                VStack(alignment: .leading) { historyButtons; zoomButtons }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    private var statusSection: some View {
        Section {
            Label(snapIssue ?? validation ?? "保存できます", systemImage: validation == nil && snapIssue == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(validation == nil && snapIssue == nil ? Color.teal : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .betaAnimation(value: validation)
                .betaAnimation(value: snapIssue)
                .accessibilityIdentifier("beta.cleaning.validation")
        } footer: {
            Text("部屋を選び、ドラッグして動かします。角を長押しすると大きさを変えられます。")
        }
    }

    @ViewBuilder
    private var editingSections: some View {
        if !areas.isEmpty {
            Section("部屋") {
                Picker("部屋を選ぶ", selection: $selected) {
                    Text("選択なし").tag(String?.none)
                    ForEach(areas) { area in Text(area.name).tag(Optional(area.id)) }
                }
                .accessibilityIdentifier("beta.cleaning.select")
                if let room = selection {
                    roomInspector(room)
                        .transition(.betaReveal)
                } else if let selected, let area = areas.first(where: { $0.id == selected }) {
                    Button("\(area.name)を配置", systemImage: "plus.square") { place(area) }
                        .transition(.betaReveal)
                }
            }
            .betaAnimation(value: selected)
        }
        Section {
            DisclosureGroup("間取りと廊下の寸法", isExpanded: $showDimensions) {
                Stepper("横 \(Int(layout.width))", value: dimension(\.width), in: 4...40)
                Stepper("縦 \(Int(layout.height))", value: dimension(\.height), in: 4...80)
                rectControls { layout.corridor } write: { rect in
                    var next = layout
                    next.corridor = rect
                    record(next)
                }
            }
            .betaAnimation(value: showDimensions)
            Button("間取り例を読み込む", systemImage: "square.grid.2x2") { showReset = true }
        }
    }

    private var historyButtons: some View {
        HStack(spacing: 5) {
            tool("元に戻す", "arrow.uturn.backward", disabled: undo.isEmpty) {
                guard let previous = undo.popLast() else { return }
                redo.append(layout)
                layout = previous
            }
            tool("やり直す", "arrow.uturn.forward", disabled: redo.isEmpty) {
                guard let next = redo.popLast() else { return }
                undo.append(layout)
                layout = next
            }
        }
        .betaAnimation(value: undo.isEmpty)
        .betaAnimation(value: redo.isEmpty)
    }

    private var zoomButtons: some View {
        HStack(spacing: 5) {
            tool("縮小", "minus.magnifyingglass", disabled: zoom <= 1) { zoom = max(1, zoom - 0.5) }
            Text(zoom.formatted(.percent)).font(.caption.monospacedDigit())
                .contentTransition(.numericText())
            tool("拡大", "plus.magnifyingglass", disabled: zoom >= 2.5) { zoom = min(2.5, zoom + 0.5) }
        }
        .betaAnimation(value: zoom)
    }

    private func tool(_ label: String, _ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(BetaPressStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("beta.cleaning.tool.\(symbol)")
        .disabled(disabled)
        .opacity(disabled ? 0.43 : 1)
    }

    @ViewBuilder
    private func roomInspector(_ room: CleaningRoomPlacement) -> some View {
        let connects = room.connects(to: layout.corridor)
        Button {
            recordSnapped(room)
        } label: {
            Label("入口を廊下に合わせる", systemImage: connects ? "checkmark.circle" : "arrow.down.to.line")
                .frame(minHeight: 44)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityIdentifier("beta.cleaning.snap")
        .buttonStyle(BetaPressStyle())
        .disabled(connects)
        .betaAnimation(value: connects)
        Picker("入口の向き", selection: Binding(get: {
            layout.rooms.first { $0.id == room.id }?.door ?? room.door
        }, set: { edge in
            var next = layout.rooms.first { $0.id == room.id } ?? room
            next.door = edge
            update(next)
        })) {
            ForEach(CleaningDoorEdge.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        rectControls { layout.rooms.first { $0.id == room.id }?.rect ?? room.rect } write: { rect in
            var draft = layout.rooms.first { $0.id == room.id } ?? room
            draft.rect = rect
            update(draft)
        }
    }

    private func rectControls(_ read: @escaping () -> CleaningMapRect,
                              write: @escaping (CleaningMapRect) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["左から", "上から", "幅", "高さ"].indices, id: \.self) { index in
                let fields: [(String, WritableKeyPath<CleaningMapRect, Double>, ClosedRange<Double>)] = [
                    ("左から", \.x, 0...39), ("上から", \.y, 0...79), ("幅", \.width, 1...40), ("高さ", \.height, 1...80)
                ]
                let (label, key, range) = fields[index]
                Stepper("\(label) \(read()[keyPath: key].formatted())", value: Binding(get: {
                    read()[keyPath: key]
                }, set: { value in
                    var rect = read()
                    rect[keyPath: key] = value
                    write(rect)
                }), in: range)
                .frame(minHeight: 44)
                .monospacedDigit()
            }
        }
    }

    private func dimension(_ key: WritableKeyPath<CleaningLayout, Double>) -> Binding<Double> {
        Binding(get: { layout[keyPath: key] }, set: { value in
            var next = layout
            next[keyPath: key] = value
            record(next)
        })
    }

    private func record(_ next: CleaningLayout) {
        guard next != layout else { return }
        snapIssue = nil
        undo.append(layout)
        if undo.count > 40 { undo.removeFirst() }
        redo.removeAll()
        layout = next
    }

    private func update(_ proposed: CleaningRoomPlacement) {
        guard let index = layout.rooms.firstIndex(where: { $0.id == proposed.id }) else { return }
        var next = layout
        var room = proposed
        room.rect.width = min(layout.width, max(1, room.rect.width))
        room.rect.height = min(layout.height, max(1, room.rect.height))
        room.rect.x = min(layout.width - room.rect.width, max(0, room.rect.x))
        room.rect.y = min(layout.height - room.rect.height, max(0, room.rect.y))
        next.rooms[index] = room
        record(next)
    }

    private func recordSnapped(_ room: CleaningRoomPlacement) {
        let hall = layout.corridor
        let candidates = CleaningDoorEdge.allCases.compactMap { edge -> CleaningRoomPlacement? in
            var candidate = room
            candidate.door = edge
            switch edge {
            case .top, .bottom:
                candidate.rect.x = min(hall.maxX - 0.5, max(hall.x + 0.5, room.rect.x + room.rect.width / 2)) - room.rect.width / 2
                candidate.rect.y = edge == .top ? hall.maxY : hall.y - room.rect.height
            case .leading, .trailing:
                candidate.rect.x = edge == .leading ? hall.maxX : hall.x - room.rect.width
                candidate.rect.y = min(hall.maxY - 0.5, max(hall.y + 0.5, room.rect.y + room.rect.height / 2)) - room.rect.height / 2
            }
            guard candidate.rect.fits(width: layout.width, height: layout.height),
                  candidate.connects(to: hall),
                  !layout.rooms.contains(where: { $0.id != room.id && $0.rect.overlaps(candidate.rect) })
            else { return nil }
            return candidate
        }
        func distance(_ item: CleaningRoomPlacement) -> Double {
            abs(item.rect.x - room.rect.x) + abs(item.rect.y - room.rect.y)
        }
        if let snap = candidates.min(by: { distance($0) < distance($1) }) { update(snap) }
        else { snapIssue = "入口をつなげられる空きがありません" }
    }

    private func place(_ area: CleaningArea) {
        var next = layout.reconciled(with: areas)
        if !next.rooms.contains(where: { $0.id == area.id }) {
            next.rooms.append(.init(areaID: area.id, rect: .init(x: 0, y: 0, width: 3, height: 3), door: .trailing))
        }
        record(next)
    }

    private func save() {
        var book = model.cleaning
        guard book.layout == storedAtLoad else {
            model.errorMessage = "間取りが別の画面で更新されました。開き直してください。"
            return
        }
        guard validation == nil else { return }
        var saved = layout
        saved.isSample = false
        book.layout = saved
        if model.saveCleaning(book, message: "間取りを保存しました") { dismiss() }
    }
}
