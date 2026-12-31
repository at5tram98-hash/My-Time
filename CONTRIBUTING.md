# My Time への貢献

不具合の再現、使いやすさの改善、テストやドキュメントの改善を歓迎します。小さな変更からご参加いただけます。

## 開発環境

- Git、Node.js 22、pnpm 10.28.0（`package.json` の指定バージョン）
- iOS の変更：対応する Xcode 環境。詳細は [iOS 開発資料](docs/ios/README.md) を参照してください。

```bash
git clone https://github.com/at5tram98-hash/My-Time.git
cd My-Time
pnpm install --frozen-lockfile
pnpm dev
```

Web 版は Google アカウントや本番の API 資格情報なしで、端末内のみの動作を試せます。開発用の架空データを使い、実際の予定や個人情報を Issue・PR・テストに含めないでください。

## Issue・Pull Request

1. 既存の [Issues](https://github.com/at5tram98-hash/My-Time/issues) を確認します。大きな設計変更は、実装前に目的・対象範囲・選択肢を相談してください。
2. 不具合は実行環境、再現手順、期待する結果と実際の結果を記載します。スクリーンショットを添える場合は個人情報を伏せてください。
3. 変更は目的に必要な範囲に絞り、関連テストとドキュメントを追加・更新します。
4. 次の検証を実施し、PR に結果と未確認事項を記載してください。

```bash
pnpm typecheck
pnpm lint
pnpm test
pnpm build
```

UI 変更では `pnpm exec playwright install chromium webkit` のうえ `pnpm e2e`、同期等に関わる変更では `pnpm e2e:stack`、iOS の変更では対応する Xcode のテストも検討してください。実施していない検証を実施済みと記載しないでください。

## 設計と安全性

- [統合実装仕様](docs/My_Time_Claude_Code_3_Phases_Spec_v1.2.md) と [同期・保存の設計記録](docs/adr/0002-sync-store.md) を確認してください。
- トークン、API キー、本番 URL の資格情報、実データをコミットしないでください。
- 第三者のコードや素材を追加する場合は、配布可能な権利を確認し、必要な出典・著作権表示・ライセンスを残してください。
- 脆弱性は公開 Issue に詳細を記載せず、[SECURITY.md](SECURITY.md) に従って報告してください。
