import XCTest
@testable import MyTimeCore

final class SoundLibraryTests: XCTestCase {
    /// 選べる音は、すべてファイルがある（名前の書き間違いで標準の音に落ちないように）。通知の上限の30秒も守る
    func testEverySoundFileExistsAndIsShortEnough() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("MyTime/Sounds")
        let names = SoundScene.allCases.map(\.rawValue) + SoundEffect.allCases.map(\.rawValue)
        for tone in SoundTone.allCases {
            for name in names {
                let url = folder.appendingPathComponent(SoundChoice.file(tone, name))
                let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, url.lastPathComponent)
                // IMA4・44.1kHz は1秒およそ23.4KB
                XCTAssertGreaterThan(size, 8_000, url.lastPathComponent)
                XCTAssertLessThan(size, 30 * 23_400, url.lastPathComponent)
            }
        }
    }

    func testNoticesMapToScenes() {
        let cases: [(String, SpecTypeId?, SoundScene?)] = [
            ("event:a@1", nil, .event), ("event-10:a", .shift, .shift), ("event0:a", nil, .start), ("event0:a", .class, .class),
            ("leave:a", .class, .leavesoon), ("leave0:a", nil, .leave), ("task-reminder:t@5.atStart", nil, .task),
            ("task-reminder:t@5.atStart", .medicine, .medicine), ("task-reminder:t@5.missingStart", .medicine, .missing),
            ("check-10:t", nil, .check), ("due:t", nil, .due), ("quiz:a", nil, .quiz), ("bring:x", nil, .bring), ("bring-leave:x", nil, .leave),
            ("morning:wake-check5-k", nil, .wakecheck), ("morning:wake-k", nil, .wake), ("mnudge:1-0", nil, .hurry),
            ("alarm0:t", .cleaning, .cleaning), ("alarm2:t", .cleaning, .hurry), ("lock:night:5-0", nil, .night), ("lock:task:t@5-0", nil, .start),
            ("unknown:x", nil, nil),
        ]
        for (id, spec, scene) in cases { XCTAssertEqual(SoundScene.of(noticeID: id, spec: spec), scene, id) }
    }

    func testChoiceFallsBackAndCanBeSilenced() {
        var c = SoundChoice(tone: .wood, scenes: ["due": "harp", "check": "silent", "meal": "standard", "quiz": "昔の名前"])
        XCTAssertEqual(c.output(.event), .file("mt_wood_event.caf"))
        XCTAssertEqual(c.output(.due), .file("mt_harp_due.caf"))
        XCTAssertEqual(c.output(.check), .silent)
        XCTAssertEqual(c.output(.meal), .standard)
        XCTAssertEqual(c.output(.quiz), .file("mt_wood_quiz.caf"))
        XCTAssertEqual(c.output(nil), .standard)
        c.enabled = false
        XCTAssertEqual(c.output(.event), .standard)
        XCTAssertEqual(c.output(.check), .silent)
    }

    func testStrongerEffectWins() {
        XCTAssertGreaterThan(SoundEffect.all.rank, SoundEffect.done.rank)
        XCTAssertGreaterThan(SoundEffect.undo.rank, SoundEffect.on.rank)
    }
}
