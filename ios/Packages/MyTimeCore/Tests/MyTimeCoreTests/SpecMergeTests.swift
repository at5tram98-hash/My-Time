import XCTest
@testable import MyTimeCore

/// 種類の追加（計画・立案／作業）とまとめ（グループ課題・発表 → 課題、資格 → 試験・検定）
final class SpecMergeTests: XCTestCase {
    func testNewAndMergedTypes() {
        XCTAssertEqual(detectSpec("来月の財政計画を立てる"), .planning)
        XCTAssertEqual(detectSpec("データ入力の作業"), .work)
        XCTAssertEqual(detectSpec("グループ発表の準備"), .assignment)
        XCTAssertEqual(detectSpec("数学の宿題"), .assignment)
        XCTAssertEqual(detectSpec("簿記検定"), .exam)
        let pick = Set(SPEC_PICKABLE.map(\.id))
        XCTAssertTrue(pick.isSuperset(of: [.planning, .work, .assignment, .exam]))
        XCTAssertTrue(pick.isDisjoint(with: [.groupWork, .presentation, .certification]))
        // まとめた種類も、これまでのデータは読める
        XCTAssertNotNil(SPEC_BY_ID[.groupWork]); XCTAssertNotNil(SPEC_BY_ID[.presentation])
        XCTAssertEqual(SPEC_BY_ID[.assignment]?.name, "課題")
    }
}

/// 2.5：TOEIC・資格・レポート・プレゼン・グループ課題を「大学の授業」に、デート・遊び、10種類の追加
final class Spec25Tests: XCTestCase {
    func testMergedIntoClassAndNewTypes() {
        let pick = Set(SPEC_PICKABLE.map(\.id))
        XCTAssertTrue(pick.isDisjoint(with: [.language, .certification, .report, .presentation, .groupWork]))
        XCTAssertEqual(SPEC_BY_ID[.class]?.fields.first?.key, "kind")
        XCTAssertEqual(SPEC_BY_ID[.class]?.fields.first?.options, CLASS_KINDS)
        XCTAssertEqual(SPEC_BY_ID[.outing]?.name, "デート・遊び")
        let added: [SpecTypeId] = [.happening, .focus, .meeting, .meal, .beauty, .nap]
        XCTAssertTrue(pick.isSuperset(of: added))
        XCTAssertEqual(detectSpec("TOEIC 900点"), .class)
        XCTAssertEqual(detectSpec("ゼミ"), .class)
        XCTAssertNil(detectSpec("就活の面接"))
        XCTAssertEqual(detectSpec("チームの打ち合わせ"), .meeting)
        XCTAssertNil(detectSpec("サークルの練習"))
        XCTAssertEqual(detectSpec("友達と飲み会"), .meal)
        XCTAssertEqual(detectSpec("美容院でカット"), .beauty)
        XCTAssertEqual(detectSpec("仮眠"), .nap)
        XCTAssertNil(detectSpec("学会で登壇"))
        XCTAssertEqual(detectSpec("フェスに行く"), .happening)
        XCTAssertEqual(detectSpec("集中して書く"), .focus)
    }
}

/// 10：使わない種類を外し、毎日の生活の種類を足した
final class Spec10Tests: XCTestCase {
    func testRemovedTypesAreHiddenButOldDataStillReads() {
        let pick = Set(SPEC_PICKABLE.map(\.id))
        XCTAssertTrue(pick.isDisjoint(with: SPEC_REMOVED))
        for id in SPEC_REMOVED { XCTAssertNotNil(SPEC_BY_ID[id]); XCTAssertNotNil(SPEC_KEYWORDS[id]) }
        for word in ["面接", "会社説明会", "登壇", "サークル", "部活", "個人開発", "アプリ制作"] {
            XCTAssertFalse(detectSpec(word).map(SPEC_REMOVED.contains) ?? false, word)
        }
    }
    func testDailyLifeTypes() {
        XCTAssertEqual(detectSpec("朝ごはん"), .breakfast)
        XCTAssertEqual(detectSpec("昼食"), .lunch)
        XCTAssertEqual(detectSpec("晩ご飯を作る"), .dinner)
        XCTAssertEqual(detectSpec("夕食会"), .meal)
        XCTAssertEqual(detectSpec("お風呂"), .bath)
        XCTAssertEqual(detectSpec("お風呂掃除"), .cleaning)
        XCTAssertEqual(detectSpec("薬を飲む"), .medicine)
        XCTAssertTrue(Set(SPEC_PICKABLE.map(\.id)).isSuperset(of: [.breakfast, .lunch, .dinner, .bath, .medicine]))
        for id in SpecTypeId.allCases { XCTAssertNotNil(SPEC_BY_ID[id], id.rawValue); XCTAssertNotNil(SPEC_KEYWORDS[id], id.rawValue) }
        XCTAssertEqual(SPEC_BY_ID[.dinner]?.fields.map(\.key), ["menu", "style", "cookMinutes", "ingredients"])
    }
}
