import Foundation

public struct CleaningMapRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public func overlaps(_ other: Self) -> Bool {
        min(maxX, other.maxX) - max(x, other.x) > 0.001 && min(maxY, other.maxY) - max(y, other.y) > 0.001
    }
    public func fits(width: Double, height: Double) -> Bool {
        [x, y, self.width, self.height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 && self.width >= 1 && self.height >= 1 && maxX <= width && maxY <= height
    }
}

public enum CleaningDoorEdge: String, Codable, CaseIterable, Sendable {
    case top, bottom, leading, trailing
    public var label: String { switch self { case .top: return "上"; case .bottom: return "下"; case .leading: return "左"; case .trailing: return "右" } }
}

public struct CleaningRoomPlacement: Codable, Hashable, Sendable, Identifiable {
    public var areaID: String
    public var rect: CleaningMapRect
    public var door: CleaningDoorEdge
    public var id: String { areaID }
    public init(areaID: String, rect: CleaningMapRect, door: CleaningDoorEdge) { self.areaID = areaID; self.rect = rect; self.door = door }
    public func connects(to corridor: CleaningMapRect) -> Bool {
        let midX = rect.x + rect.width / 2, midY = rect.y + rect.height / 2
        switch door {
        case .top: return abs(rect.y - corridor.maxY) < 0.001 && midX - 0.4 >= corridor.x && midX + 0.4 <= corridor.maxX
        case .bottom: return abs(rect.maxY - corridor.y) < 0.001 && midX - 0.4 >= corridor.x && midX + 0.4 <= corridor.maxX
        case .leading: return abs(rect.x - corridor.maxX) < 0.001 && midY - 0.4 >= corridor.y && midY + 0.4 <= corridor.maxY
        case .trailing: return abs(rect.maxX - corridor.x) < 0.001 && midY - 0.4 >= corridor.y && midY + 0.4 <= corridor.maxY
        }
    }
}

public struct CleaningLayout: Codable, Hashable, Sendable {
    public var width: Double
    public var height: Double
    public var corridor: CleaningMapRect
    public var rooms: [CleaningRoomPlacement]
    public var isSample: Bool
    public init(width: Double, height: Double, corridor: CleaningMapRect, rooms: [CleaningRoomPlacement], isSample: Bool = false) {
        self.width = width; self.height = height; self.corridor = corridor; self.rooms = rooms; self.isSample = isSample
    }
    /// An explicitly labelled example, not an inference about the user's home.
    public static func sample(for areas: [CleaningArea]) -> Self {
        let rowHeight: Double = areas.count > 26 ? 4 : 6
        let rows = min(Int(80 / rowHeight), max(2, (areas.count + 1) / 2))
        let height = Double(rows) * rowHeight
        let rooms = areas.prefix(rows * 2).enumerated().map { i, area in
            CleaningRoomPlacement(areaID: area.id, rect: .init(x: i % 2 == 0 ? 0 : 8, y: Double(i / 2) * rowHeight, width: 6, height: rowHeight), door: i % 2 == 0 ? .trailing : .leading)
        }
        return .init(width: 14, height: height, corridor: .init(x: 6, y: 0, width: 2, height: height), rooms: rooms, isSample: true)
    }
    /// Removing a room never removes cleaning history. New areas are visibly added beside the corridor.
    public func reconciled(with areas: [CleaningArea]) -> Self {
        var result = self
        let ids = Set(areas.map(\.id)); result.rooms.removeAll { !ids.contains($0.areaID) }
        for area in areas where !result.rooms.contains(where: { $0.areaID == area.id }) {
            if let room = result.freePlacement(areaID: area.id) { result.rooms.append(room); continue }
            // Expand an unobstructed corridor end. Existing room geometry is never overwritten.
            var expanded = result
            expanded.height = max(expanded.height, expanded.corridor.maxY + 4)
            expanded.corridor.height += 4
            if expanded.height <= 80, !expanded.rooms.contains(where: { $0.rect.overlaps(expanded.corridor) }),
               let room = expanded.freePlacement(areaID: area.id) { expanded.rooms.append(room); result = expanded; continue }
            expanded = result
            expanded.width = max(expanded.width, expanded.corridor.maxX + 4)
            expanded.corridor.width += 4
            if expanded.width <= 40, !expanded.rooms.contains(where: { $0.rect.overlaps(expanded.corridor) }),
               let room = expanded.freePlacement(areaID: area.id) { expanded.rooms.append(room); result = expanded }
            // A fully enclosed corridor needs a manual edit. The room remains available in
            // the accessible list and is labelled unplaced rather than drawn through walls.
        }
        return result
    }
    private func freePlacement(areaID: String) -> CleaningRoomPlacement? {
        guard hasValidBounds else { return nil }
        var candidates: [CleaningRoomPlacement] = []
        let h = min(4, corridor.height), w = min(4, corridor.width)
        for y in stride(from: corridor.y, through: max(corridor.y, corridor.maxY - h), by: 1) {
            let leftWidth = min(6, corridor.x), rightWidth = min(6, width - corridor.maxX)
            if leftWidth >= 1 { candidates.append(.init(areaID: areaID, rect: .init(x: corridor.x - leftWidth, y: y, width: leftWidth, height: h), door: .trailing)) }
            if rightWidth >= 1 { candidates.append(.init(areaID: areaID, rect: .init(x: corridor.maxX, y: y, width: rightWidth, height: h), door: .leading)) }
        }
        for x in stride(from: corridor.x, through: max(corridor.x, corridor.maxX - w), by: 1) {
            let topHeight = min(6, corridor.y), bottomHeight = min(6, height - corridor.maxY)
            if topHeight >= 1 { candidates.append(.init(areaID: areaID, rect: .init(x: x, y: corridor.y - topHeight, width: w, height: topHeight), door: .bottom)) }
            if bottomHeight >= 1 { candidates.append(.init(areaID: areaID, rect: .init(x: x, y: corridor.maxY, width: w, height: bottomHeight), door: .top)) }
        }
        return candidates.first { candidate in
            candidate.rect.fits(width: width, height: height) && candidate.connects(to: corridor) &&
            !candidate.rect.overlaps(corridor) && !rooms.contains { candidate.rect.overlaps($0.rect) }
        }
    }
    public func validationMessage(areas: [CleaningArea]) -> String? {
        guard hasValidDimensions else { return "間取りの大きさを確認してください" }
        guard corridor.fits(width: width, height: height) else { return "廊下が間取りの範囲からはみ出しています" }
        let ids = Set(areas.map(\.id))
        guard Set(rooms.map(\.areaID)) == ids, rooms.count == ids.count else { return "各部屋を1か所ずつ配置してください" }
        for (index, room) in rooms.enumerated() {
            let name = areas.first { $0.id == room.areaID }?.name ?? "部屋"
            guard room.rect.fits(width: width, height: height) else { return "\(name)が間取りの範囲からはみ出しています" }
            guard !room.rect.overlaps(corridor) else { return "\(name)と廊下が重なっています" }
            guard room.connects(to: corridor) else { return "\(name)の入口を廊下につなげてください" }
            guard !rooms.dropFirst(index + 1).contains(where: { room.rect.overlaps($0.rect) }) else { return "部屋どうしが重なっています" }
        }
        return nil
    }

    private var hasValidDimensions: Bool {
        width.isFinite && height.isFinite && (4...40).contains(width) && (4...80).contains(height)
    }

    var hasValidBounds: Bool { hasValidDimensions && corridor.fits(width: width, height: height) }

    var canDraw: Bool {
        hasValidBounds && rooms.allSatisfy { $0.rect.fits(width: width, height: height) }
    }
}

public enum CleaningAreaState: String, Sendable {
    case unrecorded, due, partial, inProgress, complete
    public var label: String {
        switch self { case .unrecorded: return "未記録"; case .due: return "清掃のタイミング"; case .partial: return "一部完了"; case .inProgress: return "清掃中"; case .complete: return "清掃済み" }
    }
}

extension CleaningBook {
    public var effectiveLayout: CleaningLayout {
        let drawable = layout.flatMap { $0.canDraw ? $0 : nil }
        return (drawable ?? .sample(for: areas)).reconciled(with: areas)
    }
    /// Apply an editor draft to current data. New cleaning records made while the editor
    /// was open are retained unless the user explicitly cleared the displayed date.
    public mutating func updateAreas(_ edited: [CleaningArea], basedOn original: [CleaningArea]) throws {
        let itemIDs = edited.flatMap { $0.items.map(\.id) }
        guard Set(edited.map(\.id)).count == edited.count, Set(itemIDs).count == itemIDs.count else { throw RepositoryError("同じ清掃箇所が複数あります") }
        guard edited.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.items.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }) else { throw RepositoryError("部屋と清掃箇所の名前を入力してください") }
        if let active {
            let keptAreas = Set(edited.map(\.id)), keptItems = Set(itemIDs)
            let activeAreas = areas.filter { active.areaIds.contains($0.id) }
            guard activeAreas.allSatisfy({ keptAreas.contains($0.id) && active.items(in: $0).allSatisfy { keptItems.contains($0.id) } }) else {
                throw RepositoryError("清掃中の場所や箇所は、記録を終えてから削除できます")
            }
        }
        let currentItems = Dictionary(areas.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let originalItems = Dictionary(original.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next = edited
        for ai in next.indices {
            for ii in next[ai].items.indices {
                let item = next[ai].items[ii]
                if let before = originalItems[item.id], let current = currentItems[item.id], item.lastDone == before.lastDone {
                    next[ai].items[ii].lastDone = current.lastDone
                }
            }
        }
        areas = next
        if let layout { self.layout = layout.reconciled(with: areas) }
    }
    public func areaState(_ area: CleaningArea, now: EpochMs, time: DomainTime = .current) -> CleaningAreaState {
        guard !area.items.isEmpty else { return .unrecorded }
        if let active, active.areaIds.contains(area.id) {
            let statuses = active.items(in: area).map { active.results[$0.id] ?? .no }
            let completion = CleaningSession.completion(statuses)
            return completion.done > 0 && completion.done < completion.total ? .partial : .inProgress
        }
        let fresh = area.items.filter { item in
            guard item.lastDone != nil else { return false }
            return item.nextDue(time: time).map { $0 > time.startOfDay(now) } ?? true
        }.count
        if fresh == area.items.count { return .complete }
        if fresh > 0 { return .partial }
        return area.items.allSatisfy { $0.lastDone == nil } ? .unrecorded : .due
    }
    public func areasNeedingCleaning(now: EpochMs, time: DomainTime = .current) -> [CleaningArea] {
        areas.filter { area in
            guard !area.items.isEmpty else { return false }
            return area.items.contains { $0.lastDone == nil || ($0.nextDue(time: time).map { $0 <= time.startOfDay(now) } ?? false) }
        }
    }
    /// Home's quick action joins an active session when the item is in scope.
    /// Otherwise it records a one-item completed session and leaves active work intact.
    public mutating func markCleaned(areaID: String, itemID: String, at now: EpochMs) throws {
        guard let area = areas.first(where: { $0.id == areaID && $0.items.contains { $0.id == itemID } }) else {
            throw RepositoryError("清掃箇所が見つかりません")
        }
        if let active, active.items(in: area).contains(where: { $0.id == itemID }) {
            self.active?.results[itemID] = .yes
            return
        }
        let ongoing = active
        active = CleaningSession(startedAt: now, areaIds: [areaID], results: [itemID: .yes], selectedItemIDs: [itemID])
        _ = finish(at: now)
        active = ongoing
    }

    /// Commit one room without completing other rooms in the active session.
    @discardableResult
    public mutating func finishArea(_ areaID: String, at now: EpochMs) -> CleaningSession? {
        guard var session = active, session.areaIds.contains(areaID), let area = areas.first(where: { $0.id == areaID }) else { return nil }
        let ids = Set(session.items(in: area).map(\.id))
        guard !ids.isEmpty else { return nil }
        let baseID = "\(session.id)/\(areaID)"
        var recordID = baseID, sequence = 1
        while history.contains(where: { $0.id == recordID }) { sequence += 1; recordID = "\(baseID)/\(sequence)" }
        let roomSession = CleaningSession(id: recordID, startedAt: session.startedAt, areaIds: [areaID],
                                          results: session.results.filter { ids.contains($0.key) },
                                          names: session.names.filter { ids.contains($0.key) }, selectedItemIDs: session.selectedItemIDs.map { _ in ids })
        var part = CleaningBook(areas: areas, history: history, active: roomSession, layout: layout)
        guard let saved = part.finish(at: max(session.startedAt, now)) else { return nil }
        areas = part.areas; history = part.history
        session.areaIds.removeAll { $0 == areaID }
        session.selectedItemIDs?.subtract(ids)
        let remaining = Set(session.statuses(in: areas).map(\.item.id))
        session.results = session.results.filter { remaining.contains($0.key) }
        session.names = session.names.filter { remaining.contains($0.key) }
        active = session.areaIds.isEmpty ? nil : session
        return saved
    }
}
