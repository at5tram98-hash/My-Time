import XCTest
@testable import MyTimeCore

/// 開始前の数え下げと、新しいタスクに付けるアラーム・ロックの既定
final class CountdownAndStartDefaultsTests: XCTestCase {
    private let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
    private let now: EpochMs = 1_796_774_400_000

    override func tearDown() { TaskStartDefaults.settings = TaskStartSettings(); super.tearDown() }

    // MARK: 数え下げ

    func testStagesChangeAtThreeMinutesOneMinuteAndTenSeconds() {
        let plan = CountdownPlan()
        let expected: [(Int, CountdownStage)] = [(181, .idle), (180, .early), (61, .early), (60, .minute), (11, .minute), (10, .final), (1, .final), (0, .start), (-4, .start), (-5, .idle)]
        for (left, stage) in expected { XCTAssertEqual(plan.stage(left: left), stage, "残り\(left)秒") }
        let short = CountdownPlan(fromSeconds: 60)
        XCTAssertEqual(short.stage(left: 61), .idle)
        XCTAssertEqual(short.stage(left: 60), .minute)
        XCTAssertEqual(CountdownPlan(enabled: false).stage(left: 5), .idle)
    }

    func testSoundResumesAtTheRightBeat() {
        let plan = CountdownPlan()
        XCTAssertEqual(plan.cue(leftMs: 180_000)?.sound, CountdownPlan.earlySound)
        XCTAssertNil(plan.cue(leftMs: 170_000))
        let middle = plan.cue(leftMs: 45_250)
        XCTAssertEqual(middle?.sound, CountdownPlan.minuteSound)
        XCTAssertEqual(middle?.offset ?? 0, 14.75, accuracy: 0.001)
        XCTAssertEqual(plan.cue(leftMs: 10_000)?.sound, CountdownPlan.finalSound)
        XCTAssertEqual(plan.cue(leftMs: 10_000)?.offset ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(plan.cue(leftMs: 0)?.sound, CountdownPlan.startSound)
        XCTAssertNil(plan.cue(leftMs: -4_000))
        XCTAssertNil(CountdownPlan(fromSeconds: 60).cue(leftMs: 180_000))
        XCTAssertNil(CountdownPlan(enabled: false).cue(leftMs: 5_000))
    }

    func testNoticesCoverOnlyTheNearestFourStartsWithinADay() {
        let targets = (1...7).map { CountdownTarget(id: "t\($0)", title: "作業\($0)", at: now + EpochMs($0) * HOUR) }
            + [CountdownTarget(id: "later", title: "明後日", at: now + 40 * HOUR)]
        let xs = CountdownPlan().notices(targets, now: now, time: time)
        XCTAssertEqual(xs.count, 12)
        XCTAssertEqual(Set(xs.map { $0.id.split(separator: ":").last.map(String.init) ?? "" }), ["t1", "t2", "t3", "t4"])
        XCTAssertEqual(xs.first { $0.id == "count180:t1" }?.at, now + HOUR - 180_000)
        XCTAssertEqual(xs.first { $0.id == "count30:t1" }?.sound, CountdownPlan.finalSound)
        XCTAssertEqual(CountdownPlan(fromSeconds: 60).notices(targets, now: now, time: time).count, 8)
        XCTAssertTrue(CountdownPlan(enabled: false).notices(targets, now: now, time: time).isEmpty)
    }

    func testNoticesSkipPassedMarksAndMergeTheSameStart() {
        let at = now + 45_000
        let xs = CountdownPlan().notices([.init(id: "b", title: "B", at: at), .init(id: "a", title: "A", at: at)], now: now, time: time)
        XCTAssertEqual(xs.map(\.id), ["count30:a"])
        XCTAssertEqual(xs.first?.title, "A ほか1件")
    }

    func testNoticeLinksOpenTheTaskOrTheEvent() {
        XCTAssertEqual(NoticeCandidate(id: "count60:task-1", title: "", body: "", at: now).link(), "mytime://task/task-1")
        XCTAssertEqual(NoticeCandidate(id: "count60-event:ev@123", title: "", body: "", at: now).link(), "mytime://event/ev@123")
    }

    /// アラームを付けたタスクが多くても、近い予定の通知は残る
    func testFarNagsDoNotPushOutEventNotices() {
        var all: [NoticeCandidate] = []
        for i in 0..<20 {
            let at = now + 2 * DAY + EpochMs(i) * HOUR
            for k in 0..<3 { all.append(NoticeCandidate(id: "alarm\(k):t\(i)", title: "", body: "", at: at + EpochMs(k) * MINUTE, alarm: true)) }
        }
        all += (0..<20).map { NoticeCandidate(id: "event:e\($0)", title: "", body: "", at: now + EpochMs($0 + 1) * HOUR) }
        all += CountdownPlan().notices((1...4).map { .init(id: "c\($0)", title: "", at: now + EpochMs($0) * HOUR) }, now: now, time: time)
        let r = NoticeCandidate.select(all, policy: NotificationPolicy(), enabled: true, now: now, through: now + 7 * DAY, limit: 60, time: time)
        XCTAssertEqual(r.chosen.count, 60)
        XCTAssertEqual(r.chosen.filter { $0.id.hasPrefix("event:") }.count, 20)
        XCTAssertEqual(r.chosen.filter { $0.id.hasPrefix("count") }.count, 12)
        XCTAssertEqual(r.chosen.filter { $0.id.hasPrefix("alarm0:") }.count, 20)
    }

    // MARK: 既定

    private func task(_ spec: SpecTypeId? = nil, kind: TaskKind = .do, start: EpochMs? = nil) -> MTTask {
        var t = MTTask.make(title: "作業", kind: kind, now: now, id: "t")
        t.plannedStart = start; t.plannedEnd = start.map { $0 + HOUR }
        if let spec { t.extra = .object(["spec": .object(["type": .string(spec.rawValue)])]) }
        return t
    }

    func testNothingIsAddedUntilTheAppSetsTheDefaults() {
        XCTAssertNil(TaskStartDefaults.applied(to: task(start: now + HOUR), now: now).extra)
    }

    func testDefaultsDependOnTheType() {
        TaskStartDefaults.settings = TaskStartSettings(alarm: true, lock: true)
        func values(_ t: MTTask) -> [Bool?] {
            let x = TaskStartDefaults.applied(to: t, now: now).extra
            return [x?["alarm"]?.boolValue, x?["lockPhone"]?.boolValue]
        }
        XCTAssertEqual(values(task(start: now + HOUR)), [true, true])
        XCTAssertEqual(values(task(.assignment, start: now + HOUR)), [true, true])
        XCTAssertEqual(values(task(.dinner, start: now + HOUR)), [true, nil])
        XCTAssertEqual(values(task(.shopping, start: now + HOUR)), [true, nil])
        XCTAssertEqual(values(task(.medicine, kind: .check)), [true, nil])
        XCTAssertEqual(values(task(kind: .check)), [nil, nil])
        XCTAssertEqual(values(task(.morning, start: now + HOUR)), [nil, nil])
        XCTAssertEqual(values(task(start: now - HOUR)), [nil, nil], "過ぎた時刻のタスクで、作った瞬間にロックしない")
    }

    func testTurnedOffStaysOffAndOtherPeopleAreUntouched() {
        TaskStartDefaults.settings = TaskStartSettings(alarm: true, lock: true)
        var off = task(start: now + HOUR)
        off.extra = .object(["alarm": .bool(false), "lockPhone": .bool(false)])
        XCTAssertEqual(TaskStartDefaults.applied(to: off, now: now), off)
        var other = task(start: now + HOUR)
        other.calendarId = MTCalendar.mioId
        XCTAssertEqual(TaskStartDefaults.applied(to: other, now: now), other)
    }
}
