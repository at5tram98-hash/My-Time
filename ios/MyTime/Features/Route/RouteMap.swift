import SwiftUI
import MapKit
import MyTimeCore

/// 乗る所・降りる所の位置。名前から Apple マップで探し、離れすぎた物や別の名前の物は使わない
@MainActor
enum RoutePins {
    private static var cache: [String: CLLocationCoordinate2D] = [:]
    private static var missing: [String: Date] = [:]

    static func place(named name: String) -> PlaceValue {
        if name == "自宅" || name == "家", let h = AppleMaps.home { return h }
        if let s = AppleMaps.school, s.name == name { return s }
        return FavoritePlaces.decode(UserDefaults.standard.string(forKey: FavoritePlaces.key) ?? "[]").first { $0.name == name }?.place ?? PlaceValue(name: name)
    }

    /// 経路の点（順番どおり。見つからない点は nil）
    static func find(_ route: SubRoute) async -> [CLLocationCoordinate2D?] {
        guard let first = route.legs.first else { return [] }
        // 飛行機・新幹線では遠くへ行くので、離れていても使う
        let far = route.legs.contains { $0.mode == .plane || $0.mode == .ship || ($0.line ?? "").contains("新幹線") }
        var stops: [(name: String, mode: RouteLeg.Mode?)] = [(first.from, first.mode.isRide ? first.mode : nil)]
        for (i, l) in route.legs.enumerated() {
            let next = i + 1 < route.legs.count ? route.legs[i + 1] : nil
            stops.append((l.to, l.mode.isRide ? l.mode : next.flatMap { $0.mode.isRide ? $0.mode : nil }))
        }
        var out: [CLLocationCoordinate2D?] = []
        for s in stops {
            if Task.isCancelled { return out }
            out.append(await look(s.name, s.mode, near: out.compactMap(\.self).last, far: far))
        }
        return out
    }

    private static func look(_ name: String, _ mode: RouteLeg.Mode?, near: CLLocationCoordinate2D?, far: Bool) async -> CLLocationCoordinate2D? {
        guard !name.isEmpty else { return nil }
        let home = place(named: name)
        if let lat = home.lat, let lng = home.lng { return CLLocationCoordinate2D(latitude: lat, longitude: lng) }
        let key = "\(name)|\(mode?.rawValue ?? "")|\(home.address)"
        if let c = cache[key] { return c }
        if let at = missing[key], Date().timeIntervalSince(at) < 600 { return nil }
        let anchor = near ?? AppleMaps.school.flatMap { s in s.lat.flatMap { a in s.lng.map { CLLocationCoordinate2D(latitude: a, longitude: $0) } } }
        var hit: CLLocationCoordinate2D?
        if let mode {
            let rail = mode == .train || mode == .subway
            let r = MKLocalSearch.Request()
            r.naturalLanguageQuery = rail && !name.hasSuffix("駅") ? name + "駅" : name
            r.resultTypes = .pointOfInterest
            r.pointOfInterestFilter = MKPointOfInterestFilter(including: mode == .plane ? [.airport] : [.publicTransport])
            if let anchor, !far { r.region = MKCoordinateRegion(center: anchor, latitudinalMeters: 50_000, longitudinalMeters: 50_000) }
            let stem = name.hasSuffix("駅") ? String(name.dropLast()) : name
            let items = (try? await MKLocalSearch(request: r).start().mapItems) ?? []
            hit = items.first { ($0.name ?? "").contains(stem) }?.placemark.coordinate
        } else {
            hit = await AppleMaps.mapItem(home)?.placemark.coordinate
        }
        if let h = hit, let anchor, !far, CLLocation(latitude: h.latitude, longitude: h.longitude).distance(from: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)) > 60_000 { hit = nil }
        if let hit { cache[key] = hit } else if !Task.isCancelled { missing[key] = Date() }
        return hit
    }
}

/// 経路の地図。乗る所と降りる所を、路線の色の線でつなぐ（道や線路そのものの形ではない）。
/// 位置が分からないときは、空の地図を出さずに何も出さない
struct RouteMap: View {
    var route: SubRoute
    @State private var points: [CLLocationCoordinate2D?] = []
    @State private var loading = true

    private struct Line: Identifiable { var id: String; var a: CLLocationCoordinate2D; var b: CLLocationCoordinate2D; var leg: RouteLeg }
    private var lines: [Line] {
        guard points.count == route.legs.count + 1 else { return [] }
        return route.legs.enumerated().compactMap { i, l in
            guard let a = points[i], let b = points[i + 1] else { return nil }
            return Line(id: l.id, a: a, b: b, leg: l)
        }
    }

    var body: some View {
        let lines = lines
        Group {
            if loading {
                SkeletonBlock(cornerRadius: 18).frame(height: 190)
            } else if !lines.isEmpty {
                Map(initialPosition: .rect(rect(lines)), interactionModes: []) {
                    ForEach(lines) { l in
                        if l.leg.mode == .walk {
                            MapPolyline(coordinates: [l.a, l.b]).stroke(Color.gray, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.01, 9]))
                        } else {
                            MapPolyline(coordinates: [l.a, l.b]).stroke(l.leg.paint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        }
                    }
                    ForEach(lines.filter(\.leg.mode.isRide)) { l in
                        Annotation(l.leg.from, coordinate: l.a) { RouteBadge(leg: l.leg).shadow(color: .black.opacity(0.2), radius: 2, y: 1) }
                    }
                    if let end = points.last.flatMap(\.self) { Marker(route.to, coordinate: end).tint(.red) }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
            }
        }
        .task(id: route) {
            let found = await RoutePins.find(route)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { points = found; loading = false }
        }
    }

    private func rect(_ lines: [Line]) -> MKMapRect {
        let r = lines.flatMap { [$0.a, $0.b] }.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        let pad = max(r.width, r.height, 3000) * 0.22
        return r.insetBy(dx: -pad, dy: -pad)
    }
}
