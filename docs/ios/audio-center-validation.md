# Audio Center — 実装範囲と検証記録

対象: MyTime iOS v4 / iOS 17 以降。以下はコード上の動作と検証手順であり、実機の音声出力を確認済みという記録ではない。

## 実装した範囲

`AudioCenter` はユーザーの有効設定、現在の出力先、前景状態、中断・通話を別々に扱う。初回と設定を復元できない場合は OFF。保存済みの ON は次回にも残るが、利用条件が揃うまで音声は始めない。

音声案内は、アプリがアクティブな間に限る。`ScenePhase` と `UIApplication.willResignActiveNotification` で停止し、無音再生によるバックグラウンド維持や音声案内用の通知音は使わない。通常の予定通知・起床アラームは別の仕組みであり、この設定で変更しない。

### ルートの判定

| 実際の `currentRoute` の出力 | 扱い |
| --- | --- |
| `.headphones` | イヤホンとして許可 |
| Bluetooth A2DP / HFP / LE、USB audio | イヤホンとは断定しない。利用者がその実際の UID をイヤホンとして確認した場合だけ許可 |
| 内蔵スピーカー・受話口・CarPlay 等の車載出力・AirPlay・その他・出力なし | 常に拒否。過去に同じ UID を確認していても許可しない |
| 複数の出力 | 全出力が条件を満たした場合だけ許可。イヤホンが一つあってもスピーカーが混在すれば拒否 |

機器名に「AirPods」等の文字があることは判定条件にしない。表示名は実際の `portName` を使う。確認ダイアログを開いた後に接続先が変わった場合は、確認対象 UID が一致しなければ登録しない。確認は設定から解除できる。

Bluetooth のプロファイルは機器の用途を保証しないため、この確認操作を設けた。確認したアクセサリーが実際にイヤホンであるかは、アプリがすべて自動検証できるものではない。

### チャイム・発話・停止

- 短い二音の PCM WAV をアプリ内で生成し、`AVAudioPlayer` でチャイムを再生する。`AudioServicesPlaySystemSound` は使用しない。
- `AVSpeechSynthesizer.usesApplicationAudioSession = true` とし、チャイムと音声を同じ管理下のセッションで扱う。
- 音声セッションは `.playback` / `.voicePrompt`、一時的な ducking と spoken-audio mixing を使い、終了後に非アクティブにする。
- チャイム開始前、セッションを有効化した直後、チャイム後の発話開始前に `currentRoute` を読み直す。
- 出力変更通知、OFF、前景離脱、対象の完了・取消・時刻等の更新、通話・中断で再生を止め、案内の世代を更新する。以前の非同期処理は新しい世代の再生を始められない。
- 発話は一件ずつ開始する。`AVSpeechSynthesizer` の内部に将来の複数件を積まない。停止時は `.immediate` で現在と内部待機を破棄する。
- 通話の開始通知だけに依存せず、`CXCallObserver` の未終了の通話も開始直前に確認する。通話中は案内しない。音声割り込み終了に `shouldResume` がなければ手動の再開を待つ。
- ルート通知に加えて前景中に 0.5 秒間隔で実出力を確認する。これは通知を補う確認であり、ハードウェアで一瞬も漏れないことを証明するものではない。

## 案内する実データ

`AudioGuidanceSchedule` は展開済みの予定とタスクから案内を作る。固定デモ時刻や説明用の架空予定は使わない。

| データ | 案内 |
| --- | --- |
| 自分の時刻付き予定 | 予定の開始。反復予定は occurrence ID ごとに別扱い |
| 未開始の通常タスク | `plannedStart`、確認タスクは `checkAt` |
| 朝のタスク | 朝の開始。通常タスクとして二重案内しない |
| 清掃タスク | 清掃の開始。通常タスクとして二重案内しない |
| 移動の種類、または予定・タスクに付属する移動 | 移動の開始。`travelPlan` の最初の出発を優先し、なければ `travelMinutes` を使用 |
| 終日予定、アーカイブ、開始済み・一時停止・完了済みタスク | 開始案内の対象外 |

カテゴリーごとに ON/OFF、開始の何分前か（0〜30 分）、読み上げ速度、チャイムを保存する。読み上げ時刻と残り時間は対象のタイムゾーンと実際の再生時刻で計算する。

案内の ID はカテゴリー、対象 ID、予定開始、更新版、案内予定時刻を含む。同一スケジュールを読み直すだけでは、再生済みを再生しない。対象一覧が変わった場合は再生中も一度停止し、未来の新しい案内を対象にする。

同時刻は移動 → 朝 → 予定 → 清掃 → タスクの順で一件ずつ処理する。カテゴリーごとの声・チャイム設定を保つため、一つの発話文には合体させない。通常の前景処理には 30 秒の猶予を設けるが、ON、再接続、前景への復帰、取消・変更後は、その切り替わりより前の案内を追いかけない。猶予を超えた内容も読み上げない。

## 画面と接続インターフェース

`AudioControlCenterView(audio:)` と `AudioCenterSettingsView(audio:)` はネイティブ `Form`。呼び出し側が `NavigationStack` と閉じる操作を所有する。個別設定も `Toggle`、`Stepper`、`Slider`、標準確認ダイアログを使い、固定文字サイズや固定行高を置かない。

```swift
@State private var audio = AudioCenter()

// AppModel の読込・変更時、および前景復帰時:
audio.replaceSchedule(events: expandedOwnEvents, tasks: model.tasks)

// ScenePhase が変化した時:
audio.setForeground(phase == .active)

// 環境に渡す、または view に直接渡す:
content.environment(audio)
AudioControlCenterView(audio: audio)
```

`events` には自分の予定の展開結果を渡す。`AudioCenter` 内で他人のカレンダーを自分の予定に変換しない。ルートの確認や音声設定は端末の `UserDefaults` の `mytime.audioCenter.v1` に保存し、既存の予定・タスク・カレンダー・同期レコードを書き換えない。

公開する主な状態は `isEnabled`、`canPlay`、`settings`、`routeName`、`statusText`、`currentAnnouncement`、`nextAnnouncement`。`stop()` は現在の案内と既に期限の来た待機を捨て、将来の案内を有効のまま保つ。完全な停止は `setEnabled(false)` を使う。

## 対応範囲と実機確認状況

| 状態 | コード上の動作 | 実機での確認 |
| --- | --- | --- |
| 前景、確認済みイヤホン、ON | 新たに到来した案内を順に再生 | 未実施 |
| 未接続・不明出力・OFF | チャイムも発話も開始しない | 未実施。純粋ポリシーを自動テスト |
| チャイム中・発話中の切断 | 即時停止処理と世代破棄。スピーカーへの新規再生を拒否 | 未実施。音漏れの有無は実機確認が必要 |
| 別の Bluetooth 機器・車載・AirPlay へ切替 | 古い案内を停止し、新しい出力を再判定 | 未実施 |
| 通話・Siri 等の割り込み | 現在の案内を停止。通話中・中断中は開始しない | 未実施 |
| ロック・バックグラウンド・ほかのアプリ | 案内しない。前景離脱で現在の音声を停止 | 未実施 |
| アプリ強制終了 | 案内しない | 未実施 |
| 再接続・再起動・前景復帰 | 古い期限の案内は読み上げず、未来の案内から待つ | 未実施。待機ポリシーを自動テスト |
| 通知許可なし | 前景音声の可否は通知許可とは独立。音声用通知は送らない | 未実施 |

### 自動検証

`AudioGuidanceTests` に 13 件のテストを追加した。ルート種別と UID、ユーザー設定と利用条件、取消・変更の世代、再接続時の期限判定、同時刻優先順位、繰り返し予定、終日除外、開始・完了済み除外、移動時刻、実データからの日本語案内文を対象にする。

```sh
cd ios/Packages/MyTimeCore
swift test --filter AudioGuidanceTests
```

追加した Swift ファイルは Swift 6.2.3 の `-frontend -parse` で構文解析成功。2026-11-29 UTC の共有スナップショット検証では、`AudioGuidanceTests` 全 13 件が成功し、同時点の Core 全体も 126 件、失敗 0 件だった。以後の変更全体の結果は統合検証記録を参照。構文解析と Linux 上の Core テストは、iOS SDK の型検査、音声経路、SwiftUI の表示を検証するものではない。

### 実機で確認する項目

1. iPhone の内蔵スピーカー、受話口、Bluetooth スピーカー、車載、AirPlay で案内時刻を迎え、チャイムも発話も始まらないこと。
2. 有線、USB イヤホン、AirPods、別メーカーの Bluetooth イヤホンで、実際の機器名・確認状態・ON/OFF を照合すること。名前だけを AirPods に変えたスピーカーは自動許可されないこと。
3. チャイム直前、チャイム途中、発話直前、発話途中で接続を切り替えること。内蔵スピーカーから案内が続かないか、別の録音機材でも確認すること。
4. 確認ダイアログを開いたまま接続先を変え、元の確認で別の機器が登録されないこと。
5. 通話中に MyTime を開いた場合、案内直前の着信、Siri、他アプリの音声割り込みで、重なり・自動再開・取り残された発話がないこと。
6. ON/OFF の連打、予定の移動・削除、タスク開始・完了、前景と背景の反復で、旧時刻の案内や同じ案内が再生されないこと。
7. ロック、ホーム、アプリ切替、強制終了、通知拒否の各条件で表の動作と一致すること。ロック中に通常アラームが鳴った場合は Audio Center と区別して記録すること。
8. Dynamic Type 最大、VoiceOver、視差効果を減らす、透明度を下げる設定で操作できること。下部から開いて閉じた後にタブ・選択日・スクロールが保たれること。

記録には機種、OS、アクセサリー、接続方式、場面、期待値、実測結果を残す。切断時の物理的な音漏れを、このドキュメントや純粋テストだけで検証済みと扱わない。

## 参照した Apple の一次資料

- [Responding to audio route changes](https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes)
- [AVAudioSession.Port.bluetoothA2DP](https://developer.apple.com/documentation/avfaudio/avaudiosession/port/bluetootha2dp)
- [AVSpeechSynthesizer](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer)
- [usesApplicationAudioSession](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer/usesapplicationaudiosession)
- [voicePrompt](https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voiceprompt)
- [duckOthers](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/duckothers)
- [Handling audio interruptions](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)
- [CXCallObserver](https://developer.apple.com/documentation/callkit/cxcallobserver)

iOS 17 を最低対象として既存の割り込み通知 API を用いる。新しい OS 向けのライフサイクル API が資料に掲載されていても、未導入の SDK にだけ存在する API を呼ぶ実装にはしていない。
