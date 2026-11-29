# MyTime iOS v4 — implementation and verification

This change implements the approved v4 guide in the existing SwiftUI app. The motion prototype is a design reference; its HTML/CSS is not embedded in the app.

## User-facing changes

| Area | Behavior |
| --- | --- |
| Calendar + Today | Three native tabs: Calendar, Tasks, Other. Today's next action and belongings status appear in the calendar only when viewing today. Day/week/month/list, search, adding/editing, the optional planning lane, and existing deep links remain available. Legacy Today links/tab values resolve to Calendar. |
| Morning | Events and timed tasks use the same planning formula. Forecasts distinguish observed durations, configured estimates, and unknown steps. One repository transaction records a linked task and preparation completion at the same real timestamp. The successful completion opens an outing-specific belongings check once. |
| Belongings | A shared catalog supplies event/task/workplace/everyday editors. Stable item IDs distinguish identity from names. A draft picker writes associations only on Save. Outing/day checks and recorded names remain separate from the catalog. |
| Cleaning | A connected sample floor plan is explicitly labeled as an example. Rooms link to existing areas, item histories and partial completion. Layout editing preserves those identities, validates walls/entrances and connectivity, and has a list alternative. |
| Audio | A native Audio Center offers category, timing, chime and speech-rate settings. User intent and current output eligibility are separate. Only wired headphones or explicitly confirmed supported output UIDs are eligible. Disconnect, off, calls, interruptions, backgrounding and invalidated schedules discard pending audio. |
| Bottom controls | When Audio Center is enabled, a native tab accessory opens a system sheet by tap or upward drag. The sheet has medium/large detents. Presenting or dismissing it does not change the selected date/tab. |
| Task start and actual time | A start notice plus one bounded missing-start reminder help with forgotten starts. An explicit “already started” editor records a real timestamp. Planned outlines and filled actual spans remain independent, including unplanned work and work across midnight. |

The existing black background, red date, purple class events and timeline structure remain the visual basis. New forms, sheets, lists, toggles and pickers use native SwiftUI; the new controls respect Reduce Motion and Reduce Transparency. The cleaning list is used at accessibility text sizes.

## Data and consistency

- Existing task/event record formats, unknown JSON fields, calendars, operation logs and outbox remain in use.
- `iosBelongingsV4` adds item masters, source links and context-specific checks to settings. Source-local legacy slots receive stable identities; equal names alone do not merge unrelated objects. Migration is repeatable and leaves old event/task JSON intact until an explicit edit.
- Morning runs add optional linkage and handoff fields, so old valid records decode. Corrupt stored data is reported instead of overwritten by an empty template.
- The morning repository coordinates screen, task action, Live Activity and approved ChatGPT transfer operations. A duplicate completion or handoff cannot create a second finish timestamp.
- Cleaning layout is optional for old records. Area/item IDs and historical names survive room and layout changes.
- Failed transactional saves roll back data and do not trigger completion navigation or success feedback.
- Audio device preferences are local to the device. Audio Center does not add notification sounds or background keepalive playback.

### Shared morning calculation

```
preparation end   = anchor start − travel − belongings check − buffer
preparation start = preparation end − preparation estimate
```

For a 10:00 event or task with 10 minutes travel, 2 minutes belongings, 3 minutes buffer and 20 minutes preparation, the reserved preparation is **09:25–09:45**. Moving the anchor to 10:30 changes the same generated reservation to **09:55–10:15**. Manual/fixed and started preparations are protected; unknown estimates, insufficient time and conflicts are surfaced instead of silently inventing a shorter routine. Wake alarms use this same plan.

### Actual time

A task planned for 12:20–12:40, started at 12:24 and finished at 12:49 retains both spans and records 25 minutes of actual work. Running spans end at the current time; paused spans stop at the last recorded interval; completed spans use the actual end. Neither an end prediction nor a missed planned start becomes an actual timestamp.

## Verification

### Observed results (2026-11-29, Japan time)

- Swift 6.2.3 on Linux: **155 tests passed, 0 failures**, including all 19 belongings/cleaning tests. The 45 source/package/test files in the isolated test snapshot matched the working Core files by SHA-256.
- All **81 app and UI-test Swift files passed syntax parsing**. This checks syntax only; it is not an iOS SDK type check.
- `git diff --check` passed.
- **The Xcode build, simulator UI tests and their screenshot review are not yet confirmed.** The GitHub connection required reauthentication before the run results could be retrieved and the final integration changes could be uploaded. Do not treat the workflow or tests below as an observed pass.
- Headphone routing, disconnects during playback, interruptions and lock/unlock remain physical-device checks.

Run shared logic tests:

```sh
swift test --package-path ios/Packages/MyTimeCore
```

Run native verification on a Mac with a supported Xcode:

```sh
xcodebuild -project ios/MyTime.xcodeproj -scheme MyTime \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ios/MyTime.xcodeproj -scheme MyTime \
  -destination 'platform=iOS Simulator,name=<available iPhone>' \
  -parallel-testing-enabled NO -resultBundlePath build/MyTime-v4.xcresult \
  CODE_SIGNING_ALLOWED=NO test
```

The iOS workflow runs both. `MyTimeUITests` checks the three tabs and existing editor routes, captures native calendar/cleaning/audio/control-center screens, and exercises preparation completion into belongings. Debug fixture data requires **both** `-inMemory` and `-v4Fixture`; it never seeds a persistent user store. `-resetTestPreferences` also requires `-inMemory` in a Debug build.

| Acceptance scope | Automated coverage / required follow-up |
| --- | --- |
| UI-01–03 | UI tests are configured to capture native screenshots and exercise tabs/editors; run them, inspect screenshots on small/large phones, and check VoiceOver, large text and display reductions. |
| MR-01–04 | `MorningAutoTests`, `MorningLifecycleTests`, `MorningTransferTests`; morning-to-belongings UI test. |
| BG-01–02 | `BelongingsAndCleaningV4Tests`: identity, migration, rename, history, cancellation, context reset, rollback. |
| CL-01–02 | Same suite: connected layout validation, old decoding, per-room partial completion, other-room preservation and history. Native map screenshot. |
| AU-01–04 | `AudioGuidanceTests`; physical route/interruption/background tests remain explicit device checks. |
| CC-01 | Native control-center presentation/dismissal UI test; swipe/Home gesture coexistence requires hands-on inspection. |
| TK-01–02 | `TaskExperienceTests`: independent planned/actual spans, correction, pause preservation, midnight and reminder identity. |
| DT-01 | Failure-injecting stores, repeated migration/completion/claim tests and transfer compatibility tests. |

Passing a Swift parser is not an iOS SDK build. Passing pure route policy tests is not proof of acoustic behavior on real headphones. See [Audio Center validation](audio-center-validation.md) for the supported foreground behavior and the unperformed hardware checks.

## Release boundary

This branch is implementation work for review. It does not publish an App Store build, replace an installed iPhone app, or deploy the web application. Before release, inspect the native screenshots and test Bluetooth/wired disconnects during both chime and speech, calls, permission refusal, lock/unlock, persistence across relaunch and large accessibility text on the intended devices.
