# MyTime v4 — MacのXcodeからiPhoneへ入れる

この資料と同梱のソースは、2026年11月29日（日本時間）の作業状態です。GitHubに保存済みのPR #20に加え、持ち物の指定回・旧入力の互換処理、確認日付、カタログ取得、起床通知の修正を含みます。

## 現在の到達点

| 内容 | 状態 |
| --- | --- |
| 共通ロジック | Swift 6.2.3 / Linuxで155テスト成功、失敗0 |
| アプリ・UIテストのSwift構文 | 81ファイル成功 |
| Xcodeプロジェクト・ローカル依存 | 同梱 |
| Xcodeでのアプリ全体のビルド | 未確認 |
| シミュレーターでのUIテスト・画面レビュー | 未確認 |
| iPhoneへの署名・インストール・起動 | 未実施 |

ソースは手元のリポジトリからまとめたものです。GitHubへの再認証や再ダウンロードをしなくても、このプロジェクトを開けます。Appleの署名や初回のプラットフォーム取得には、Mac側でネット接続が必要になる場合があります。

## 1. Macで開く

1. `MyTime_iOS_v4_Xcode_Source.zip` をMacへ保存し、展開します。
2. 展開した `MyTime_iOS_v4/ios/MyTime.xcodeproj` をXcodeで開きます。
3. スキームを **MyTime** にします。共有スキームも同梱しています。

`ios/Packages/MyTimeCore` は同梱のローカルSwift Packageです。`MyTime`、`MyTimeWidgets`、`Shared`、`MyTimeUITests`、`Config` と一緒に同じ `ios` フォルダへ置いてください。フォルダを分けると参照が切れます。

## 2. いまのMyTimeと署名を合わせる

既存のMyTimeを更新する場合は、Macにある以前のプロジェクトで使った **TeamとBundle Identifier** を確認し、同じ値を使用します。既存のiPhoneアプリを削除して解決する手順は取りません。

- 以前の `ios/Config/Local.xcconfig` がある場合は、その内容を確認して今回の同じ場所へ引き継ぎます。この個人設定ファイルは同梱していません。
- `Local.xcconfig` がない場合は、以前のプロジェクトの **Signing & Capabilities** と **Build Settings** の設定値を確認します。今回の値を別のアプリ用のIDへ変更しないでください。
- 保存されている `MYTIME_BUNDLE_ID` の既定値にはMacのユーザー名が使われます。別のMacや別ユーザーで開くと値が変わるため、既存アプリの実際のIDとの照合が必要です。
- アプリの **MyTime** と拡張の **MyTimeWidgetsExtension** は、同じTeamで署名します。拡張のIDはアプリIDに `.widgets` を付ける構成です。
- このプロジェクトのTeamはターゲット側にも設定があります。`Local.xcconfig` を書き換えるだけで反映されたと思わず、各ターゲットのSigning画面の実際のTeamを確認します。

XcodeのApple Accountへのサインイン、証明書・プロビジョニングの作成、端末の信頼確認は、MacとiPhoneで行う工程です。GitHubの連携認証とは別です。

## 3. 先にシミュレーターで確認する

1. 実行先を、利用できるiPhoneシミュレーターにします。
2. **Product > Build** でアプリ全体をビルドします。
3. エラーが出た場合は、最初のエラーのファイル名・行番号・文面を記録します。この版はまだiOS SDKでの型検査を通過したと確認できていません。
4. ビルド後に **Product > Test** でUIテストを実行します。UIテストはメモリ上の専用データを使います。
5. カレンダー、清掃マップ、Audio Center、朝の完了後の持ち物画面を確認します。

## 4. iPhoneへ入れて起動する

1. 接続するiPhoneのiOSに対応するXcodeとiOSプラットフォームを使います。
2. iPhoneをMacに接続し、Xcodeの実行先にそのiPhoneを選びます。端末を認識しないときは、Mac/iPhone側の接続・ペアリング画面を確認します。
3. TeamとBundle Identifierが既存アプリと一致していることを確認します。
4. **Product > Scheme > Edit Scheme > Run > Arguments** に、テスト用の `-inMemory`、`-v4Fixture`、`-resetTestPreferences` を追加しないでください。通常のRunにはこれらの引数は設定していません。
5. **Product > Run** またはツールバーの実行ボタンでビルド・署名・インストール・起動します。
6. 初回に端末の信頼、Developer Mode、開発者Appの信頼が求められた場合は、その端末の案内に従います。
7. 起動後に、既存予定・タスク・勤務先と、今回の新しい画面を確認します。保存先を開けないという表示が出た場合は、アプリを削除せず、その文面を記録します。

Audio Centerは現在、アプリが前面にある間の案内が対象です。イヤホンの切断、通話、ロック中・復帰後の挙動は、実機での確認が残っています。

## Macのターミナルでビルドログを残す場合

展開した `MyTime_iOS_v4` フォルダ内で実行します。以下のビルドは署名を行わず、iPhoneへインストールする操作も行いません。

```sh
swift test --package-path ios/Packages/MyTimeCore
xcodebuild -project ios/MyTime.xcodeproj -scheme MyTime \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build \
  > MyTime-Xcode-build.log 2>&1
```

実機へ入れるときは、Xcodeで実際のiPhoneと正しい署名を選んでRunしてください。

## 参照

- [Apple: Running your app on simulated or physical devices](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
- [実装と検証の詳細](v4-upgrade.md)
- [持ち物・清掃の移行仕様](belongings-cleaning-v4.md)
- [Audio Centerの対応範囲](audio-center-validation.md)

ZIPには既存端末のデータ、署名秘密鍵、プロビジョニング、Mac固有の個人設定、ビルド生成物は含めません。
