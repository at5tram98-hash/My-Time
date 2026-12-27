import Foundation

/// 箇所のやり方の見本。自分で書いた手順・使う物があれば、そちらを出す（見本は保存しない）
public struct CleaningGuide: Equatable, Sendable {
    public var steps: [String]
    public var tools: [String]
    public var isSample: Bool
    public init(steps: [String], tools: [String], isSample: Bool) { self.steps = steps; self.tools = tools; self.isSample = isSample }

    public static func of(_ item: CleaningItem, areaName: String) -> CleaningGuide? {
        let own = (item.steps ?? []).filter { !$0.isEmpty }, tools = (item.tools ?? []).filter { !$0.isEmpty }
        if !own.isEmpty || !tools.isEmpty { return CleaningGuide(steps: own, tools: tools, isSample: false) }
        guard let s = samples.first(where: { s in item.name.contains(s.item) && (s.area.isEmpty || s.area.contains { areaName.contains($0) }) }) else { return nil }
        return CleaningGuide(steps: s.steps, tools: s.tools, isSample: true)
    }

    private struct Sample { var area: [String]; var item: String; var tools: [String]; var steps: [String] }
    private static let samples: [Sample] = [
        Sample(area: ["浴", "風呂"], item: "浴槽", tools: ["浴室用洗剤", "スポンジ"], steps: ["お湯でぬらす", "洗剤をかけて少し置く", "底とふちをこする", "すすぐ"]),
        Sample(area: ["浴", "風呂"], item: "床", tools: ["浴室用洗剤", "ブラシ"], steps: ["物をどける", "洗剤をかける", "溝にそってこする", "すすいで水を切る"]),
        Sample(area: ["浴", "風呂"], item: "鏡", tools: ["スポンジ", "乾いた布"], steps: ["ぬらしてこする", "すすぐ", "乾いた布で水をふき取る"]),
        Sample(area: ["浴", "風呂"], item: "壁", tools: ["浴室用洗剤", "スポンジ"], steps: ["下から上へ洗剤をつける", "こする", "上から下へすすぐ"]),
        Sample(area: ["浴", "風呂", "キッチン", "台所"], item: "排水口", tools: ["使い捨て手袋", "古い歯ブラシ"], steps: ["ふたと受け皿を外す", "ごみを捨てる", "ぬめりをこする", "流して元に戻す"]),
        Sample(area: ["トイレ"], item: "便器", tools: ["トイレ用洗剤", "ブラシ"], steps: ["ふちの裏に洗剤をかける", "少し置く", "ふちの裏から底へこする", "流す"]),
        Sample(area: ["トイレ"], item: "便座", tools: ["トイレ用シート"], steps: ["ふたの表と裏をふく", "便座の表と裏をふく", "レバーをふく"]),
        Sample(area: ["トイレ"], item: "床", tools: ["トイレ用シート"], steps: ["ほこりを取る", "奥から手前へふく", "便器の根元をふく"]),
        Sample(area: ["キッチン", "台所"], item: "シンク", tools: ["食器用洗剤", "スポンジ"], steps: ["洗い物を片づける", "洗剤でこする", "すすぐ", "水をふき取る"]),
        Sample(area: ["キッチン", "台所"], item: "コンロ", tools: ["キッチン用洗剤", "布"], steps: ["火が消えて冷めているか確かめる", "五徳を外す", "油汚れをふく", "五徳を戻す"]),
        Sample(area: ["キッチン", "台所"], item: "作業台", tools: ["布"], steps: ["物をどける", "奥から手前へふく", "物を戻す"]),
        Sample(area: [], item: "床", tools: ["掃除機"], steps: ["床の物を拾う", "奥から手前へかける", "すみをかける"]),
        Sample(area: [], item: "机", tools: ["布"], steps: ["使わない物を戻す", "紙を分ける", "ふく"]),
        Sample(area: [], item: "棚", tools: ["ほこり取り"], steps: ["上の段から始める", "物をどけてほこりを取る", "物を戻す"]),
        Sample(area: [], item: "窓", tools: ["ぬれた布", "乾いた布"], steps: ["ぬれた布で上から下へふく", "乾いた布で仕上げる", "さんをふく"]),
        Sample(area: [], item: "ゴミ箱", tools: ["ゴミ袋"], steps: ["袋の口をしばる", "箱の中をふく", "新しい袋をかける"]),
    ]
}
