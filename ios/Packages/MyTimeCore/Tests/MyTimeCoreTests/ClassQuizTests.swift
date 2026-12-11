import XCTest
@testable import MyTimeCore

final class ClassQuizTests: XCTestCase {
    let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    let now: EpochMs = 1_794_793_200_000

    func testPerOccurrenceQuizzesAndLegacyMirror() {
        let d0 = time.startOfDay(now), d7 = time.addDays(d0, 7), d14 = time.addDays(d0, 14)
        // これまでの1件（quizAt）も読める
        var x: [String: JSONValue] = ["quizAt": .number(Double(d7 + 10 * HOUR)), "quizScope": .string("第5回")]
        XCTAssertEqual(ClassQuiz.items(x, time: time), [ClassQuizItem(day: d7, scope: "第5回")])
        // 回ごとに付ける
        x = ClassQuiz.setting(x, day: d14 + 9 * HOUR, on: true, scope: "第6〜7回", now: now, time: time)
        XCTAssertEqual(ClassQuiz.items(x, time: time).map(\.day), [d7, d14])
        XCTAssertEqual(x["quizAt"]?.intValue, d7)
        // 近い回を外すと、次の回がこれまでの項目に写る
        x = ClassQuiz.setting(x, day: d7, on: false, scope: nil, now: now, time: time)
        XCTAssertEqual(ClassQuiz.items(x, time: time), [ClassQuizItem(day: d14, scope: "第6〜7回")])
        XCTAssertEqual(x["quizAt"]?.intValue, d14)
        XCTAssertEqual(x["quizScope"]?.stringValue, "第6〜7回")
        x = ClassQuiz.setting(x, day: d14, on: false, scope: nil, now: now, time: time)
        XCTAssertTrue(ClassQuiz.items(x, time: time).isEmpty)
        XCTAssertNil(x["quizAt"])
    }
}
