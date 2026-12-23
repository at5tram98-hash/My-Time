import SwiftUI
import MyTimeCore

private func cleaningColor(_ state: CleaningAreaState) -> Color {
    switch state { case .complete: return .green; case .inProgress: return .blue; case .partial: return .orange; case .due: return .orange; case .unrecorded: return .secondary }
}
private func cleaningSymbol(_ state: CleaningAreaState) -> String {
    switch state { case .complete: return "checkmark.circle.fill"; case .inProgress: return "play.circle.fill"; case .partial: return "circle.lefthalf.filled"; case .due: return "clock.badge.exclamationmark"; case .unrecorded: return "circle.dashed" }
}

/// One connected drawing with walls and entrances. Buttons remain accessible and have an equivalent list.
struct CleaningFloorPlan: View {
    var layout: CleaningLayout
    var book: CleaningBook
    var now: EpochMs
    var time: DomainTime
    var selectedID: String? = nil
    var onSelect: (String) -> Void
    var onMove: ((String, Double, Double) -> Void)? = nil
    /// 編集：右下のつまみで大きさを変える（幅・高さの増減、目盛り）
    var onResize: ((String, Double, Double) -> Void)? = nil
    /// 編集：選んだ部屋の辺を押して入口を決める
    var onDoor: ((String, CleaningDoorEdge) -> Void)? = nil
    /// 編集：重なっている部屋（赤く示す）
    var conflicts: Set<String> = []
    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var resizeOffsets: [String: CGSize] = [:]
    @State private var snapTick = 0
    private var editing: Bool { onMove != nil }

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / CGFloat(layout.width)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(.secondarySystemGroupedBackground))
                // 編集中は目盛りの点（ここにぴたっと止まる）
                if editing {
                    Canvas { ctx, size in
                        for gx in 0...Int(layout.width) {
                            for gy in 0...Int(layout.height) {
                                let r = CGRect(x: CGFloat(gx) * unit - 1, y: CGFloat(gy) * unit - 1, width: 2, height: 2)
                                ctx.fill(Path(ellipseIn: r), with: .color(.secondary.opacity(0.35)))
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
                let hall = layout.corridor
                Rectangle().fill(Color.secondary.opacity(selectedID == "corridor" ? 0.18 : 0.08))
                    .overlay { if selectedID == "corridor" { Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 4])) } }
                    .frame(width: CGFloat(hall.width) * unit + (resizeOffsets["corridor"]?.width ?? 0), height: CGFloat(hall.height) * unit + (resizeOffsets["corridor"]?.height ?? 0))
                    .offset(x: CGFloat(hall.x) * unit + (dragOffsets["corridor"]?.width ?? 0), y: CGFloat(hall.y) * unit + (dragOffsets["corridor"]?.height ?? 0))
                    .onTapGesture { if editing { onSelect("corridor") } }
                    .gesture(moveGesture("corridor", unit: unit), including: editing ? .all : .none)
                if editing && selectedID == "corridor" {
                    resizeHandle("corridor", rect: hall, unit: unit)
                }
                Text("廊下").font(.caption2).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(hall.height > hall.width ? -90 : 0))
                    .position(x: CGFloat(hall.x + hall.width / 2) * unit, y: CGFloat(hall.y + hall.height / 2) * unit)
                    .accessibilityHidden(true)
                ForEach(layout.rooms) { room in
                    if let area = book.areas.first(where: { $0.id == room.areaID }) {
                        let state = book.areaState(area, now: now, time: time)
                        // 小さい部屋では、大きな記号→状態の文字の順に省く（枠からはみ出さないように）
                        let roomHeight = CGFloat(room.rect.height) * unit + (resizeOffsets[area.id]?.height ?? 0)
                        Button { onSelect(area.id) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 3) {
                                    Text(area.name).font(.caption.weight(.semibold)).lineLimit(roomHeight < 40 ? 1 : 2).foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                    Image(systemName: cleaningSymbol(state)).font(.caption2).foregroundStyle(cleaningColor(state))
                                }
                                if roomHeight >= 60 {
                                    Text(state.label).font(.caption2).foregroundStyle(cleaningColor(state)).lineLimit(2)
                                }
                                if roomHeight >= 100 {
                                    Spacer(minLength: 0)
                                    Image(systemName: area.symbol).font(.title2).foregroundStyle(.secondary.opacity(0.35)).frame(maxWidth: .infinity)
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(roomHeight < 60 ? 4 : 10)
                            .frame(width: CGFloat(room.rect.width) * unit, height: CGFloat(room.rect.height) * unit, alignment: .topLeading)
                            .frame(width: CGFloat(room.rect.width) * unit + (resizeOffsets[area.id]?.width ?? 0), height: roomHeight, alignment: .topLeading)
                            .clipped()
                            .background(cleaningColor(state).opacity(0.09))
                            .overlay { RoomWall(door: room.door).stroke(conflicts.contains(area.id) ? Color.red : selectedID == area.id ? Color.accentColor : Color.secondary.opacity(0.7), lineWidth: selectedID == area.id || conflicts.contains(area.id) ? 2.8 : 1.7) }
                            // つかんでいる間は少し浮かせる
                            .shadow(color: .black.opacity(dragOffsets[area.id] != nil ? 0.25 : 0), radius: 8, y: 4)
                            .scaleEffect(dragOffsets[area.id] != nil ? 1.03 : 1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: CGFloat(room.rect.x) * unit + (dragOffsets[area.id]?.width ?? 0), y: CGFloat(room.rect.y) * unit + (dragOffsets[area.id]?.height ?? 0))
                        .zIndex(dragOffsets[area.id] != nil ? 2 : selectedID == area.id ? 1 : 0)
                        .gesture(moveGesture(area.id, unit: unit), including: onMove == nil ? .none : .all)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(area.name)、\(state.label)、\(area.items.count)箇所")
                        .accessibilityHint(onMove == nil ? "開くと清掃箇所を確認できます" : "部屋を選び、下の数値でも配置を変更できます")
                        .accessibilityAddTraits(selectedID == area.id ? .isSelected : [])
                        // 選んだ部屋：辺の入口ボタンと右下の大きさのつまみ
                        if editing && selectedID == area.id && dragOffsets[area.id] == nil {
                            doorButtons(room, unit: unit)
                            resizeHandle(area.id, rect: room.rect, unit: unit)
                        }
                    }
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: layout)
            .sensoryFeedback(.selection, trigger: snapTick)
            // 編集中は入口ボタン・つまみが端で切れないように、切り抜かない
            .clipShape(RoundedRectangle(cornerRadius: editing ? 0 : 6))
            .overlay { RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.6), lineWidth: 2) }
        }
        .aspectRatio(CGFloat(layout.width / layout.height), contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cleaning.floorPlan")
    }
}

extension CleaningFloorPlan {
    /// 動かす：目盛りにぴたっと吸い付きながら動く（1目盛りごとに軽い振動）
    fileprivate func moveGesture(_ id: String, unit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                onSelect(id)
                let snapped = CGSize(width: (v.translation.width / unit).rounded() * unit, height: (v.translation.height / unit).rounded() * unit)
                if dragOffsets[id] != snapped { snapTick += 1 }
                withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.86)) { dragOffsets[id] = snapped }
            }
            .onEnded { v in
                onMove?(id, Double((v.translation.width / unit).rounded()), Double((v.translation.height / unit).rounded()))
                dragOffsets[id] = nil
            }
    }

    /// 右下のつまみ：引っぱって幅と高さを目盛りで変える
    fileprivate func resizeHandle(_ id: String, rect: CleaningMapRect, unit: CGFloat) -> some View {
        let extra = resizeOffsets[id] ?? .zero
        return Circle().fill(Color.accentColor)
            .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
            .frame(width: 24, height: 24)
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .contentShape(Circle().inset(by: -10))
            .offset(x: CGFloat(rect.maxX) * unit + extra.width - 12, y: CGFloat(rect.maxY) * unit + extra.height - 12)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let w = max(1 - rect.width, (v.translation.width / unit).rounded())
                    let h = max(1 - rect.height, (v.translation.height / unit).rounded())
                    let snapped = CGSize(width: w * unit, height: h * unit)
                    if resizeOffsets[id] != snapped { snapTick += 1 }
                    withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.86)) { resizeOffsets[id] = snapped }
                }
                .onEnded { v in
                    let w = max(1 - rect.width, (v.translation.width / unit).rounded())
                    let h = max(1 - rect.height, (v.translation.height / unit).rounded())
                    onResize?(id, Double(w), Double(h))
                    resizeOffsets[id] = nil
                })
            .accessibilityLabel("大きさを変える")
            .zIndex(3)
    }

    /// 選んだ部屋の4つの辺の真ん中に、入口を決めるボタン（今の入口は塗り）
    fileprivate func doorButtons(_ room: CleaningRoomPlacement, unit: CGFloat) -> some View {
        let r = room.rect
        // 大きさを変えている最中も、枠と同じ寸法に入口ボタンを合わせる（つまみ・枠と同じ仮の大きさ）
        let extra = resizeOffsets[room.areaID] ?? .zero
        let ew = extra.width / unit, eh = extra.height / unit
        let pts: [(CleaningDoorEdge, CGFloat, CGFloat)] = [
            (.top, CGFloat(r.x + r.width / 2) + ew / 2, CGFloat(r.y)), (.bottom, CGFloat(r.x + r.width / 2) + ew / 2, CGFloat(r.maxY) + eh),
            (.leading, CGFloat(r.x), CGFloat(r.y + r.height / 2) + eh / 2), (.trailing, CGFloat(r.maxX) + ew, CGFloat(r.y + r.height / 2) + eh / 2),
        ]
        // 間取りの外周にある辺は、ボタンを内側へ寄せて欠けないように
        func inset(_ edge: CleaningDoorEdge) -> CGSize {
            switch edge {
            case .top: return r.y <= 0 ? CGSize(width: 0, height: 11) : .zero
            case .leading: return r.x <= 0 ? CGSize(width: 11, height: 0) : .zero
            case .bottom: return CGFloat(r.maxY) + eh >= CGFloat(layout.height) ? CGSize(width: 0, height: -11) : .zero
            case .trailing: return CGFloat(r.maxX) + ew >= CGFloat(layout.width) ? CGSize(width: -11, height: 0) : .zero
            }
        }
        return ForEach(pts, id: \.0) { edge, px, py in
            let on = room.door == edge
            Button { onDoor?(room.areaID, edge) } label: {
                Image(systemName: "door.left.hand.open").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(on ? Color.white : Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(on ? Color.accentColor : Color(.systemBackground)))
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.5))
                    .scaleEffect(on ? 1.15 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.5), value: on)
                    .contentShape(Circle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .popIn(delay: 0.02)
            .offset(x: px * unit - 11 + inset(edge).width, y: py * unit - 11 + inset(edge).height)
            .accessibilityLabel("入口を\(edge.label)に")
            .zIndex(3)
        }
    }
}

private struct RoomWall: Shape {
    var door: CleaningDoorEdge
    func path(in rect: CGRect) -> Path {
        var p = Path(); let gap = min(28, min(rect.width, rect.height) * 0.24)
        func edge(_ from: CGPoint, _ to: CGPoint, opening: Bool) {
            p.move(to: from)
            if opening {
                let horizontal = from.y == to.y
                let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                let sign: CGFloat = horizontal ? (to.x > from.x ? 1 : -1) : (to.y > from.y ? 1 : -1)
                let a = CGPoint(x: mid.x - (horizontal ? gap * sign / 2 : 0), y: mid.y - (horizontal ? 0 : gap * sign / 2))
                let b = CGPoint(x: mid.x + (horizontal ? gap * sign / 2 : 0), y: mid.y + (horizontal ? 0 : gap * sign / 2))
                p.addLine(to: a); p.move(to: b)
            }
            p.addLine(to: to)
        }
        edge(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), opening: door == .top)
        edge(CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), opening: door == .trailing)
        edge(CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY), opening: door == .bottom)
        edge(CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY), opening: door == .leading)
        return p
    }
}

struct CleaningMapSection: View {
    @Environment(AppModel.self) private var model
    var onSelect: (String) -> Void
    var body: some View {
        let book = model.cleaning, layout = book.effectiveLayout
        Section {
            HStack {
                Label("清掃が必要な部屋", systemImage: "sparkles")
                Spacer()
                Text("\(book.areasNeedingCleaning(now: model.now, time: model.time).count)か所").monospacedDigit().foregroundStyle(.orange)
            }
            CleaningFloorPlan(layout: layout, book: book, now: model.now, time: model.time, onSelect: onSelect)
                .padding(.vertical, 6)
            ForEach(book.areas.filter { area in !layout.rooms.contains { $0.areaID == area.id } }) { area in
                Button { onSelect(area.id) } label: {
                    HStack { Label(area.name, systemImage: area.symbol); Spacer(); Text("未配置").font(.caption).foregroundStyle(.secondary) }
                        .frame(minHeight: 44)
                }
            }
            HStack(spacing: 10) {
                Label("清掃済み", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if book.active != nil { Label("清掃中", systemImage: "play.circle.fill").foregroundStyle(.blue) }
                Label("一部・要清掃", systemImage: "circle.lefthalf.filled").foregroundStyle(.orange)
                Label("未記録", systemImage: "circle.dashed").foregroundStyle(.secondary)
            }.font(.caption2).lineLimit(1).accessibilityElement(children: .combine)
            NavigationLink { CleaningLayoutEditor() } label: { Label("間取りを編集", systemImage: "square.and.pencil") }
        } footer: {
            Text(layout.isSample ? "間取り例です。実際の部屋に合わせて配置と入口を編集してください。色と記号は登録済みの清掃記録に基づきます。" : "部屋を押すと清掃箇所を確認できます。同じ内容をリストからも操作できます。")
        }
    }
}

struct CleaningAreaSheet: View {
    var areaID: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmPartial = false
    @State private var feedback = 0
    private var area: CleaningArea? { model.cleaning.areas.first { $0.id == areaID } }

    var body: some View {
        NavigationStack {
            Form {
                if let area {
                    let session = model.cleaning.active
                    let isActive = session?.areaIds.contains(areaID) == true
                    let items = isActive ? session?.items(in: area) ?? [] : area.items
                    Section {
                        let state = model.cleaning.areaState(area, now: model.now, time: model.time)
                        Label(state.label, systemImage: cleaningSymbol(state)).foregroundStyle(cleaningColor(state))
                        if isActive, let active = session {
                            let result = CleaningSession.completion(items.map { active.results[$0.id] ?? .no })
                            ProgressView(value: Double(result.done), total: Double(max(1, result.total)))
                            Text("\(result.done) / \(result.total)箇所を清掃").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section("清掃箇所") {
                        ForEach(items) { item in
                            let status = session?.results[item.id] ?? .no
                            Button { set(item.id, status: status == .yes ? .no : .yes) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isActive && status == .yes ? "checkmark.circle.fill" : isActive && status == .skip ? "minus.circle" : "circle")
                                        .font(.title2).foregroundStyle(isActive && status == .yes ? Color.green : .secondary)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).foregroundStyle(.primary)
                                        Text(item.lastDone.map { "前回 \(model.time.dayLabel($0))" } ?? "未記録").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!isActive)
                            .accessibilityValue(isActive ? status.label : "まだ開始していません")
                            .contextMenu {
                                if isActive {
                                    Button("今回は対象外", systemImage: "minus.circle") { set(item.id, status: .skip) }
                                    Button("未完了に戻す", systemImage: "arrow.uturn.backward") { set(item.id, status: .no) }
                                }
                            }
                        }
                    }
                    Section {
                        if isActive {
                            Button("この部屋の清掃を記録", systemImage: "checkmark") {
                                let results = items.map { session?.results[$0.id] ?? .no }
                                if results.contains(.no) { confirmPartial = true } else { finish() }
                            }
                        } else {
                            Button("この部屋の清掃を始める", systemImage: "play.fill") { start() }.disabled(area.items.isEmpty)
                        }
                    } footer: { Text("完了した箇所だけを記録します。他の部屋の進行状況は変わりません。") }
                } else {
                    ContentUnavailableView("部屋が見つかりません", systemImage: "house")
                }
            }
            .navigationTitle(area?.name ?? "清掃箇所").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
            .confirmationDialog("未完了の箇所があります", isPresented: $confirmPartial, titleVisibility: .visible) {
                Button("完了した箇所だけ記録") { finish() }
                Button("清掃を続ける", role: .cancel) {}
            }
            .sensoryFeedback(.selection, trigger: feedback)
        }
    }
    @Environment(Router.self) private var router
    private func start() {
        if let session = model.cleaning.active {
            if model.addCleaningArea(areaID, to: session.id) { feedback += 1 }
        } else if model.startCleaning(areaIDs: [areaID], itemIDs: nil, linkedTaskID: router.cleaningTaskID) {
            router.cleaningTaskID = nil
            feedback += 1
        }
    }
    private func set(_ id: String, status: CleaningStatus) {
        guard let session = model.cleaning.active else { return }
        let before = session.results[id] ?? .no
        guard before != status else { return }
        if model.setCleaningStatus(status, itemID: id, sessionID: session.id, expected: before) { feedback += 1 }
    }
    private func finish() {
        if let session = model.cleaning.active, model.finishCleaning(sessionID: session.id, areaID: areaID) != nil {
            feedback += 1
            dismiss()
        }
    }
}

struct CleaningLayoutEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var layout = CleaningLayout.sample(for: [])
    @State private var selected: String?
    @State private var loaded = false
    @State private var originalLayout: CleaningLayout?
    /// 取り消し用（直前の形）
    @State private var history: [CleaningLayout] = []
    @State private var fine = false
    private var validation: String? { layout.validationMessage(areas: model.cleaning.areas) }

    /// 重なっている部屋
    private var conflicts: Set<String> {
        var out = Set<String>()
        for a in layout.rooms {
            if a.rect.overlaps(layout.corridor) { out.insert(a.areaID) }
            for b in layout.rooms where b.areaID != a.areaID && a.rect.overlaps(b.rect) { out.insert(a.areaID) }
        }
        return out
    }

    var body: some View {
        Form {
            Section {
                CleaningFloorPlan(layout: layout, book: model.cleaning, now: model.now, time: model.time, selectedID: selected,
                                  onSelect: { id in withAnimation(.snappy) { selected = id } }, onMove: move, onResize: resize, onDoor: setDoor, conflicts: conflicts)
                    .padding(.vertical, 8)
                VStack(alignment: .leading, spacing: 4) {
                    Label("部屋や廊下をドラッグで動かす", systemImage: "hand.draw")
                    Label("右下の青い丸を引っぱって大きさを変える", systemImage: "arrow.up.left.and.arrow.down.right")
                    Label("辺のドアのボタンで入口を決める", systemImage: "door.left.hand.open")
                }
                .font(.footnote).foregroundStyle(.secondary)
            } header: {
                HStack {
                    Text(selected == "corridor" ? "廊下を選択中" : selected.flatMap { id in model.cleaning.areas.first { $0.id == id }?.name }.map { "\($0)を選択中" } ?? "間取り")
                        .contentTransition(.interpolate)
                    Spacer()
                    Button { undo() } label: {
                        Label("取り消す", systemImage: "arrow.uturn.backward")
                            .symbolEffect(.bounce, value: history.count)
                    }
                        .font(.caption.weight(.semibold)).textCase(nil)
                        .disabled(history.isEmpty)
                }
            }
            if let validation { Section { Label(validation, systemImage: "exclamationmark.circle").foregroundStyle(.orange) } }
            let unplaced = model.cleaning.areas.filter { area in !layout.rooms.contains { $0.areaID == area.id } }
            if !unplaced.isEmpty {
                Section {
                    ForEach(unplaced) { area in
                        Button("\(area.name)を配置", systemImage: "plus") {
                            push()
                            withAnimation(.snappy) {
                                layout.rooms.append(.init(areaID: area.id, rect: .init(x: 0, y: 0, width: 4, height: 4), door: .trailing)); selected = area.id
                            }
                        }
                    }
                } header: { Text("未配置の部屋") } footer: { Text("空いている場所へドラッグし、入口を廊下につないでください。") }
            }
            // 数値での細かい調整（ふだんは閉じておく）
            Section {
                DisclosureGroup("数値で細かく調整", isExpanded: $fine) {
                    // 何の値か・単位（マス目の数）を、地図が画面の外でも分かるように
                    Text("間取り全体（単位：マス）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Stepper("横 \(Int(layout.width))マス", value: tracked($layout.width), in: 4...40, step: 1)
                    Stepper("縦 \(Int(layout.height))マス", value: tracked($layout.height), in: 4...80, step: 1)
                    Picker("調整する場所", selection: $selected) {
                        Text("選ばない").tag(String?.none)
                        Text("廊下").tag(Optional("corridor"))
                        ForEach(model.cleaning.areas.filter { area in layout.rooms.contains { $0.areaID == area.id } }) { area in
                            Text(area.name).tag(Optional(area.id))
                        }
                    }
                    if let selected {
                        Text("\(selected == "corridor" ? "廊下" : model.cleaning.areas.first { $0.id == selected }?.name ?? "部屋")の位置と大きさ（単位：マス）")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    } else {
                        Text("部屋を選ぶと、その部屋の位置と大きさを調整できます").font(.caption).foregroundStyle(.secondary)
                    }
                    if selected == "corridor" { rectangleFields($layout.corridor) }
                    ForEach($layout.rooms) { $room in
                        if room.areaID == selected { rectangleFields($room.rect) }
                    }
                }
            }
            Section {
                NavigationLink { CleaningAreasEditor() } label: { Label("部屋名と清掃箇所を編集", systemImage: "list.bullet") }
                Button("間取り例から配置し直す") { push(); withAnimation(.snappy) { layout = .sample(for: model.cleaning.areas) } }
            } footer: { Text("配置や部屋名を変えても、清掃の履歴は残ります。保存するまでは元の間取りは変わりません。") }
        }
        .navigationTitle("間取りを編集").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard validation == nil else { return }
                    var book = model.cleaning
                    guard book.layout == originalLayout else {
                        model.errorMessage = "間取りが変更されています。開き直してから保存してください"
                        return
                    }
                    layout.isSample = false
                    book.layout = layout
                    if model.saveCleaning(book, message: "間取りを保存しました") { dismiss() }
                }.disabled(validation != nil)
            }
        }
        .onAppear {
            if !loaded {
                originalLayout = model.cleaning.layout
                layout = model.cleaning.effectiveLayout
                selected = layout.rooms.first?.areaID
                loaded = true
            }
        }
        .onChange(of: model.cleaning.areas.map(\.id)) { _, _ in layout = layout.reconciled(with: model.cleaning.areas) }
        .sensoryFeedback(.impact(weight: .light), trigger: history.count)
    }
    @ViewBuilder private func rectangleFields(_ rect: Binding<CleaningMapRect>) -> some View {
        Stepper("左から \(Int(rect.wrappedValue.x))マス", value: tracked(rect.x), in: 0...40, step: 1)
        Stepper("上から \(Int(rect.wrappedValue.y))マス", value: tracked(rect.y), in: 0...80, step: 1)
        Stepper("幅 \(Int(rect.wrappedValue.width))マス", value: tracked(rect.width), in: 1...40, step: 1)
        Stepper("高さ \(Int(rect.wrappedValue.height))マス", value: tracked(rect.height), in: 1...80, step: 1)
    }
    private func tracked(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { value.wrappedValue }, set: { updated in
            guard updated != value.wrappedValue else { return }
            push()
            value.wrappedValue = updated
        })
    }
    private func push() { history.append(layout); if history.count > 30 { history.removeFirst() } }
    private func undo() { guard let last = history.popLast() else { return }; withAnimation(.snappy) { layout = last } }
    private func move(_ id: String, _ dx: Double, _ dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        push()
        if id == "corridor" {
            layout.corridor.x = max(0, min(layout.width - layout.corridor.width, layout.corridor.x + dx))
            layout.corridor.y = max(0, min(layout.height - layout.corridor.height, layout.corridor.y + dy))
            return
        }
        guard let index = layout.rooms.firstIndex(where: { $0.areaID == id }) else { return }
        selected = id
        layout.rooms[index].rect.x = max(0, min(layout.width - layout.rooms[index].rect.width, layout.rooms[index].rect.x + dx))
        layout.rooms[index].rect.y = max(0, min(layout.height - layout.rooms[index].rect.height, layout.rooms[index].rect.y + dy))
    }
    private func resize(_ id: String, _ dw: Double, _ dh: Double) {
        guard dw != 0 || dh != 0 else { return }
        push()
        if id == "corridor" {
            layout.corridor.width = max(1, min(layout.width - layout.corridor.x, layout.corridor.width + dw))
            layout.corridor.height = max(1, min(layout.height - layout.corridor.y, layout.corridor.height + dh))
            return
        }
        guard let i = layout.rooms.firstIndex(where: { $0.areaID == id }) else { return }
        layout.rooms[i].rect.width = max(1, min(layout.width - layout.rooms[i].rect.x, layout.rooms[i].rect.width + dw))
        layout.rooms[i].rect.height = max(1, min(layout.height - layout.rooms[i].rect.y, layout.rooms[i].rect.height + dh))
    }
    private func setDoor(_ id: String, _ edge: CleaningDoorEdge) {
        guard let i = layout.rooms.firstIndex(where: { $0.areaID == id }), layout.rooms[i].door != edge else { return }
        push()
        withAnimation(.snappy) { layout.rooms[i].door = edge }
    }
}
