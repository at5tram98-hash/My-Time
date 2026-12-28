import XCTest
@testable import MyTimeCore

final class Meal105Tests: XCTestCase {
    func testMealTitlesPickTheirType() {
        let cases: [(String, SpecTypeId?)] = [("朝ごはん", .breakfast), ("朝ご飯", .breakfast), ("朝飯", .breakfast), ("昼ご飯", .lunch), ("お昼ごはん", .lunch), ("昼飯", .lunch),
            ("お昼", .lunch), ("晩ご飯", .dinner), ("夜ごはん", .dinner), ("夕飯", .dinner), ("晩飯", .dinner), ("夕飯を作る", .dinner), ("夕食会", .meal), ("モーニングコール", nil),
            ("あさごはん", .breakfast), ("ブランチ", .breakfast), ("友達とブランチ", .breakfast), ("Gitのブランチを消す", nil), ("新しいブランチ", nil)]
        for (title, type) in cases { XCTAssertEqual(detectSpec(title), type, title) }
    }

    func testCountdownOfMorningOpensMorning() {
        func link(_ id: String) -> String? { NoticeCandidate(id: id, title: "", body: "", at: 0).link() }
        XCTAssertEqual(link("count60:morning@5"), "mytime://morning")
        XCTAssertEqual(link("count30:night@5"), "mytime://night")
        XCTAssertEqual(link("count180:bring@5"), "mytime://belongings")
        XCTAssertEqual(link("count60:task1"), "mytime://task/task1")
    }
}
