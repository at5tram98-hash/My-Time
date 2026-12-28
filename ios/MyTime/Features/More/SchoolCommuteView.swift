import SwiftUI
import MapKit
import MyTimeCore

/// 学校と通学：学校の名前と住所を入れると、自宅からの移動時間を調べて、授業の移動時間にする。
/// 授業の予定は、場所が空なら学校、移動時間が空ならここの時間を使う。
struct SchoolCommuteView: View {
    @AppStorage(AccountKeys.school) private var schoolName = ""
    @AppStorage(AccountKeys.schoolAddress) private var schoolAddress = ""
    @AppStorage(AccountKeys.home) private var homeAddress = ""
    @AppStorage(Prefs.classTravel) private var classTravel = 0
    /// 最後に自動で入れたときの住所と行き方（同じなら、自分で直した時間を上書きしない）
    @AppStorage("pref.classTravelFor") private var travelFor = ""
    @AppStorage(Prefs.defaultTravel) private var defaultTravel = 30
    @AppStorage(Prefs.travelBuffer) private var travelBuffer = 20
    @Environment(AppModel.self) private var appModel
    @State private var completer = PlaceCompleter()
    @State private var searching = false
    @State private var query = ""
    /// 前に選んだ行き方で始める（開いただけで、電車の時間に書き換わらないように）
    @State private var mode: AppleMaps.Mode = UserDefaults.standard.string(forKey: "pref.classTravelFor")
        .flatMap { $0.split(separator: "|").last }.flatMap { AppleMaps.Mode(rawValue: String($0)) } ?? .transit
    @State private var route: Int?
    @State private var status: Status = .idle
    @FocusState private var focus: Field?
    /// 最後に反映した決まり
    @State private var appliedSettings: DepartureSettings?

    private enum Field { case school, home }
    private enum Status: Equatable { case idle, calculating, failed, noHome }

    private var school: PlaceValue? { AppleMaps.school }

    var body: some View {
        List {
            // 1段目は決めた値だけ。地図・住所・行き方は進んだ先で
            Section {
                NavigationLink { layer("自宅") {
            Section {
                HStack(spacing: 12) {
                    RowIcon(symbol: "house.fill", tint: .orange)
                    TextField("自宅の住所", text: $homeAddress)
                        .focused($focus, equals: .home)
                        .textContentType(.fullStreetAddress)
                        .submitLabel(.done)
                }
            } footer: { Text("移動時間を調べる出発点です。この iPhone の中だけに保存します。") }

                } } label: { LayerRow(title: "自宅", symbol: "house.fill", tint: .orange, value: homeAddress.isEmpty ? "未設定" : homeAddress) }
                NavigationLink { layer("学校") {
            Section {
                if let s = school, !s.address.isEmpty, !searching {
                    PlaceMapPreview(place: s, height: 150)
                        .listRowInsets(EdgeInsets())
                }
                HStack(spacing: 12) {
                    RowIcon(symbol: "graduationcap.fill", tint: .indigo)
                    TextField("学校名（例：京都産業大学）", text: $schoolName)
                        .focused($focus, equals: .school)
                }
                HStack(spacing: 12) {
                    RowIcon(symbol: "mappin.and.ellipse", tint: .red)
                    TextField("学校の住所を検索", text: $query)
                        .onChange(of: query) { _, q in searching = !q.isEmpty; completer.update(q) }
                        .submitLabel(.search)
                        .onSubmit { if !query.isEmpty { schoolAddress = query; query = ""; searching = false } }
                        .accessibilityIdentifier("school.address")
                }
                // 地図に住所が出ているときは、同じ住所を下にくり返さない
                if !searching && (school?.address ?? "").isEmpty {
                    Text(schoolAddress.isEmpty ? (school?.address ?? "未設定") : schoolAddress)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.leading, 42)
                }
                if searching {
                    ForEach(completer.results, id: \.self) { c in
                        Button {
                            Task {
                                let p = await completer.resolve(c)
                                schoolAddress = p.address.isEmpty ? c.title + " " + c.subtitle : p.address
                                if schoolName.isEmpty { schoolName = c.title }
                                query = ""; searching = false
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).foregroundStyle(.primary)
                                Text(c.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

                } } label: { LayerRow(title: "学校", symbol: "graduationcap.fill", tint: .indigo, value: schoolName.isEmpty ? school?.name ?? "未設定" : schoolName) }
                NavigationLink { layer("通学") {
            Section {
                Picker("行き方", selection: $mode) {
                    ForEach(AppleMaps.Mode.allCases) { m in Label(m.label, systemImage: m.symbol).tag(m) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                VStack(spacing: 6) {
                    switch status {
                    case .calculating:
                        ProgressView().frame(height: 52)
                        Text("Apple マップで調べています").font(.caption).foregroundStyle(.secondary)
                    case .noHome:
                        Image(systemName: "house.badge.exclamationmark").font(.title).foregroundStyle(.orange).frame(height: 52)
                        Text("自宅の住所を入れると、移動時間が出ます").font(.subheadline).foregroundStyle(.secondary)
                    case .failed:
                        Image(systemName: "map").font(.title).foregroundStyle(.secondary).frame(height: 52)
                        Text("道順が見つかりませんでした。下で時間を決められます").font(.subheadline).foregroundStyle(.secondary)
                    case .idle:
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(classTravel > 0 ? classTravel : route.map(AppleMaps.withBuffer) ?? 0)")
                                .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text("分").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        if let r = route {
                            Text("\(mode.label)で\(r)分＋余裕\(AppleMaps.bufferMinutes)分").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)

                Stepper(value: Binding(get: { classTravel }, set: { v in classTravel = max(0, v); Prefs.applyDeparture() }), in: 0...240, step: 5) {
                    HStack(spacing: 12) {
                        RowIcon(symbol: "figure.walk.departure", tint: .teal)
                        Text("授業の移動時間")
                        Spacer()
                        Text(classTravel > 0 ? EditorView.span(classTravel) : "なし").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            } footer: {
                Text("授業の予定は、場所が空なら学校、移動時間が空ならこの時間を使います。出発の時刻と朝の準備もこの時間から決まります。")
            }

                } } label: { LayerRow(title: "通学", symbol: "tram.fill", tint: .teal, value: classTravel > 0 ? EditorView.span(classTravel) : "未設定", strong: classTravel > 0) }
            }

            if !appModel.employers.isEmpty {
                Section {
                    ForEach(appModel.employers, id: \.id) { e in
                        NavigationLink { EmployerEditor(employerId: e.id) } label: {
                            HStack(spacing: 12) {
                                RowIcon(symbol: "briefcase.fill", tint: .orange)
                                Text(e.name)
                                Spacer()
                                if let c = e.pay.commute {
                                    Text(EditorView.span(c.totalMinutes)).foregroundStyle(.secondary).monospacedDigit()
                                } else {
                                    Text("未設定").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: { Text("通勤") } footer: { Text("勤務先ごとの場所と移動は、勤務先の画面の「勤務先への移動」で決めます。") }
            }

            Section {
                Picker(selection: $defaultTravel) {
                    Text("付けない").tag(0); Text("15分").tag(15); Text("20分").tag(20); Text("30分").tag(30)
                    Text("45分").tag(45); Text("60分").tag(60); Text("90分").tag(90)
                } label: { HStack(spacing: 12) { RowIcon(symbol: "figure.walk.departure", tint: .orange); Text("いつもの移動時間") } }
                Picker(selection: $travelBuffer) {
                    Text("なし").tag(0); Text("10分").tag(10); Text("20分").tag(20); Text("30分").tag(30)
                } label: { HStack(spacing: 12) { RowIcon(symbol: "hourglass", tint: .green); Text("移動時間の余裕") } }
            } header: { Text("ほかの予定") } footer: {
                Text("場所のある予定で移動時間が空のときは「いつもの移動時間」を使います。マップで調べた時間には「余裕」を足します。予定ごとの移動は、その予定の「移動の段取り」で変えられます。")
            }
        }
        .onChange(of: defaultTravel) { _, _ in Prefs.apply(); appModel.reload() }
        // なぞって決めた通学の時間を、閉じるときに出発・朝・通知へ反映する
        .onDisappear { if Departure.settings != appliedSettings { appliedSettings = Departure.settings; appModel.reload(onlyChanges: true) } }
        .onAppear { if appliedSettings == nil { appliedSettings = Departure.settings } }
        .listSectionSpacing(.compact)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("移動と通学")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(schoolAddress)|\(homeAddress)|\(mode.rawValue)") { await calculate() }
        .animation(.snappy, value: status)
        .animation(.snappy, value: searching)
    }

    /// 進んだ先の画面。住所か行き方を変えたら、その場で調べ直す
    private func layer<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        List { content() }
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(schoolAddress)|\(homeAddress)|\(mode.rawValue)") { await calculate() }
            .animation(.snappy, value: status)
            .animation(.snappy, value: searching)
    }

    private var nextSchoolMorning: Date {
        let time = appModel.time
        var day = time.addDays(time.startOfDay(appModel.now), 1)
        while [0, 6].contains(time.weekday(day)) { day = time.addDays(day, 1) }
        return time.date(day + 9 * HOUR)
    }

    /// 自宅から学校まで調べて、授業の移動時間にする（住所か行き方を変えたら調べ直す）
    private func calculate() async {
        guard AppleMaps.home != nil else { status = .noHome; return }
        guard let s = school, !s.address.isEmpty || s.lat != nil else { status = .failed; return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        status = .calculating
        // 夜中に開いても朝の通学の時間になるように、次の平日の9時に着くとして調べる
        let m = await AppleMaps.minutes(to: s, mode: mode, arrival: nextSchoolMorning)
        guard !Task.isCancelled else { return }
        route = m
        if let m {
            let key = "\(s.address)|\(homeAddress)|\(mode.rawValue)"
            if classTravel == 0 || travelFor != key {
                withAnimation(.snappy) { classTravel = AppleMaps.withBuffer(m) }
                travelFor = key
                Prefs.applyDeparture(); appModel.reload(onlyChanges: true)
            }
            status = .idle
        } else {
            status = .failed
        }
    }
}
