import SwiftUI
import MyTimeCore

/// Sheet content. Its presenter owns NavigationStack and dismissal, leaving calendar selection intact.
struct AudioControlCenterView: View {
    @Bindable var audio: AudioCenter

    var body: some View {
        Form {
            // 見出し：状態の丸と、いまの状態（ChatGPT・朝の画面と同じ形）
            Section {
                VStack(spacing: 10) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.green, Color(hex: "#1F9D55")], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: audio.currentAnnouncement != nil ? "waveform" : "headphones")
                            .font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: audio.currentAnnouncement != nil)
                    }
                    .frame(width: 64, height: 64)
                    .opacity(audio.isEnabled ? 1 : 0.45)
                    Text("音声案内").font(.title3.weight(.bold))
                    Text(audio.statusText).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("audio.status")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section {
                AudioEnabledToggle(audio: audio)
            }

            AudioRouteSection(audio: audio)

            Section("音声案内") {
                if let current = audio.currentAnnouncement {
                    AudioAnnouncementRow(announcement: current, isCurrent: true)
                    Button("現在の案内を停止", systemImage: "stop.fill") { audio.stop() }
                } else if let next = audio.nextAnnouncement {
                    AudioAnnouncementRow(announcement: next, isCurrent: false)
                } else {
                    Label("これからの案内はありません", systemImage: "calendar.badge.clock")
                        .foregroundStyle(.secondary)
                }
                AudioResumeRow(audio: audio)
            }

            Section {
                NavigationLink {
                    AudioCenterSettingsView(audio: audio)
                } label: {
                    Label("音声案内をカスタマイズ", systemImage: "slider.horizontal.3")
                }
            } footer: {
                Text("MyTime を開いている間に、イヤホンへ案内します。ロック中やほかのアプリの使用中は停止し、戻った後の新しい案内から再開します。")
            }
        }
        .navigationTitle("音声案内")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("audio.controlCenter")
    }
}

struct AudioCenterSettingsView: View {
    @Bindable var audio: AudioCenter
    @AppStorage(Prefs.audioLockScreen) private var lockScreen = true
    @AppStorage(Prefs.notifyChime) private var notifyChime = true

    var body: some View {
        Form {
            Section {
                AudioEnabledToggle(audio: audio)
                Text(audio.statusText).font(.subheadline).foregroundStyle(.secondary)
                AudioResumeRow(audio: audio)
            } footer: {
                Text("オンの設定とイヤホンの接続は別々に管理されます。接続が外れても設定は保持され、音声は停止します。")
            }

            AudioRouteSection(audio: audio)

            Section("案内する内容") {
                ForEach(AudioGuidanceCategory.allCases, id: \.self) { category in
                    NavigationLink {
                        AudioCategorySettingsView(audio: audio, category: category)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(category.title, systemImage: category.audioSymbol)
                            Text(categorySummary(category))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                    .accessibilityIdentifier("audio.category.\(category.rawValue)")
                }
            }

            Section {
                Toggle(isOn: $lockScreen) {
                    Label("画面を閉じても案内する", systemImage: "lock.iphone")
                }
                Toggle(isOn: $notifyChime) {
                    Label("通知をチャイムの音で", systemImage: "bell.badge.waveform")
                }
            } header: {
                Text("ロック中の音")
            } footer: {
                Text("画面を閉じても、ロック中・ほかのアプリを使っている間も、確認済みのイヤホンで案内を続けます（次の案内がある間だけ）。アプリを終了しているときは、予定・朝・チェックポイントの通知がチャイムの音で鳴ります。")
            }
        }
        .navigationTitle("Audio Center")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("audio.settings")
    }

    private func categorySummary(_ category: AudioGuidanceCategory) -> String {
        let settings = audio.settings[category]
        guard settings.enabled else { return "オフ" }
        let timing = settings.leadMinutes == 0 ? "開始時刻" : "開始の\(settings.leadMinutes)分前"
        return timing + (settings.chime ? "・チャイムあり" : "・チャイムなし")
    }
}

private struct AudioEnabledToggle: View {
    @Bindable var audio: AudioCenter
    var body: some View {
        Toggle(isOn: Binding(get: { audio.isEnabled }, set: { audio.setEnabled($0) })) {
            Label("音声案内", systemImage: "headphones")
        }
        .accessibilityHint("イヤホン接続時に、予定やタスクの開始を音声で案内します")
        .accessibilityIdentifier("audio.enabled")
    }
}

private struct AudioRouteSection: View {
    @Bindable var audio: AudioCenter
    @State private var showingConfirmation = false
    @State private var confirmationUIDs = Set<String>()
    @State private var confirmationName = ""

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 7) {
                Label(audio.routeName, systemImage: audio.routeAssessment == .available ? "headphones" : "speaker.slash")
                    .font(.body.weight(.medium))
                Text(audio.routeExplanation).font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("audio.route")

            if audio.canConfirmCurrentHeadphones {
                Button("この接続先を確認する") {
                    confirmationUIDs = audio.currentOutputUIDs
                    confirmationName = audio.routeName
                    showingConfirmation = true
                }
                .accessibilityIdentifier("audio.confirmHeadphones")
            }
            if audio.canForgetCurrentHeadphones {
                Button("この接続先の確認を解除", role: .destructive) { audio.forgetCurrentHeadphones() }
            }
        } header: {
            Text("接続先")
        } footer: {
            if audio.canConfirmCurrentHeadphones || audio.canForgetCurrentHeadphones {
                Text("Bluetooth や USB の接続先は、イヤホンと確認した機器ごとに保存されます。名前だけでイヤホンとは判定しません。")
            }
        }
        .confirmationDialog("イヤホンであることを確認", isPresented: $showingConfirmation, titleVisibility: .visible) {
            Button("イヤホンとして登録") { audio.confirmCurrentHeadphones(expectedUIDs: confirmationUIDs) }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("「\(confirmationName)」がイヤホンであることを確認してください。スピーカーや車載機は登録しないでください。")
        }
    }
}

private struct AudioResumeRow: View {
    @Bindable var audio: AudioCenter
    var body: some View {
        if let error = audio.playbackError {
            Text(error).font(.footnote).foregroundStyle(.secondary)
        }
        if audio.needsResume || audio.playbackError != nil {
            Button("音声案内を再開", systemImage: "play.fill") { audio.resumeAfterInterruption() }
                .disabled(audio.isInterrupted || !audio.isEnabled)
                .accessibilityIdentifier("audio.resume")
        }
    }
}

private struct AudioAnnouncementRow: View {
    let announcement: AudioGuidance
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(isCurrent ? "案内中・\(announcement.category.title)" : "次の案内・\(announcement.category.title)",
                  systemImage: announcement.category.audioSymbol)
                .font(.caption).foregroundStyle(.secondary)
            Text(announcement.title).font(.body.weight(.medium))
            Text("\(clock(announcement.scheduledAt))に案内・開始 \(clock(announcement.startAt))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func clock(_ ms: EpochMs) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = TimeZone(identifier: announcement.timeZone) ?? .current
        formatter.dateFormat = "M/d H:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1_000))
    }
}

private struct AudioCategorySettingsView: View {
    @Bindable var audio: AudioCenter
    let category: AudioGuidanceCategory

    var body: some View {
        Form {
            Section {
                Toggle("\(category.title)を案内", isOn: binding(\.enabled))
                    .accessibilityIdentifier("audio.categoryEnabled.\(category.rawValue)")
            }
            Section("タイミング") {
                Stepper(value: binding(\.leadMinutes), in: 0...30) {
                    Text(audio.settings[category].leadMinutes == 0 ? "開始時刻に案内" : "開始の\(audio.settings[category].leadMinutes)分前")
                }
                .accessibilityIdentifier("audio.lead.\(category.rawValue)")
            }
            .disabled(!audio.settings[category].enabled)

            Section("声とチャイム") {
                Toggle("案内前のチャイム", isOn: binding(\.chime))
                VStack(alignment: .leading, spacing: 12) {
                    Text("読み上げ速度")
                    Slider(value: binding(\.speechRate), in: 0.35...0.65, step: 0.05) {
                        Text("読み上げ速度")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise")
                    } maximumValueLabel: {
                        Image(systemName: "hare")
                    }
                    .accessibilityValue(speedDescription)
                    Text(speedDescription).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            .disabled(!audio.settings[category].enabled)

            // この速さで試す（接続先の保護を通る。予定の案内の履歴は変えない）
            Section {
                Button("この速さで試す", systemImage: "play.circle") {
                    audio.speakNow("\(category.title)の案内は、この速さで読み上げます", rate: Float(audio.settings[category].speechRate))
                }
                .disabled(!audio.canPlay || !audio.settings[category].enabled)
            } footer: {
                Text(audio.canPlay ? "いまつながっている接続先で、短い文を読み上げます。" : "試せません：\(audio.statusText)")
            }

            Section {
                Text("同じ時刻の案内は、移動、朝、予定、清掃、タスクの順で一つずつ案内します。案内予定から30秒を過ぎた内容は読み上げません。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(category.title + "の音声案内")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AudioCategorySettings, Value>) -> Binding<Value> {
        Binding(get: { audio.settings[category][keyPath: keyPath] }, set: { value in
            var preferences = audio.settings[category]
            preferences[keyPath: keyPath] = value
            audio.setCategory(category, preferences: preferences)
        })
    }

    private var speedDescription: String {
        let speed = audio.settings[category].speechRate
        if speed < 0.45 { return "ゆっくり" }
        if speed > 0.55 { return "速く" }
        return "標準"
    }
}

private extension AudioGuidanceCategory {
    var audioSymbol: String {
        switch self {
        case .morning: return "sunrise"
        case .movement: return "figure.walk"
        case .cleaning: return "bubbles.and.sparkles"
        case .event: return "calendar"
        case .task: return "checklist"
        }
    }
}
