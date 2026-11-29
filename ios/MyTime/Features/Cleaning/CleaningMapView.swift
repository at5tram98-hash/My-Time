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
    @State private var dragOffsets: [String: CGSize] = [:]

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / CGFloat(layout.width)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(.secondarySystemGroupedBackground))
                let hall = layout.corridor
                Rectangle().fill(Color.secondary.opacity(0.08))
                    .frame(width: CGFloat(hall.width) * unit, height: CGFloat(hall.height) * unit)
                    .offset(x: CGFloat(hall.x) * unit, y: CGFloat(hall.y) * unit)
                Text("廊下").font(.caption2).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(hall.height > hall.width ? -90 : 0))
                    .position(x: CGFloat(hall.x + hall.width / 2) * unit, y: CGFloat(hall.y + hall.height / 2) * unit)
                    .accessibilityHidden(true)
                ForEach(layout.rooms) { room in
                    if let area = book.areas.first(where: { $0.id == room.areaID }) {
                        let state = book.areaState(area, now: now, time: time)
                        Button { onSelect(area.id) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 3) {
                                    Text(area.name).font(.caption.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                    Image(systemName: cleaningSymbol(state)).font(.caption2).foregroundStyle(cleaningColor(state))
                                }
                                Text(state.label).font(.caption2).foregroundStyle(cleaningColor(state)).lineLimit(2)
                                Spacer(minLength: 0)
                                Image(systemName: area.symbol).font(.title2).foregroundStyle(.secondary.opacity(0.35)).frame(maxWidth: .infinity)
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(width: CGFloat(room.rect.width) * unit, height: CGFloat(room.rect.height) * unit)
                            .background(cleaningColor(state).opacity(0.09))
                            .overlay { RoomWall(door: room.door).stroke(selectedID == area.id ? Color.accentColor : Color.secondary.opacity(0.7), lineWidth: selectedID == area.id ? 2.8 : 1.7) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: CGFloat(room.rect.x) * unit + (dragOffsets[area.id]?.width ?? 0), y: CGFloat(room.rect.y) * unit + (dragOffsets[area.id]?.height ?? 0))
                        .gesture(DragGesture(minimumDistance: 8).onChanged { value in
                            guard onMove != nil else { return }; dragOffsets[area.id] = value.translation
                        }.onEnded { value in
                            onMove?(area.id, Double((value.translation.width / unit).rounded()), Double((value.translation.height / unit).rounded()))
                            dragOffsets[area.id] = nil
                        }, including: onMove == nil ? .none : .all)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(area.name)、\(state.label)、\(area.items.count)箇所")
                        .accessibilityHint(onMove == nil ? "開くと清掃箇所を確認できます" : "部屋を選び、下の数値でも配置を変更できます")
                        .accessibilityAddTraits(selectedID == area.id ? .isSelected : [])
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.6), lineWidth: 2) }
        }
        .aspectRatio(CGFloat(layout.width / layout.height), contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cleaning.floorPlan")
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
            HStack(spacing: 14) {
                Label("清掃済み", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("一部・要清掃", systemImage: "circle.lefthalf.filled").foregroundStyle(.orange)
                Label("未記録", systemImage: "circle.dashed").foregroundStyle(.secondary)
            }.font(.caption2).accessibilityElement(children: .combine)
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
    private var isActive: Bool { model.cleaning.active?.areaIds.contains(areaID) == true }

    var body: some View {
        NavigationStack {
            Form {
                if let area {
                    Section {
                        let state = model.cleaning.areaState(area, now: model.now, time: model.time)
                        Label(state.label, systemImage: cleaningSymbol(state)).foregroundStyle(cleaningColor(state))
                        if isActive, let active = model.cleaning.active {
                            let result = CleaningSession.completion(area.items.map { active.results[$0.id] ?? .no })
                            ProgressView(value: Double(result.done), total: Double(max(1, result.total)))
                            Text("\(result.done) / \(result.total)箇所を清掃").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section("清掃箇所") {
                        ForEach(area.items) { item in
                            let status = model.cleaning.active?.results[item.id] ?? .no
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
                                let results = area.items.map { model.cleaning.active?.results[$0.id] ?? .no }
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
    private func start() {
        var book = model.cleaning
        if book.active == nil { book.active = CleaningSession(startedAt: model.now, areaIds: [areaID]) }
        else if book.active?.areaIds.contains(areaID) != true { book.active?.areaIds.append(areaID) }
        if model.saveCleaning(book) { feedback += 1 }
    }
    private func set(_ id: String, status: CleaningStatus) {
        guard isActive else { return }
        var book = model.cleaning; book.active?.results[id] = status
        if model.saveCleaning(book) { feedback += 1 }
    }
    private func finish() {
        var book = model.cleaning
        guard book.finishArea(areaID, at: model.now) != nil else { return }
        if model.saveCleaning(book, message: "清掃を記録しました") { feedback += 1; dismiss() }
    }
}

struct CleaningLayoutEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var layout = CleaningLayout.sample(for: [])
    @State private var selected: String?
    @State private var loaded = false
    private var validation: String? { layout.validationMessage(areas: model.cleaning.areas) }

    var body: some View {
        Form {
            Section {
                CleaningFloorPlan(layout: layout, book: model.cleaning, now: model.now, time: model.time, selectedID: selected, onSelect: { selected = $0 }, onMove: move)
                    .padding(.vertical, 8)
                Text("部屋を選択してサイズや入口を変更します。部屋はドラッグでも移動できます。").font(.footnote).foregroundStyle(.secondary)
            }
            Section("間取りの大きさ") {
                Stepper("横 \(Int(layout.width))", value: $layout.width, in: 4...40, step: 1)
                Stepper("縦 \(Int(layout.height))", value: $layout.height, in: 4...80, step: 1)
            }
            Section("廊下") {
                rectangleFields($layout.corridor)
            }
            ForEach($layout.rooms) { $room in
                if room.areaID == selected {
                    Section(model.cleaning.areas.first { $0.id == room.areaID }?.name ?? "部屋") {
                        rectangleFields($room.rect)
                        Picker("入口", selection: $room.door) { ForEach(CleaningDoorEdge.allCases, id: \.self) { Text($0.label).tag($0) } }
                        Text("入口のある辺を廊下につなげてください。値は間取り上の目盛りです。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let unplaced = model.cleaning.areas.filter { area in !layout.rooms.contains { $0.areaID == area.id } }
            if !unplaced.isEmpty {
                Section {
                    ForEach(unplaced) { area in
                        Button("\(area.name)を配置", systemImage: "plus") {
                            layout.rooms.append(.init(areaID: area.id, rect: .init(x: 0, y: 0, width: 4, height: 4), door: .trailing)); selected = area.id
                        }
                    }
                } header: {
                    Text("未配置の部屋")
                } footer: {
                    Text("空いている場所へ移動し、入口を廊下につないでください。既存の部屋は自動で変更しません。")
                }
            }
            if let validation { Section { Label(validation, systemImage: "exclamationmark.circle").foregroundStyle(.orange) } }
            Section {
                NavigationLink { CleaningAreasEditor() } label: { Label("部屋名と清掃箇所を編集", systemImage: "list.bullet") }
                Button("間取り例から配置し直す") { layout = .sample(for: model.cleaning.areas) }
            } footer: { Text("配置や部屋名を変えても、清掃の履歴は残ります。保存するまでは元の間取りは変わりません。") }
        }
        .navigationTitle("間取りを編集").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard validation == nil else { return }
                    var book = model.cleaning; layout.isSample = false; book.layout = layout
                    if model.saveCleaning(book, message: "間取りを保存しました") { dismiss() }
                }.disabled(validation != nil)
            }
        }
        .onAppear { if !loaded { layout = model.cleaning.effectiveLayout; selected = layout.rooms.first?.areaID; loaded = true } }
        .onChange(of: model.cleaning.areas.map(\.id)) { _, _ in layout = layout.reconciled(with: model.cleaning.areas) }
    }
    @ViewBuilder private func rectangleFields(_ rect: Binding<CleaningMapRect>) -> some View {
        Stepper("左から \(Int(rect.wrappedValue.x))", value: rect.x, in: 0...40, step: 1)
        Stepper("上から \(Int(rect.wrappedValue.y))", value: rect.y, in: 0...80, step: 1)
        Stepper("幅 \(Int(rect.wrappedValue.width))", value: rect.width, in: 1...40, step: 1)
        Stepper("高さ \(Int(rect.wrappedValue.height))", value: rect.height, in: 1...80, step: 1)
    }
    private func move(_ id: String, _ dx: Double, _ dy: Double) {
        guard let index = layout.rooms.firstIndex(where: { $0.areaID == id }) else { return }
        selected = id
        layout.rooms[index].rect.x = max(0, min(layout.width - layout.rooms[index].rect.width, layout.rooms[index].rect.x + dx))
        layout.rooms[index].rect.y = max(0, min(layout.height - layout.rooms[index].rect.height, layout.rooms[index].rect.y + dy))
    }
}
