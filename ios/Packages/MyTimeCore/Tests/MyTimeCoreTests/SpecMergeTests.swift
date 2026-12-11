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
