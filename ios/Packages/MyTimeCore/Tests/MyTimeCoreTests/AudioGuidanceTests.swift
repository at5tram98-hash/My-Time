import XCTest
@testable import MyTimeCore

final class AudioGuidanceTests: XCTestCase {
    private let start: EpochMs = 1_800_000_000_000

    private func reminder(_ id: String = "one", category: AudioGuidanceCategory = .task,
                          start: EpochMs? = nil, revision: EpochMs = 1) -> AudioGuidance {
        AudioGuidance(targetID: id, category: category, title: "持ち物の確認", startAt: start ?? self.start,
                      revision: revision, leadMinutes: 1, timeZone: "Asia/Tokyo")
    }

    func testNoRouteAndSpeakersFailClosedEvenWithAnOldConfirmation() {
        XCTAssertEqual(AudioRoutePolicy.assess([], confirmedUIDs: []), .unavailable)
        for kind in [AudioOutputKind.speaker, .receiver, .carAudio, .airPlay, .other] {
            let output = AudioOutput(uid: "old-accessory", name: "出力先", kind: kind)
            XCTAssertEqual(AudioRoutePolicy.assess([output], confirmedUIDs: [output.uid]), .unavailable)
        }
        let headphones = AudioOutput(uid: "wired", name: "Headphones", kind: .headphones)
        let speaker = AudioOutput(uid: "speaker", name: "iPhone", kind: .speaker)
        XCTAssertEqual(AudioRoutePolicy.assess([headphones], confirmedUIDs: []), .available)
        XCTAssertEqual(AudioRoutePolicy.assess([headphones, speaker], confirmedUIDs: []), .unavailable)
    }

    func testBluetoothNameAndPortTypeDoNotAuthorizePlayback() {
        for kind in [AudioOutputKind.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio] {
            let output = AudioOutput(uid: "actual-uid", name: "AirPods", kind: kind)
            XCTAssertEqual(AudioRoutePolicy.assess([output], confirmedUIDs: []), .needsHeadphoneConfirmation)
            XCTAssertEqual(AudioRoutePolicy.assess([output], confirmedUIDs: ["different-uid"]), .needsHeadphoneConfirmation)
            XCTAssertEqual(AudioRoutePolicy.assess([output], confirmedUIDs: [output.uid]), .available)
        }
        XCTAssertEqual(AudioRoutePolicy.assess([AudioOutput(uid: "", name: "AirPods", kind: .bluetoothA2DP)], confirmedUIDs: [""]), .unavailable)
    }

    func testUserIntentRouteForegroundAndInterruptionAreIndependentPrerequisites() {
        func permits(enabled: Bool = true, foreground: Bool = true, route: AudioRouteAssessment = .available,
                     interrupted: Bool = false, callActive: Bool = false, needsResume: Bool = false, error: Bool = false) -> Bool {
            AudioRoutePolicy.permitsGuidance(enabled: enabled, foreground: foreground, route: route,
                                            interrupted: interrupted, callActive: callActive, needsResume: needsResume, hasError: error)
        }
        XCTAssertTrue(permits())
        XCTAssertFalse(permits(enabled: false))
        XCTAssertFalse(permits(foreground: false))
        XCTAssertFalse(permits(route: .unavailable))
        XCTAssertFalse(permits(route: .needsHeadphoneConfirmation))
        XCTAssertFalse(permits(interrupted: true))
        XCTAssertFalse(permits(callActive: true))
        XCTAssertFalse(permits(needsResume: true))
        XCTAssertFalse(permits(error: true))
    }

    func testPreferencesDefaultOffAndSanitizeValuesWithoutLosingFutureCategories() throws {
        XCTAssertFalse(AudioGuidanceSettings().enabled)
        XCTAssertFalse(try JSONDecoder().decode(AudioGuidanceSettings.self, from: Data("{}".utf8)).enabled)
        var settings = AudioGuidanceSettings()
        settings[.morning] = AudioCategorySettings(enabled: false, leadMinutes: 300, speechRate: .infinity, chime: false)
        settings.categories["future-category"] = AudioCategorySettings()
        settings.confirmedHeadphoneUIDs = ["wired-id"]
        let decoded = try JSONDecoder().decode(AudioGuidanceSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded[.morning].leadMinutes, 30)
        XCTAssertEqual(decoded[.morning].speechRate, 0.5)
        XCTAssertFalse(decoded[.morning].enabled)
        XCTAssertFalse(decoded[.morning].chime)
        XCTAssertNotNil(decoded.categories["future-category"])
        XCTAssertEqual(decoded.confirmedHeadphoneUIDs, ["wired-id"])
    }

    func testReconnectionAndForegroundReturnDoNotReplayPastGuidance() {
        let item = reminder()
        var queue = AudioGuidanceQueue()
        queue.replace([item], now: item.scheduledAt - 10_000)
        queue.setActive(true, now: item.scheduledAt - 10_000)
        queue.setActive(false, now: item.scheduledAt - 1_000)
        XCTAssertNil(queue.takeNext(now: item.scheduledAt))
        queue.setActive(true, now: item.scheduledAt + 1_000)
        // Still inside the normal 30-second tolerance, but the reconnect boundary wins.
        XCTAssertNil(queue.takeNext(now: item.scheduledAt + 2_000))
        let future = reminder("next", start: start + 120_000)
        queue.replace([item, future], now: item.scheduledAt + 2_000)
        XCTAssertEqual(queue.takeNext(now: future.scheduledAt)?.id, future.id)
    }

    func testOverdueDataLoadedWhileActiveIsNotSpoken() {
        let item = reminder()
        var queue = AudioGuidanceQueue()
        queue.setActive(true, now: item.scheduledAt - 10_000)
        queue.replace([item], now: item.scheduledAt + 1)
        XCTAssertNil(queue.takeNext(now: item.scheduledAt + 500))
    }

    func testOffOrInterruptionInvalidatesAnAlreadySelectedChimeSpeechContinuation() {
        let item = reminder()
        var queue = AudioGuidanceQueue()
        queue.replace([item], now: item.scheduledAt - 1_000)
        queue.setActive(true, now: item.scheduledAt - 1_000)
        let generation = queue.generation
        XCTAssertEqual(queue.takeNext(now: item.scheduledAt), item)
        XCTAssertTrue(queue.isCurrent(item, generation: generation, now: item.scheduledAt))
        queue.setActive(false, now: item.scheduledAt + 100)
        XCTAssertFalse(queue.isCurrent(item, generation: generation, now: item.scheduledAt + 200))
        queue.setActive(true, now: item.scheduledAt + 300)
        XCTAssertNil(queue.takeNext(now: item.scheduledAt + 400))
    }

    func testCancellationAndScheduleEditInvalidateOldGeneration() {
        let old = reminder(), moved = reminder(start: start + 600_000, revision: 2)
        var queue = AudioGuidanceQueue()
        queue.replace([old], now: old.scheduledAt - 1_000)
        queue.setActive(true, now: old.scheduledAt - 1_000)
        let generation = queue.generation
        _ = queue.takeNext(now: old.scheduledAt)
        XCTAssertTrue(queue.replace([moved], now: old.scheduledAt + 100))
        XCTAssertFalse(queue.isCurrent(old, generation: generation, now: old.scheduledAt + 200))
        XCTAssertEqual(queue.takeNext(now: moved.scheduledAt), moved)
        let movedGeneration = queue.generation
        queue.replace([], now: moved.scheduledAt + 10)
        XCTAssertFalse(queue.isCurrent(moved, generation: movedGeneration, now: moved.scheduledAt + 20))
    }

    func testReloadDoesNotReplayOrCancelAnUnchangedAnnouncement() {
        let item = reminder()
        var queue = AudioGuidanceQueue()
        queue.replace([item], now: item.scheduledAt - 1_000)
        queue.setActive(true, now: item.scheduledAt - 1_000)
        let generation = queue.generation
        XCTAssertEqual(queue.takeNext(now: item.scheduledAt), item)
        XCTAssertFalse(queue.replace([item, item], now: item.scheduledAt + 100))
        XCTAssertEqual(queue.generation, generation)
        XCTAssertNil(queue.takeNext(now: item.scheduledAt + 500))
        XCTAssertTrue(queue.isCurrent(item, generation: generation, now: item.scheduledAt + 500))
    }

    func testSimultaneousGuidanceUsesStablePriorityAndExpiresInsteadOfBuildingBacklog() {
        let task = reminder("task"), morning = reminder("morning", category: .morning)
        let movement = reminder("movement", category: .movement)
        var queue = AudioGuidanceQueue()
        queue.replace([task, morning, movement], now: task.scheduledAt - 1_000)
        queue.setActive(true, now: task.scheduledAt - 1_000)
        XCTAssertEqual(queue.takeNext(now: task.scheduledAt)?.category, .movement)
        XCTAssertEqual(queue.takeNext(now: task.scheduledAt + 5_000)?.category, .morning)
        XCTAssertNil(queue.takeNext(now: task.expiresAt + 1))
    }

    func testEventOccurrenceIdentityAndAllDayExclusion() {
        var event = MTEvent.make(title: "授業", calendarId: MTCalendar.selfId, start: start, end: start + 3_600_000, now: 1, id: "master")
        let first = EventOccurrence(id: "master@1", masterId: event.id, originalStart: start, event: event,
                                    start: start, end: start + 3_600_000, title: "授業")
        let second = EventOccurrence(id: "master@2", masterId: event.id, originalStart: start + 86_400_000, event: event,
                                     start: start + 86_400_000, end: start + 90_000_000, title: "授業")
        var settings = AudioGuidanceSettings()
        var result = AudioGuidanceSchedule.make(events: [first, second], tasks: [], settings: settings)
        XCTAssertEqual(result.count, 2)
        XCTAssertNotEqual(result[0].id, result[1].id)
        event.extra = .object(["allDay": .bool(true)])
        let allDay = EventOccurrence(id: "all-day", masterId: event.id, originalStart: nil, event: event,
                                    start: start, end: start + 86_400_000, title: "嵐山")
        result = AudioGuidanceSchedule.make(events: [allDay], tasks: [], settings: settings)
        XCTAssertTrue(result.isEmpty)
        settings[.event].enabled = false
        XCTAssertTrue(AudioGuidanceSchedule.make(events: [first], tasks: [], settings: settings).isEmpty)
    }

    func testTaskAdapterUsesTypesActualStatusAndDepartureTimes() {
        var morning = MTTask.make(title: "朝", now: 1, id: "morning")
        morning.plannedStart = start
        morning.extra = .object(["spec": .object(["type": .string("morning")])])
        var cleaning = MTTask.make(title: "浴室の清掃", now: 1, id: "cleaning")
        cleaning.plannedStart = start + 3_600_000
        cleaning.extra = .object(["spec": .object(["type": .string("cleaning")])])
        var travel = MTTask.make(title: "図書館", now: 1, id: "library")
        travel.plannedStart = start + 7_200_000
        travel.extra = .object(["place": .object(["name": .string("図書館")]), "travelMinutes": .number(15)])
        let result = AudioGuidanceSchedule.make(events: [], tasks: [morning, cleaning, travel], settings: .init())
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.first { $0.targetID == "task:morning" }?.category, .morning)
        XCTAssertEqual(result.first { $0.targetID == "task:cleaning" }?.category, .cleaning)
        XCTAssertEqual(result.first { $0.category == .movement }?.startAt, start + 6_300_000)
        morning.status = .running
        cleaning.status = .done
        travel.actualStart = start
        XCTAssertTrue(AudioGuidanceSchedule.make(events: [], tasks: [morning, cleaning, travel], settings: .init()).isEmpty)
    }

    func testTravelPlanAndSpokenTextUseScheduledDataAndLocalTime() {
        let time = DomainTime(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let date = ISO8601DateFormatter().date(from: "2026-11-28T03:05:00Z")!
        let start = time.ms(date)
        var event = MTEvent.make(title: "無印", calendarId: MTCalendar.selfId, start: start, end: start + 3_600_000, now: 1)
        event.extra = TravelPlan.write([TravelLeg(id: "walk", mode: .walk, from: "自宅", to: "職場", departMin: -25, arriveMin: 0)], into: nil)
        let occurrence = EventOccurrence(id: event.id, masterId: event.id, originalStart: nil, event: event,
                                         start: start, end: event.end, title: event.title)
        let result = AudioGuidanceSchedule.make(events: [occurrence], tasks: [], settings: .init())
        XCTAssertEqual(result.first { $0.category == .movement }?.startAt, start - 25 * 60_000)
        let morning = AudioGuidance(targetID: "morning", category: .morning, title: "朝", startAt: start,
                                    revision: 1, leadMinutes: 1, timeZone: "Asia/Tokyo")
        XCTAssertEqual(morning.spokenText(now: start - 60_000), "まもなく朝の準備が始まります。12時05分に開始します。あと1分です。")
    }
}
