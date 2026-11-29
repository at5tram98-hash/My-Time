import SwiftUI
import MapKit

/// 位置情報のお気に入り（この iPhone の中だけ）。予定の場所選び・移動の見積もりで一番上に出す
enum FavoritePlaces {
    static let key = "places.favorites"

    struct Item: Codable, Hashable, Identifiable {
        var id = UUID().uuidString
        var name: String
        var address: String
        var lat: Double?
        var lng: Double?
        var symbol: String = "star.fill"
        var place: PlaceValue { PlaceValue(name: name, address: address, lat: lat, lng: lng) }
    }

    static func decode(_ raw: String) -> [Item] {
        (try? JSONDecoder().decode([Item].self, from: Data(raw.utf8))) ?? []
    }
    static func encode(_ xs: [Item]) -> String {
        (try? String(data: JSONEncoder().encode(xs), encoding: .utf8)) ?? "[]"
    }
    static var all: [Item] {
        get { decode(UserDefaults.standard.string(forKey: key) ?? "[]") }
        set { UserDefaults.standard.set(encode(newValue), forKey: key) }
    }
    static func contains(_ p: PlaceValue) -> Bool { all.contains { $0.name == p.name && $0.address == p.address } }
    static func toggle(_ p: PlaceValue) {
        var xs = all
        if let i = xs.firstIndex(where: { $0.name == p.name && $0.address == p.address }) { xs.remove(at: i) }
        else { xs.append(Item(name: p.name, address: p.address, lat: p.lat, lng: p.lng, symbol: symbolGuess(p.name))) }
        all = xs
    }
    /// 名前から記号を選ぶ（駅・学校・店・病院…）
    static func symbolGuess(_ n: String) -> String {
        if n.contains("駅") { return "tram.fill" }
        if n.contains("大学") || n.contains("学校") || n.contains("高校") { return "graduationcap.fill" }
        if n.contains("病院") || n.contains("クリニック") { return "cross.case.fill" }
        if n.contains("ジム") { return "figure.run" }
        if n.contains("カフェ") || n.contains("珈琲") || n.contains("コーヒー") { return "cup.and.saucer.fill" }
        if n.contains("店") || n.contains("モール") || n.contains("イオン") { return "bag.fill" }
        return "star.fill"
    }
    static let symbols = ["star.fill", "house.fill", "briefcase.fill", "graduationcap.fill", "tram.fill", "bus.fill", "cart.fill", "bag.fill", "cup.and.saucer.fill", "fork.knife", "figure.run", "cross.case.fill", "heart.fill", "book.fill"]
}

/// お気に入りの場所（その他から）：地図つきの一覧・検索して追加・並べ替え・記号を選ぶ・Apple マップで開く
struct FavoritePlacesView: View {
    @AppStorage(FavoritePlaces.key) private var raw = "[]"
    @State private var query = ""
    @State private var completer = PlaceCompleter()
    @State private var added = 0
    @FocusState private var focused: Bool
    private var items: [FavoritePlaces.Item] { FavoritePlaces.decode(raw) }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("場所を検索して追加", text: $query).focused($focused).submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                    }
                }
                .onChange(of: query) { _, q in completer.update(q) }
                ForEach(completer.results, id: \.self) { c in
                    Button {
                        Task {
                            let p = await completer.resolve(c)
                            var xs = items
                            xs.append(.init(name: p.name, address: p.address, lat: p.lat, lng: p.lng, symbol: FavoritePlaces.symbolGuess(p.name)))
                            withAnimation(.snappy) { raw = FavoritePlaces.encode(xs); query = "" }
                            added += 1; focused = false
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title).foregroundStyle(.primary)
                            if !c.subtitle.isEmpty { Text(c.subtitle).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            if items.isEmpty {
                ContentUnavailableView("お気に入りはまだありません", systemImage: "star",
                                       description: Text("よく行く場所を入れておくと、予定の場所選びで一番上に出ます。予定の場所の画面の☆でも追加できます。"))
            } else {
                Section {
                    ForEach(items) { it in
                        NavigationLink { FavoritePlaceDetail(item: it) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: it.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 32, height: 32).background(Color.yellow.gradient, in: Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(it.name)
                                    if !it.address.isEmpty { Text(it.address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("マップ", systemImage: "map") { Task { await AppleMaps.openDirections(to: it.place, mode: AppleMaps.preferredMode) } }.tint(.blue)
                        }
                    }
                    .onDelete { idx in var xs = items; xs.remove(atOffsets: idx); withAnimation { raw = FavoritePlaces.encode(xs) } }
                    .onMove { f, t in var xs = items; xs.move(fromOffsets: f, toOffset: t); raw = FavoritePlaces.encode(xs) }
                } header: { HStack { Text("お気に入り \(items.count)"); Spacer(); EditButton().font(.caption).textCase(nil) } }
                  footer: { Text("右へなぞると Apple マップで経路を開きます。左へなぞって削除。") }
            }
        }
        .navigationTitle("お気に入りの場所")
        .sensoryFeedback(.success, trigger: added)
    }
}

/// お気に入り1件：地図・名前と記号を変える・経路を開く
struct FavoritePlaceDetail: View {
    @AppStorage(FavoritePlaces.key) private var raw = "[]"
    let item: FavoritePlaces.Item
    @State private var name = ""
    @State private var symbol = "star.fill"

    var body: some View {
        List {
            Section { PlaceMapPreview(place: item.place, height: 190).listRowInsets(EdgeInsets()) }
            Section("名前") { TextField("名前", text: $name) }
            Section("記号") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 10) {
                    ForEach(FavoritePlaces.symbols, id: \.self) { s in
                        Button { withAnimation(.snappy) { symbol = s } } label: {
                            Image(systemName: s).font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(symbol == s ? Color.white : Color.primary)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(symbol == s ? AnyShapeStyle(Color.yellow.gradient) : AnyShapeStyle(Color(.tertiarySystemFill))))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(AppleMaps.Mode.allCases) { m in
                    Button("\(m.label)で経路を開く", systemImage: m.symbol) { Task { await AppleMaps.openDirections(to: item.place, mode: m) } }
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = item.name; symbol = item.symbol }
        .onDisappear {
            var xs = FavoritePlaces.decode(raw)
            if let i = xs.firstIndex(where: { $0.id == item.id }) {
                xs[i].name = name.trimmingCharacters(in: .whitespaces).isEmpty ? item.name : name
                xs[i].symbol = symbol
                raw = FavoritePlaces.encode(xs)
            }
        }
    }
}
