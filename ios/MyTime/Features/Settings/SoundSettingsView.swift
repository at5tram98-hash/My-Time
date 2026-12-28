import SwiftUI
import MyTimeCore

/// 音：音色を選ぶ → 場面ごとの音 → 操作の音。どれも押すとその場で聞ける
struct SoundSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SoundBox.toneKey) private var toneRaw = SoundTone.glass.rawValue
    @AppStorage(Prefs.notifyChime) private var enabled = true
    @AppStorage(SoundBox.effectsKey) private var effects = true
    @AppStorage(Prefs.alarmsFollowSilent) private var followsSilent = true
    @AppStorage(Prefs.wakeBreaksSilent) private var wakeBreaks = true
    @State private var playing: SoundTone?
    @State private var scenes: [String: String] = [:]
    /// 起床を消音モードで鳴らすのに、アラームの許可が足りない
    @State private var needsPermission = false

    private var tone: SoundTone { SoundTone(rawValue: toneRaw) ?? .glass }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $enabled) { Label("MyTime の音で知らせる", systemImage: "bell.badge.waveform") }
            } footer: { Text("オフのときは iPhone の標準の音で知らせます。") }
            Section {
                Toggle(isOn: $followsSilent.animation(.snappy)) { Label("消音モードではすべて鳴らさない", systemImage: "bell.slash.fill") }
                    .accessibilityIdentifier("sound.followsSilent")
                if followsSilent {
                    Toggle(isOn: $wakeBreaks) { Label("起床だけは鳴らす", systemImage: "sunrise.fill") }
                        .accessibilityIdentifier("sound.wakeBreaks")
                }
                if needsPermission {
                    Button("アラームを許可する") {
                        // 一度断ったあとは、もう聞けない。設定アプリを開く
                        if AlarmService.stateText == "許可されていません", let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        else { changed(ask: true) }
                    }
                }
            } footer: {
                Text(silentNote)
            }
            Section("音色") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(SoundTone.allCases) { toneCard($0) }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)
            ForEach(SoundScene.Group.allCases, id: \.self) { g in
                Section {
                    ForEach(SoundScene.allCases.filter { $0.group == g }) { row($0) }
                } header: { Text(g.rawValue) } footer: {
                    if g == .morning { Text("起床の本番は、起きやすいように iPhone のアラーム音で鳴らします。ここで起床の音色を選ぶと、本番もその音になります。") }
                }
            }
            Section {
                Toggle(isOn: $effects) { Label("操作の音", systemImage: "hand.tap.fill") }
                if effects {
                    NavigationLink { SoundEffectsList(tone: tone) } label: { Text("操作の音を聞く") }
                }
            } footer: { Text("始める・完了・次の工程・元に戻すなどで短く鳴ります。マナーモードのときは鳴りません。") }
        }
        .navigationTitle("音")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { scenes = SoundBox.choice.scenes; needsPermission = TaskAlarms.needsPermission }
        .onChange(of: scenePhase) { needsPermission = TaskAlarms.needsPermission }
        .onDisappear { SoundPreview.stop() }
        .onChange(of: enabled) { _, _ in model.scheduleNotifications() }
        .onChange(of: followsSilent) { _, on in changed(ask: !on) }
        .onChange(of: wakeBreaks) { _, on in changed(ask: on) }
        .onChange(of: toneRaw) { _, _ in model.scheduleNotifications() }
        .sensoryFeedback(.selection, trigger: toneRaw)
    }

    /// 消音モードのときに何が鳴るか
    private var silentNote: String {
        if followsSilent && !wakeBreaks { return "アラームも数え下げも消音モードでは鳴りません。起床も鳴らないので、寝る前に消音を切るか「起床だけは鳴らす」をオンにしてください。" }
        if !TaskAlarms.available { return "この iOS では、起床もアラームも消音モードでは鳴りません（iOS 26 以降で鳴ります）。" }
        if needsPermission { return "許可するまでは通知の音で知らせるので、起床も消音モードでは鳴りません。" }
        return followsSilent ? "起床のほかは、アラームも数え下げも消音モードでは鳴りません。" : "アラームは時計アプリと同じで、消音モードやおやすみモードでも鳴ります。"
    }

    /// 鳴らし方を変えたら、アラームと通知を予約し直す（本物のアラームを使うときは許可も）
    private func changed(ask: Bool) {
        Task {
            if ask { _ = await TaskAlarms.requestAuthorization() }
            needsPermission = TaskAlarms.needsPermission
            model.scheduleNotifications()
        }
    }

    private func toneCard(_ t: SoundTone) -> some View {
        let on = t == tone
        return Button {
            toneRaw = t.rawValue
            SoundPreview.play(SoundChoice.file(t, SoundScene.start.rawValue))
            playing = t
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: t.symbol).font(.title3.weight(.semibold))
                        .symbolEffect(.bounce, value: playing == t && on)
                    Spacer()
                    if on { Image(systemName: "checkmark.circle.fill").transition(.scale.combined(with: .opacity)) }
                }
                Text(t.label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(t.note).font(.caption).foregroundStyle(on ? Color.white.opacity(0.85) : .secondary)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .foregroundStyle(on ? Color.white : .primary)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .animation(Motion.pop, value: on)
        .accessibilityIdentifier("sound.tone.\(t.rawValue)")
    }

    /// 左を押すと試聴、右で場面だけの音色に替える
    private func row(_ s: SoundScene) -> some View {
        HStack(spacing: 12) {
            Button { listen(s) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
                    Text(s.label).foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sound.scene.\(s.rawValue)")
            Menu {
                Picker(s.label, selection: Binding(get: { scenes[s.rawValue] ?? "" }, set: { v in
                    scenes[s.rawValue] = v.isEmpty ? nil : v
                    SoundBox.set(s, v.isEmpty ? nil : v)
                    model.scheduleNotifications()
                    listen(s)
                })) {
                    Text("全体に合わせる").tag("")
                    ForEach(SoundTone.allCases) { Text($0.label).tag($0.rawValue) }
                    Text("iPhone の標準").tag(SoundChoice.standardValue)
                    // 起床と、起きたかの確認は無音にできない（鳴らないアラームにしない）
                    if s != .wake && s != .wakecheck { Text("鳴らさない").tag(SoundChoice.silentValue) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(value(s)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 32)
    }

    private func value(_ s: SoundScene) -> String {
        switch scenes[s.rawValue] {
        case nil: return "全体"
        case SoundChoice.standardValue?: return "標準"
        case SoundChoice.silentValue?: return "なし"
        case let v?: return SoundTone(rawValue: v)?.label ?? "全体"
        }
    }

    private func listen(_ s: SoundScene) {
        switch SoundBox.choice.output(s) {
        case .file(let name): SoundPreview.play(name, seconds: s == .wake ? 23 : 8)
        case .standard: SoundPreview.play(nil)
        case .silent: SoundPreview.stop()
        }
    }
}

private struct SoundEffectsList: View {
    var tone: SoundTone
    var body: some View {
        List(SoundEffect.allCases.reversed()) { e in
            Button { SoundPreview.play(SoundChoice.file(tone, e.rawValue)) } label: {
                Label { Text(e.label).foregroundStyle(Color.primary) } icon: { Image(systemName: "play.circle.fill") }
            }
        }
        .navigationTitle("操作の音")
        .navigationBarTitleDisplayMode(.inline)
    }
}
