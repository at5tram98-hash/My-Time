import SwiftUI
import MapKit
import MyTimeCore

/// 出発地 →（移動手段と所要時間）→ 到着 →（余裕）→ 開始 を、1本の線で見せる。
/// 前の予定から向かうときは、出発地の下に前の予定の終わりを添える
struct TravelFlowDiagram: View {
    var leave: DepartureLeave
    var start: EpochMs
    var symbol: String
    @Environment(AppModel.self) private var model

    /// 開始までの余裕（線の右側に点線で出す）
    private var spare: Int { leave.late > 0 ? 0 : Int(max(0, start - leave.arriveAt) / MINUTE) }
    private var tint: Color { leave.late > 0 && !leave.estimated ? .red : .orange }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                node(leave.chained ? "mappin" : leave.from == Departure.settings.home ? "house.fill" : "mappin", .blue)
                ZStack {
                    Capsule().fill(tint).frame(height: 4)
                    HStack(spacing: 5) {
                        Image(systemName: symbol)
                        Text((leave.estimated ? "約" : "") + durationLabel(max(1, leave.minutes - leave.buffer))).monospacedDigit().contentTransition(.numericText())
                    }
                    .font(.subheadline.weight(.bold)).foregroundStyle(tint)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
                node("flag.checkered", tint)
                if spare > 0 {
                    ZStack {
                        DashLine().stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 7])).frame(height: 4)
                        Text("余裕\(durationLabel(spare))").font(.caption.weight(.bold)).foregroundStyle(.green).monospacedDigit()
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 5)
                            .background(Color(.secondarySystemGroupedBackground))
                    }
                    .frame(width: 84)
                    Circle().fill(Color.green).frame(width: 12, height: 12)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                label(leave.from, sub: previous, alignment: .leading)
                Spacer(minLength: 8)
                label(leave.to, sub: leave.late > 0 && !leave.estimated ? "\(model.hm(start + EpochMs(leave.late) * MINUTE))着・\(model.hm(start))開始" : "\(model.hm(start))開始", alignment: .trailing)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var previous: String? {
        guard leave.chained, let end = leave.previousEnd else { return nil }
        return "\(model.hm(end))まで" + (leave.wait >= 5 ? "・空き\(durationLabel(leave.wait))" : "")
    }

    private func node(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Circle().fill(tint.gradient))
    }

    private func label(_ name: String, sub: String?, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(2)
                .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
            if let sub { Text(sub).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
                .multilineTextAlignment(alignment == .leading ? .leading : .trailing) }
        }
    }
}

private struct DashLine: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
}

/// 出発地から行き先までの地図と経路（Apple マップ）。調べた時間は、押したときだけ移動時間に使う。
/// 電波が無い・経路が見つからないときは、今の移動時間のままにする
struct TravelRouteCard: View {
    var occurrence: EventOccurrence
    var leave: DepartureLeave
    @Environment(AppModel.self) private var model
    @State private var mode = AppleMaps.preferredMode
    @State private var look: AppleMaps.RouteLook?
    @State private var phase: Phase = .loading
    /// 新しく調べるたびに、地図の見える範囲を合わせ直す
    @State private var round = 0

    private enum Phase { case loading, found, failed, noOrigin }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                Task { if let p = model.travelPlace(of: occurrence.event) { await AppleMaps.openDirections(to: p, mode: mode) } }
            } label: { map.frame(height: 180).clipped().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel("Apple マップで経路を開く")
            .accessibilityIdentifier("departure.map")
        }
        .listRowInsets(EdgeInsets())
        Picker("移動手段", selection: $mode) {
            ForEach(AppleMaps.Mode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("departure.mode")
        result
            .task(id: "\(mode.rawValue)|\(leave.routeFrom)|\(leave.routeTo)|\(occurrence.id)") { await search() }
    }

    @ViewBuilder
    private var map: some View {
        if let look {
            Map(initialPosition: .rect(region(look)), interactionModes: []) {
                if let line = look.line {
                    MapPolyline(line).stroke(.blue, lineWidth: 5)
                } else {
                    // 電車の線は渡されないので、2つの場所を点線で結ぶだけにする
                    MapPolyline(coordinates: [look.from, look.to]).stroke(.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 8]))
                }
                Marker(leave.from, systemImage: "figure.walk.departure", coordinate: look.from).tint(.blue)
                Marker(leave.to, systemImage: "flag.checkered", coordinate: look.to).tint(.orange)
            }
            .allowsHitTesting(false)
            .id(round)
            .transition(.opacity)
        } else {
            ZStack {
                Color(.tertiarySystemFill)
                Image(systemName: "map").font(.title).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var result: some View {
        HStack(spacing: 10) {
            switch phase {
            case .loading:
                ProgressView()
                Text("経路を調べています").foregroundStyle(.secondary)
            case .failed:
                Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                Text("経路を調べられません。今の\(durationLabel(leave.minutes))のままです").foregroundStyle(.secondary)
            case .noOrigin:
                Image(systemName: "house.badge.exclamationmark").foregroundStyle(.secondary)
                Text("自宅の住所を入れると経路が出ます").foregroundStyle(.secondary)
            case .found:
                if let look {
                    let total = AppleMaps.withBuffer(look.minutes)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(mode.label) \(durationLabel(look.minutes))").font(.headline).monospacedDigit()
                        Text("余裕を入れて\(durationLabel(total))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    if leave.manual {
                        EmptyView()
                    } else if total == leave.minutes && !leave.estimated {
                        Label("使用中", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                    } else {
                        Button("この時間を使う") {
                            AppleMaps.preferredMode = mode
                            withAnimation(Motion.value) { model.setTravelMinutes(total, for: occurrence, leave: leave) }
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
                        .accessibilityIdentifier("departure.useMap")
                    }
                }
            }
            if phase != .found { Spacer(minLength: 0) }
        }
        .font(.subheadline)
        .frame(minHeight: 40)
    }

    private func region(_ look: AppleMaps.RouteLook) -> MKMapRect {
        let a = MKMapPoint(look.from), b = MKMapPoint(look.to)
        var r = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        if let line = look.line { r = r.union(line.boundingMapRect) }
        let pad = max(2_000, max(r.size.width, r.size.height) * 0.28)
        return r.insetBy(dx: -pad, dy: -pad)
    }

    private func search() async {
        phase = .loading
        guard let to = model.travelPlace(of: occurrence.event) else { phase = .failed; return }
        guard let from = model.travelOrigin(leave) else { phase = .noOrigin; return }
        let found = await AppleMaps.look(from: from, to: to, mode: mode, arrival: model.time.date(occurrence.start))
        guard !Task.isCancelled else { return }
        withAnimation(Motion.value) {
            // 取れなかったときは、前の手段の地図を残さない（別の経路の線を見せない）
            look = found; round += 1
            phase = found == nil ? .failed : .found
        }
    }
}
