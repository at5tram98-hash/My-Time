import Foundation
import Observation
import AVFoundation
import CallKit
import UIKit
import MyTimeCore

/// 音声案内。アプリを開いている間に加えて、設定「画面を閉じても案内する」（既定オン）のときは、
/// 画面ロック・ほかのアプリの間も続ける（次の案内がある間だけ、無音の音で起きたままにする）。
/// 出力の保護（確認済みのイヤホン・通話中は止める）は前面と同じ。
@MainActor
@Observable
final class AudioCenter: NSObject {
    private(set) var settings: AudioGuidanceSettings
    private(set) var routeName = "イヤホン未接続"
    private(set) var routeAssessment: AudioRouteAssessment = .unavailable
    private(set) var currentAnnouncement: AudioGuidance?
    private(set) var nextAnnouncement: AudioGuidance?
    private(set) var isForeground = false
    private(set) var isInterrupted = false
    private(set) var isCallActive = false
    private(set) var needsResume = false
    private(set) var playbackError: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let preferenceKey = "mytime.audioCenter.v1"
    @ObservationIgnored private var session = AVAudioSession.sharedInstance()
    @ObservationIgnored private var speech = AVSpeechSynthesizer()
    @ObservationIgnored private let callObserver = CXCallObserver()
    @ObservationIgnored private var chimePlayer: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var playbackTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var outputs: [AudioOutput] = []
    @ObservationIgnored private var events: [EventOccurrence] = []
    @ObservationIgnored private var tasks: [MTTask] = []
    @ObservationIgnored private var queue = AudioGuidanceQueue()
    @ObservationIgnored private var utteranceID: ObjectIdentifier?
    @ObservationIgnored private var ownsSession = false { didSet { Self.sessionInUse = ownsSession } }
    /// 音声案内が音のセッションを使っている間（My Clock などが途中で閉じて案内を切らないように見る）
    private(set) static var sessionInUse = false
    /// 画面を閉じたあとも案内を続けている（無音の音でアプリを起こしたまま）
    private(set) var isBackgroundGuiding = false
    @ObservationIgnored private var keepAlive: AVAudioPlayer?

    var isEnabled: Bool { settings.enabled }
    /// タブバーの上の小さな表示を出すか：音声案内をオンにしていて、イヤホンなどがつながっているときだけ（いつも出さない）
    var showsAccessory: Bool { isEnabled && routeAssessment != .unavailable }
    var canPlay: Bool {
        AudioRoutePolicy.permitsGuidance(enabled: isEnabled, foreground: isForeground || isBackgroundGuiding, route: routeAssessment,
                                        interrupted: isInterrupted, callActive: isCallActive,
                                        needsResume: needsResume, hasError: playbackError != nil)
    }

    var statusText: String {
        if !isEnabled { return "音声案内はオフ" }
        if isCallActive { return "通話中のため一時停止中" }
        if isInterrupted { return "通話などにより一時停止中" }
        if needsResume { return "音声案内の再開を待っています" }
        if playbackError != nil { return "音声案内を開始できませんでした" }
        switch routeAssessment {
        case .unavailable: return "イヤホンの接続を待っています"
        case .needsHeadphoneConfirmation: return "接続先の確認が必要です"
        case .available:
            if !isForeground && !isBackgroundGuiding { return Prefs.bool(Prefs.audioLockScreen, true) ? "次の案内を待っています" : "MyTime を開いている間に案内します" }
            return currentAnnouncement == nil ? "次の案内を待っています" : "案内中"
        }
    }

    var routeExplanation: String {
        switch routeAssessment {
        case .available: return "この接続先へ音声を案内します。接続が切り替わると、再生中の案内は停止します。"
        case .needsHeadphoneConfirmation:
            return "この出力先がイヤホンかどうかは自動判定できません。イヤホンであることを確認した場合だけ、この接続先で音声案内を使えます。"
        case .unavailable:
            return "音声案内にはイヤホンが必要です。iPhone のスピーカー、AirPlay、車載出力では再生しません。"
        }
    }

    var canConfirmCurrentHeadphones: Bool { routeAssessment == .needsHeadphoneConfirmation }
    var currentOutputUIDs: Set<String> { Set(outputs.map(\.uid)) }
    var canForgetCurrentHeadphones: Bool {
        outputs.contains { $0.kind.permitsHeadphoneConfirmation && settings.confirmedHeadphoneUIDs.contains($0.uid) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "mytime.audioCenter.v1"),
           let saved = try? JSONDecoder().decode(AudioGuidanceSettings.self, from: data) {
            settings = saved
        } else {
            settings = AudioGuidanceSettings() // Missing/corrupt settings fail closed, never enable audio.
        }
        super.init()
        callObserver.setDelegate(self, queue: .main)
        isCallActive = callObserver.calls.contains { !$0.hasEnded }
        configureSynthesizer()
        readRoute()
        observeAudioSession()
    }

    deinit {
        ticker?.cancel()
        playbackTask?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Call after AppModel.reload with the user's expanded occurrences, never with demo data.
    func replaceSchedule(events: [EventOccurrence], tasks: [MTTask]) {
        self.events = events
        self.tasks = tasks
        let candidates = AudioGuidanceSchedule.make(events: events, tasks: tasks, settings: settings)
        if queue.replace(candidates, now: now) { cancelPlayback() }
        updateAvailability()
        refreshNext()
    }

    /// 前面かどうか。画面を閉じたときは、設定がオンで次の案内があれば、ロック中も続ける
    func setForeground(_ foreground: Bool) {
        guard isForeground != foreground else { return }
        isForeground = foreground
        if foreground {
            endBackgroundGuiding()
            queue.invalidate(now: now)
            cancelPlayback()
            readRoute()
            startTicker()
        } else if settings.enabled && Prefs.bool(Prefs.audioLockScreen, true) && routeAssessment == .available
                    && queue.next(after: now) != nil {
            // 案内中のひとことは切らずに続ける。無音の音でアプリを起こしたままにする
            beginBackgroundGuiding()
            startTicker()
        } else {
            queue.invalidate(now: now)
            cancelPlayback()
            ticker?.cancel()
            ticker = nil
        }
        updateAvailability()
    }

    private func beginBackgroundGuiding() {
        guard !isBackgroundGuiding else { return }
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silenceData)
            player.numberOfLoops = -1
            player.volume = 0
            player.play()
            keepAlive = player
            isBackgroundGuiding = true
            ownsSession = true
        } catch {
            keepAlive = nil
            isBackgroundGuiding = false
        }
    }

    private func endBackgroundGuiding() {
        guard isBackgroundGuiding || keepAlive != nil else { return }
        keepAlive?.stop()
        keepAlive = nil
        isBackgroundGuiding = false
        if currentAnnouncement == nil { releaseSession() }
    }

    func setEnabled(_ enabled: Bool) {
        guard settings.enabled != enabled else { return }
        settings.enabled = enabled
        // Turning back on is also an explicit retry, but never resumes an interrupted utterance.
        if enabled && !isInterrupted { needsResume = false; playbackError = nil }
        savePreferences()
        queue.invalidate(now: now)
        cancelPlayback()
        readRoute()
        updateAvailability()
    }

    func setCategory(_ category: AudioGuidanceCategory, preferences: AudioCategorySettings) {
        guard settings[category] != preferences.sanitized else { return }
        settings[category] = preferences
        savePreferences()
        // Even a chime/rate-only edit must invalidate the already captured playback options.
        queue.invalidate(now: now)
        cancelPlayback()
        replaceSchedule(events: events, tasks: tasks)
    }

    /// Confirmation is scoped to the actual UID, not its user-editable display name.
    func confirmCurrentHeadphones(expectedUIDs: Set<String>) {
        readRoute()
        // The route may change while a confirmation sheet is open. Never approve that new device.
        guard routeAssessment == .needsHeadphoneConfirmation, currentOutputUIDs == expectedUIDs else { return }
        for output in outputs where output.kind.permitsHeadphoneConfirmation && !output.uid.isEmpty {
            settings.confirmedHeadphoneUIDs.insert(output.uid)
        }
        savePreferences()
        queue.invalidate(now: now)
        cancelPlayback()
        readRoute()
        updateAvailability()
    }

    func forgetCurrentHeadphones() {
        for output in outputs { settings.confirmedHeadphoneUIDs.remove(output.uid) }
        savePreferences()
        queue.invalidate(now: now)
        cancelPlayback()
        readRoute()
        updateAvailability()
    }

    func resumeAfterInterruption() {
        guard !isInterrupted else { return }
        needsResume = false
        playbackError = nil
        queue.invalidate(now: now)
        cancelPlayback()
        readRoute()
        updateAvailability()
    }

    /// Stops the current guidance and discards reminders already due. Future guidance stays enabled.
    func stop() {
        queue.invalidate(now: now)
        cancelPlayback()
        refreshNext()
    }

    private var now: EpochMs { EpochMs(Date().timeIntervalSince1970 * 1_000) }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: preferenceKey) }
    }

    private func configureSynthesizer() {
        speech.usesApplicationAudioSession = true
        speech.delegate = self
    }

    private func readRoute() {
        outputs = Self.describe(session.currentRoute)
        routeName = outputs.isEmpty ? "イヤホン未接続" : outputs.map(\.name).joined(separator: "、")
        routeAssessment = AudioRoutePolicy.assess(outputs, confirmedUIDs: settings.confirmedHeadphoneUIDs)
    }

    private static func describe(_ route: AVAudioSessionRouteDescription) -> [AudioOutput] {
        route.outputs.map { port in
            let kind: AudioOutputKind
            switch port.portType {
            case .headphones: kind = .headphones
            case .bluetoothA2DP: kind = .bluetoothA2DP
            case .bluetoothHFP: kind = .bluetoothHFP
            case .bluetoothLE: kind = .bluetoothLE
            case .usbAudio: kind = .usbAudio
            case .builtInSpeaker: kind = .speaker
            case .builtInReceiver: kind = .receiver
            case .carAudio: kind = .carAudio
            case .airPlay: kind = .airPlay
            default: kind = .other
            }
            return AudioOutput(uid: port.uid, name: port.portName, kind: kind)
        }
    }

    private func updateAvailability() {
        let wasActive = queue.isActive
        queue.setActive(canPlay, now: now)
        if wasActive && !queue.isActive { cancelPlayback() }
        refreshNext()
    }

    private func refreshNext() { nextAnnouncement = queue.next(after: now) }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    private func tick() {
        // 画面を閉じて案内している間：もう案内がない・イヤホンが外れた・オフにしたら、起こしたままをやめる
        if isBackgroundGuiding && currentAnnouncement == nil &&
            (!settings.enabled || routeAssessment != .available || queue.next(after: now) == nil) {
            endBackgroundGuiding()
            ticker?.cancel()
            ticker = nil
            return
        }
        // Route notifications are the primary guard; polling also catches missed/coalesced updates.
        if Self.describe(session.currentRoute) != outputs { routeChanged() }
        refreshCallActivity()
        refreshNext()
        guard canPlay, currentAnnouncement == nil, let announcement = queue.takeNext(now: now) else { return }
        play(announcement, generation: queue.generation)
    }

    /// Recheck before *each* sound, and again after activation (which itself can reroute audio).
    private func playbackAllowed(_ announcement: AudioGuidance, generation: UInt64) -> Bool {
        // An inactive audio session may not receive a call's initial interruption notification.
        refreshCallActivity()
        let actual = Self.describe(session.currentRoute)
        guard actual == outputs else { routeChanged(); return false }
        return canPlay && AudioRoutePolicy.assess(actual, confirmedUIDs: settings.confirmedHeadphoneUIDs) == .available &&
            queue.isCurrent(announcement, generation: generation, now: now)
    }

    /// 朝の工程名など、その場のひとことを読み上げる。予定の案内と同じ出力の保護を通す
    /// （音声案内オフ・イヤホン未接続・未確認の機器・通話中・バックグラウンドでは話さない）。
    /// 接続が変わると cancelPlayback で止まる。予定の案内を再生中なら割り込まない
    @discardableResult
    func speakNow(_ text: String, rate: Float? = nil) -> Bool {
        refreshCallActivity()
        let actual = Self.describe(session.currentRoute)
        if actual != outputs { routeChanged() }
        guard canPlay, currentAnnouncement == nil, playbackTask == nil,
              AudioRoutePolicy.assess(actual, confirmedUIDs: settings.confirmedHeadphoneUIDs) == .available else { return false }
        do {
            try session.setCategory(.playback, mode: .voicePrompt,
                                    options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
            ownsSession = true
        } catch { releaseSession(); return false }
        speech.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        u.rate = rate ?? AVSpeechUtteranceDefaultSpeechRate * 1.05
        utteranceID = ObjectIdentifier(u)
        speech.speak(u)
        return true
    }

    private func play(_ announcement: AudioGuidance, generation: UInt64) {
        currentAnnouncement = announcement
        let options = settings[announcement.category]
        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard self.playbackAllowed(announcement, generation: generation) else {
                    self.finish(generation: generation); return
                }
                try self.session.setCategory(.playback, mode: .voicePrompt,
                                             options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
                guard !Task.isCancelled, self.playbackAllowed(announcement, generation: generation) else {
                    self.finish(generation: generation); return
                }
                try self.session.setActive(true)
                self.ownsSession = true
                guard !Task.isCancelled, self.playbackAllowed(announcement, generation: generation) else {
                    // No suspension occurred since activation, so no newer playback can own this session.
                    self.releaseSession()
                    self.finish(generation: generation); return
                }
                if options.chime {
                    let player = try AVAudioPlayer(data: Self.chimeData)
                    player.volume = 0.35
                    player.prepareToPlay()
                    self.chimePlayer = player
                    guard self.playbackAllowed(announcement, generation: generation), player.play() else {
                        self.finish(generation: generation); return
                    }
                    try await Task.sleep(for: .milliseconds(460))
                    guard !Task.isCancelled, self.playbackAllowed(announcement, generation: generation) else {
                        self.finish(generation: generation); return
                    }
                    player.stop()
                    self.chimePlayer = nil
                }
                // Never queue multiple utterances inside AVSpeechSynthesizer. The pure queue owns order.
                guard !Task.isCancelled, self.playbackAllowed(announcement, generation: generation) else {
                    self.finish(generation: generation); return
                }
                let utterance = AVSpeechUtterance(string: announcement.spokenText(now: self.now))
                utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
                utterance.rate = Float(options.speechRate)
                self.utteranceID = ObjectIdentifier(utterance)
                self.speech.speak(utterance)
            } catch is CancellationError {
                self.finish(generation: generation)
            } catch {
                guard generation == self.queue.generation else { return }
                self.playbackError = "音声を開始できませんでした。接続先を確認して再開してください。"
                self.queue.invalidate(now: self.now)
                self.cancelPlayback()
                self.updateAvailability()
            }
        }
    }

    private func finish(generation: UInt64) {
        guard generation == queue.generation else { return }
        utteranceID = nil
        currentAnnouncement = nil
        chimePlayer?.stop()
        chimePlayer = nil
        playbackTask = nil
        releaseSession()
        refreshNext()
    }

    private func cancelPlayback() {
        // Clear identity before stopSpeaking: a delayed didCancel must not finish a newer utterance.
        utteranceID = nil
        playbackTask?.cancel()
        playbackTask = nil
        chimePlayer?.stop()
        chimePlayer = nil
        speech.stopSpeaking(at: .immediate)
        currentAnnouncement = nil
        releaseSession()
    }

    private func releaseSession() {
        guard ownsSession else { return }
        // 画面を閉じて案内している間は、無音の音を続けるためにセッションを閉じない（混ぜて鳴らす設定に戻す）
        if isBackgroundGuiding {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            return
        }
        ownsSession = false
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func routeChanged() {
        queue.invalidate(now: now)
        cancelPlayback()
        readRoute()
        updateAvailability()
    }

    private func refreshCallActivity() {
        let active = callObserver.calls.contains { !$0.hasEnded }
        guard active != isCallActive else { return }
        isCallActive = active
        queue.invalidate(now: now)
        cancelPlayback()
        updateAvailability()
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        // The explicit main queue makes stopping synchronous with delivery, without an extra Task hop.
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                let actual = Self.describe(self.session.currentRoute)
                // Setting our own category can notify without changing outputs. Do not cancel that activation.
                if reason == .categoryChange && actual == self.outputs { return }
                self.routeChanged()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                if type == .began {
                    self.isInterrupted = true
                    self.needsResume = false
                } else if type == .ended {
                    self.isInterrupted = false
                    let options = AVAudioSession.InterruptionOptions(rawValue: notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    self.needsResume = !options.contains(.shouldResume)
                } else { return }
                self.queue.invalidate(now: self.now)
                self.cancelPlayback()
                self.readRoute()
                self.updateAvailability()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsResume = true
                self.queue.invalidate(now: self.now)
                self.cancelPlayback()
                self.updateAvailability()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.queue.invalidate(now: self.now)
                self.cancelPlayback()
                self.session = AVAudioSession.sharedInstance()
                self.speech = AVSpeechSynthesizer()
                self.configureSynthesizer()
                self.needsResume = true
                self.readRoute()
                self.updateAvailability()
            }
        })
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setForeground(false) }
        })
    }

    /// 1秒の無音（くり返して鳴らし、画面ロック中もアプリを起こしておく）
    private static let silenceData: Data = {
        let sampleRate = 8_000
        let pcm = Data(count: sampleRate * 2)
        var wav = Data()
        func word(_ value: UInt16) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        func dword(_ value: UInt32) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8); dword(UInt32(36 + pcm.count)); wav.append(contentsOf: "WAVEfmt ".utf8)
        dword(16); word(1); word(1); dword(UInt32(sampleRate)); dword(UInt32(sampleRate * 2)); word(2); word(16)
        wav.append(contentsOf: "data".utf8); dword(UInt32(pcm.count)); wav.append(pcm)
        return wav
    }()

    // A quiet two-note PCM chime. AVAudioPlayer shares the guarded session; AudioServices does not.
    private static let chimeData: Data = {
        let sampleRate = 24_000, frames = 10_080 // 0.42 seconds
        var pcm = Data(capacity: frames * 2)
        for frame in 0..<frames {
            let t = Double(frame) / Double(sampleRate)
            let noteTime = t < 0.18 ? t : t - 0.20
            let frequency = t < 0.18 ? 784.0 : 1_046.5
            let envelope = noteTime < 0 ? 0 : min(1, noteTime / 0.008) * exp(-noteTime * 18)
            let sample = Int16(sin(2 * .pi * frequency * max(0, noteTime)) * envelope * 8_000)
            var little = sample.littleEndian
            withUnsafeBytes(of: &little) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func word(_ value: UInt16) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        func dword(_ value: UInt32) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8); dword(UInt32(36 + pcm.count)); wav.append(contentsOf: "WAVEfmt ".utf8)
        dword(16); word(1); word(1); dword(UInt32(sampleRate)); dword(UInt32(sampleRate * 2)); word(2); word(16)
        wav.append(contentsOf: "data".utf8); dword(UInt32(pcm.count)); wav.append(pcm)
        return wav
    }()
}

extension AudioCenter: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let completion = AudioSpeechCompletion(utterance: utterance)
        Task { @MainActor [weak self] in
            guard let self, self.utteranceID == ObjectIdentifier(completion.utterance) else { return }
            self.finish(generation: self.queue.generation)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let completion = AudioSpeechCompletion(utterance: utterance)
        Task { @MainActor [weak self] in
            guard let self, self.utteranceID == ObjectIdentifier(completion.utterance) else { return }
            self.finish(generation: self.queue.generation)
        }
    }
}

extension AudioCenter: CXCallObserverDelegate {
    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        // setDelegate explicitly requested DispatchQueue.main.
        MainActor.assumeIsolated { refreshCallActivity() }
    }
}

/// Only reference identity crosses the delegate boundary; no mutable utterance properties are read.
/// Retaining it until the main-actor callback also prevents recycled ObjectIdentifier values.
private struct AudioSpeechCompletion: @unchecked Sendable {
    let utterance: AVSpeechUtterance
}
