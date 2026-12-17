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
        let added: [SpecTypeId] = [.talk, .happening, .focus, .meeting, .interview, .club, .seminar, .meal, .beauty, .nap]
        XCTAssertTrue(pick.isSuperset(of: added))
        XCTAssertEqual(detectSpec("TOEIC 900点"), .class)
        XCTAssertEqual(detectSpec("ゼミ"), .seminar)
        XCTAssertEqual(detectSpec("就活の面接"), .interview)
        XCTAssertEqual(detectSpec("チームの打ち合わせ"), .meeting)
        XCTAssertEqual(detectSpec("サークルの練習"), .club)
        XCTAssertEqual(detectSpec("友達と飲み会"), .meal)
        XCTAssertEqual(detectSpec("美容院でカット"), .beauty)
        XCTAssertEqual(detectSpec("仮眠"), .nap)
        XCTAssertEqual(detectSpec("学会で登壇"), .talk)
        XCTAssertEqual(detectSpec("フェスに行く"), .happening)
        XCTAssertEqual(detectSpec("集中して書く"), .focus)
    }
}
