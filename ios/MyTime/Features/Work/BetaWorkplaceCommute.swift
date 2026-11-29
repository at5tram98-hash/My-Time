import SwiftUI
import MyTimeCore

extension WorkplaceCommute.Method {
    var title: String {
        switch self {
        case .publicTransport: "電車・バス"
        case .walking: "徒歩"
        case .driving: "車"
        }
    }

    var mapsMode: AppleMaps.Mode {
        switch self {
        case .publicTransport: .transit
        case .walking: .walking
        case .driving: .driving
        }
    }
}

extension PayProfile {
    func workplacePlace(name: String) -> PlaceValue? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty || (latitude != nil && longitude != nil) else { return nil }
        return PlaceValue(name: name.isEmpty ? address : name, address: address, lat: latitude, lng: longitude)
    }
}

struct BetaCommuteSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var profile: PayProfile
    let name: String
    @State private var draft = WorkplaceCommute()
    @State private var shiftStart = Date()
    @State private var showPreview = true
    @State private var previewInitialized = false
    @State private var routeTask: Task<Void, Never>?
    @State private var status: RouteStatus = .idle

    private enum RouteStatus: Equatable { case idle, calculating, calculated(Int), failed }
    private let estimates = [10, 20, 30, 45, 60, 90]

    private var enabled: Binding<Bool> {
        Binding(get: { profile.commute != nil }, set: { on in
            if on { profile.commute = draft }
            else {
                if let commute = profile.commute { draft = commute }
                profile.commute = nil
            }
        })
    }

    private var commute: Binding<WorkplaceCommute> {
        Binding(get: { profile.commute ?? draft }, set: { if profile.commute != nil { profile.commute = $0 } })
    }

    var body: some View {
        Form {
            Section {
                Toggle("シフト用の移動設定", systemImage: "location.circle", isOn: enabled)
                    .accessibilityIdentifier("beta.work.toggle")
                TextField("勤務先の住所・場所", text: $profile.address, axis: .vertical)
                    .lineLimit(1...4)
                    .textContentType(.fullStreetAddress)
                    .accessibilityIdentifier("beta.work.address")
                    .onChange(of: profile.address) {
                        profile.latitude = nil
                        profile.longitude = nil
                        clearRoute()
                    }
                if let place = profile.workplacePlace(name: name) {
                    Button("マップで勤務先までの経路を開く", systemImage: "map") {
                        Task { await AppleMaps.openDirections(to: place, mode: commute.wrappedValue.method.mapsMode) }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .transition(.betaReveal)
                }
            }
            .betaAnimation(value: profile.workplacePlace(name: name) != nil)
            if let current = profile.commute {
                commuteControls(current).transition(.betaReveal)
                if let place = profile.workplacePlace(name: name), current.method == .publicTransport {
                    CommuteRidePlanner(workplace: place, key: name, shiftStart: model.time.ms(shiftStart), commute: commute)
                        .transition(.opacity)
                }
                preview(current).transition(.betaReveal)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, 54, for: .scrollContent)
        .betaAnimation(value: profile.commute != nil)
        .navigationTitle("勤務先への移動")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("beta.work.settings")
        .onAppear {
            guard !previewInitialized else { return }
            previewInitialized = true
            let initial = model.time.calendar.date(bySettingHour: 9, minute: 0, second: 0,
                                                   of: model.time.date(model.time.addDays(model.now, 1)))
            if let initial { shiftStart = initial }
        }
        .onDisappear(perform: clearRoute)
        .onChange(of: profile.commute?.method) { clearRoute() }
        .onChange(of: profile.commute?.bufferMinutes) { clearRoute() }
        .onChange(of: shiftStart) { clearRoute() }
    }

    private func commuteControls(_ current: WorkplaceCommute) -> some View {
        Section("経路と所要時間") {
            Picker("移動手段", selection: commute.method) {
                ForEach(WorkplaceCommute.Method.allCases, id: \.self) { method in
                    Label(method.title, systemImage: method.mapsMode.symbol).tag(method)
                }
            }
            .accessibilityIdentifier("beta.work.method")
            VStack(alignment: .leading, spacing: 8) {
                Stepper(value: commute.minutes, in: 1...360) {
                    Label("移動 \(current.routeMinutes)分", systemImage: current.method.mapsMode.symbol)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
                .accessibilityIdentifier("beta.work.minutes")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(estimates, id: \.self) { minutes in
                            Button {
                                commute.wrappedValue.minutes = minutes
                            } label: {
                                Text("\(minutes)分")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 40)
                                    .background(current.routeMinutes == minutes ? Color.blue.opacity(0.19) : Color(.tertiarySystemFill), in: Capsule())
                                    .betaAnimation(.snappy(duration: 0.23), value: current.routeMinutes == minutes)
                            }
                            .buttonStyle(BetaPressStyle())
                            .accessibilityAddTraits(current.routeMinutes == minutes ? .isSelected : [])
                            .accessibilityIdentifier("beta.work.preset.\(minutes)")
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            .betaAnimation(value: current.routeMinutes)
            .betaAnimation(value: current.method)
            Stepper(value: commute.buffer, in: 0...120) {
                Label("到着後の余裕 \(current.bufferMinutes)分", systemImage: "hourglass")
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            .betaAnimation(value: current.bufferMinutes)
            if AppleMaps.home != nil && profile.workplacePlace(name: name) != nil {
                Button(action: calculate) {
                    Label("自宅からの時間をマップで見積もる", systemImage: "arrow.trianglehead.clockwise")
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(BetaPressStyle())
                .disabled(status == .calculating)
            } else {
                Text("マップで見積もるには、勤務先の住所とアカウントの自宅を設定します。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Group {
                switch status {
                case .idle: EmptyView()
                case .calculating: ProgressView("所要時間を確認中")
                case .calculated(let minutes):
                    Label("マップの見積もりを反映：\(minutes)分", systemImage: "checkmark.circle")
                        .foregroundStyle(.teal)
                case .failed:
                    Label("所要時間を取得できませんでした。手入力で設定できます。", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .transition(.betaReveal)
            .betaAnimation(value: status)
        }
    }

    private func preview(_ current: WorkplaceCommute) -> some View {
        Section {
            DisclosureGroup("出発プレビュー", isExpanded: $showPreview) {
                DatePicker("勤務開始の例", selection: $shiftStart, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("beta.work.previewTime")
                CommuteTimePreview(commute: current, start: model.time.ms(shiftStart))
                    .accessibilityIdentifier("beta.work.preview")
            }
            .betaAnimation(value: showPreview)
        } footer: {
            Text("勤務先を保存してから、シフトの編集でこの設定を適用できます。")
        }
    }

    private func clearRoute() {
        routeTask?.cancel()
        routeTask = nil
        status = .idle
    }

    private func calculate() {
        guard let place = profile.workplacePlace(name: name), let current = profile.commute else { return }
        clearRoute()
        status = .calculating
        let arrival = model.time.date(current.arrive(for: model.time.ms(shiftStart)))
        routeTask = Task { @MainActor in
            let result = await AppleMaps.minutes(to: place, mode: current.method.mapsMode, arrival: arrival)
            guard !Task.isCancelled else { return }
            if let result {
                commute.wrappedValue.minutes = min(360, max(1, result))
                status = .calculated(commute.wrappedValue.routeMinutes)
            } else { status = .failed }
        }
    }
}

struct CommuteTimePreview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let commute: WorkplaceCommute
    let start: EpochMs

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("出発", commute.method.mapsMode.symbol, commute.depart(for: start), .blue)
            if commute.bufferMinutes > 0 {
                row("勤務先に到着", "mappin.circle.fill", commute.arrive(for: start), .teal)
                    .transition(.betaReveal)
            }
            row("勤務開始", "briefcase.fill", start, .indigo)
        }
        .padding(.vertical, 4)
        .betaAnimation(value: commute.bufferMinutes > 0)
        .betaAnimation(value: commute.totalMinutes)
        .betaAnimation(value: start)
    }

    private func row(_ title: String, _ symbol: String, _ at: EpochMs, _ tint: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) { label(title, symbol, tint); Spacer(minLength: 8); time(at) }
            VStack(alignment: .leading, spacing: 4) { label(title, symbol, tint); time(at) }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ text: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
            Text(text)
        }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func time(_ at: EpochMs) -> some View {
        Text((model.time.isSameDay(at, start) ? "" : "前日 ") + model.hm(at))
            .font(.headline.monospacedDigit())
            .fixedSize(horizontal: true, vertical: false)
            .contentTransition(reduceMotion ? .identity : .numericText())
    }
}

/// 乗る便を決める：自宅のいちばん近い駅（電車優先）かバス停（バス優先）まで歩き、乗って、勤務先へ。
/// Apple マップの所要時間（勤務開始に着くように）から、出発の時刻と乗る時刻を出す。
/// 「自動で決める」で移動の分も書き換える。細かい便（何時何分発の何行き）は Apple マップで確かめる
struct CommuteRidePlanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let workplace: PlaceValue
    /// 勤務先ごとに覚える（名前）
    let key: String
    let shiftStart: EpochMs
    @Binding var commute: WorkplaceCommute
    @State private var priorityRaw = ""
    @State private var stop: (name: String, walk: Int, preferred: Bool)?
    @State private var working = false
    @State private var failed = false
    @State private var done = 0

    private var priority: AppleMaps.RidePriority {
        AppleMaps.RidePriority(rawValue: priorityRaw) ?? AppleMaps.RidePriority(rawValue: UserDefaults.standard.string(forKey: "commute.priority.\(key)") ?? "") ?? .train
    }

    var body: some View {
        Section {
            Picker("乗り物", selection: Binding(get: { priority }, set: { v in
                priorityRaw = v.rawValue
                UserDefaults.standard.set(v.rawValue, forKey: "commute.priority.\(key)")
                stop = nil
            })) {
                ForEach(AppleMaps.RidePriority.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.segmented)
            if AppleMaps.home == nil {
                Text("自宅の住所（その他 › アカウント）を入れると、乗り場と出発の時刻を自動で決めます。").font(.footnote).foregroundStyle(.secondary)
            } else {
                Button { Task { await plan() } } label: {
                    HStack {
                        Label(working ? "調べています…" : "出発の時刻と乗る便を自動で決める", systemImage: "wand.and.stars")
                        Spacer()
                        if working { ProgressView() }
                    }
                    .frame(minHeight: 44)
                }
                .disabled(working)
                if let stop {
                    route(stop)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if failed {
                    Label("見つかりませんでした。移動の分は手で入れられます。", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Apple マップで便を確かめる", systemImage: "map") {
                    Task { await AppleMaps.openDirections(to: workplace, mode: .transit) }
                }
            }
        } header: { Text("乗る便") } footer: {
            Text("自宅のいちばん近い\(priority == .train ? "駅" : "バス停")まで歩く時間と、Apple マップの所要時間（勤務開始に着くように）から決めます。")
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: stop?.name)
        .sensoryFeedback(.success, trigger: done)
        .task(id: priority) { if stop == nil, let s = UserDefaults.standard.string(forKey: "commute.stop.\(key).\(priority.rawValue)") {
            stop = (s, UserDefaults.standard.integer(forKey: "commute.walk.\(key).\(priority.rawValue)"), true)
        } }
    }

    /// 経路の図：自宅 → 歩く → 乗り場 → 乗る → 勤務先（時刻つき）
    private func route(_ s: (name: String, walk: Int, preferred: Bool)) -> some View {
        let leave = commute.depart(for: shiftStart)
        let board = leave + EpochMs(s.walk) * MINUTE
        let arrive = commute.arrive(for: shiftStart)
        return VStack(alignment: .leading, spacing: 0) {
            node("house.fill", "自宅を出る", model.hm(leave), .blue)
            leg("figure.walk", "徒歩 \(s.walk)分")
            node(priority == .train ? "tram.fill" : "bus.fill", s.name + (s.preferred ? "" : "（\(priority == .train ? "駅" : "バス停")が見つからず近い乗り場）"), model.hm(board), .green)
            leg(priority == .train ? "tram.fill" : "bus.fill", "乗車 約\(max(1, commute.routeMinutes - s.walk))分")
            node("briefcase.fill", "勤務先に到着", model.hm(arrive), .indigo)
        }
        .padding(.vertical, 4)
    }

    private func node(_ symbol: String, _ title: String, _ time: String, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(tint.gradient))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Spacer()
            Text(time).font(.headline).monospacedDigit().contentTransition(.numericText())
        }
    }

    private func leg(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2, height: 26).padding(.horizontal, 12)
            Label(text, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func plan() async {
        guard let home = AppleMaps.home else { return }
        working = true; failed = false
        defer { working = false }
        let arrival = model.time.date(commute.arrive(for: shiftStart))
        async let s = AppleMaps.boardingStop(near: home, prefer: priority)
        async let total = AppleMaps.minutes(to: workplace, mode: .transit, arrival: arrival)
        let (found, minutes) = await (s, total)
        guard let found else { failed = true; return }
        if let minutes { commute.minutes = min(360, max(found.walk + 1, minutes)) }
        else { commute.minutes = max(commute.minutes, found.walk + 5) }
        stop = found
        UserDefaults.standard.set(found.name, forKey: "commute.stop.\(key).\(priority.rawValue)")
        UserDefaults.standard.set(found.walk, forKey: "commute.walk.\(key).\(priority.rawValue)")
        done += 1
    }
}
