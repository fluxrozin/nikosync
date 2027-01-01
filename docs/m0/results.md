# M0 試験結果

[文書一覧](../README.md) · [試験手順・合格条件・性能目標](test-plan.md) · [互換性表](compatibility.md)

**M0-2 の実機向け未署名 IPA を生成。** iPhone への署名・導入と ZR での Wi-Fi 接続は未確認。実機の判定に模擬応答による試験や上流の CI の結果は含めない。

## 実施状況

| ID | 試験 | 機能 | 性能 | 最初に残す証跡 |
|---|---|---|---|---|
| M0-1 | 依存・ビルド | PASS（未署名 IPA まで） | — | [Actions #1](https://github.com/fluxrozin/nikosync/actions/runs/53071674981) と下記の工程別記録 |
| M0-2 | Wi-Fi 接続（実機） | NOT_RUN | NOT_RUN | [実機試験手順](wifi.md)に沿って初回承認、再接続10回の成否と所要時間、誤接続を記録 |
| M0-3 | LV | NOT_RUN | NOT_RUN | 15分の受信・描画、寸法、停止・復帰、遅延の測定起点 |
| M0-4 | 操作の共存 | NOT_RUN | NOT_RUN | 本体操作・アプリ操作の可否、設定差分、応答時間 |
| M0-5 | 通知と差分 | NOT_RUN | NOT_RUN | イベント検出、見逃し、差分回収、残った欠落・重複、検出時間 |
| M0-6 | レビュー・原本 | NOT_RUN | NOT_RUN | 形式別の成功数、向き、画像寸法、段階別の時間とバイト数 |
| M0-7 | 2スロット | NOT_RUN | — | 記録方式別のカット・物理コピー・保存予定の期待数と実数 |
| M0-8 | USB-C | NOT_RUN | NOT_RUN | 接続段階、抜き差し復帰、機能別可否、同条件の Wi-Fi 比較 |
| M0-9 | 全件保存 | NOT_RUN | NOT_RUN | 100ファイルの照合方法と結果、障害別の再開、滞留、同期時間 |
| M0-10 | 長時間運用 | NOT_RUN | NOT_RUN | 30分以上の温度状態、両端の電池、負荷、停止と回収 |

「—」は独立した性能目標の設定なし。未測定値は空欄または「不明」で残し、0 としない。実施後は条件別に行を分け、`run_id` から個票にたどれるようにする。

| 判定 | 意味 |
|---|---|
| NOT_RUN | まだ実施していない |
| BLOCKED | 必要機材・権限などの不足で実施できない。理由と解除条件を記録 |
| FAIL | 実施して基準未達 |
| PARTIAL | 条件付きで成立。成立範囲と制約を併記 |
| PASS | 記録した条件で該当基準を満たした |

## M0-2 実行記録

2027-01-01 02:07 UTC に [コミット 83f517a](https://github.com/fluxrozin/nikosync/commit/83f517ab6edf2c2c95e08de5f4bd1e581c525b91) から [Actions #2](https://github.com/fluxrozin/nikosync/actions/runs/53073660682/job/164346769223) を実行。NikoSync 0.2.0（ビルド 2）、Bundle ID は `com.fluxrozin.nikosync`。

実行環境は macos-26（イメージ 20261215.0569.1）、macOS 26.7.3、Xcode 26.6（17F113）、Swift 6.3.3、iPhoneOS SDK 26.5。[ビルド手順](../development.md)の `bash scripts/ios.sh` を `resolve`、`package`、`test` の順で実行し、すべて成功。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| 実機向けビルド | PASS | OpenCine の固定版、ライセンス文書、依存ロックが一致。iPhoneOS、arm64、最低 iOS 17.0 |
| IPA の取得と再検査 | PASS | 3,869,042 バイト。署名用のロードコマンド・プロファイルなし。ローカルネットワークの利用説明と Bonjour の `_ptp._tcp` を確認。その他の用途説明なし |
| Simulator 起動・XCTest | PASS | iPhone 17 Pro、iOS 26.5。接続5件と既存4件の合計9件に成功。失敗0件 |
| [模擬 PTP 応答](../../NikoSyncTests/ConnectionTests.swift) | PASS | 初回承認と照合後、同じ GUID で再承認なしの再接続10/10。連打、同じ IP の別ボディ、拒否・取消・時間切れ、通信断と背面移行からの復帰、手動切断、記録の匿名化を確認。無線通信は使用していない |
| [WSL 集計例](wifi.md) | PASS | 合成データで成功8件・時間切れ1件・取消1件の集計と、記録なし・全件失敗時の出力を確認 |
| 実機 | NOT_RUN | Windows での署名と導入、ローカルネットワークの許可、Bonjour 検出、ZR の番号照合、AP 復帰、本体情報、再接続10回と時間の実測が必要 |

[IPA 成果物](https://github.com/fluxrozin/nikosync/actions/runs/53073660682/artifacts/18374124344) の SHA-256 は `535b5137d27ac2a7e24862e451c903c765f5c441083b45585aec342a0dfa401f`。取得したファイルと GitHub の記録が一致。保持期限は 2027-01-15 02:12 UTC。

## M0-1 実行記録

2027-01-01 01:49 UTC に [コミット f0b8fd8](https://github.com/fluxrozin/nikosync/commit/f0b8fd867e549d8a57e80da9b49fbb08eda667e9) から実行。[実行 ID 53071674981 のジョブログ](https://github.com/fluxrozin/nikosync/actions/runs/53071674981/job/164340390490) に各工程の出力を記録。対象は NikoSync 0.1.0（ビルド 1）、Bundle ID は `com.fluxrozin.nikosync`。

実行環境は macos-26（イメージ 20261215.0569.1）、macOS 26.7.3、Xcode 26.6（17F113）、Swift 6.3.3、iPhoneOS SDK 26.5。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| クリーンな依存解決 | PASS | OpenCine `0a4d93f49f60c0473d78551e57caebb2ed84eab3` と依存ロックが一致。LICENSE・NOTICE は上流原文と一致 |
| 実機向けビルド | PASS | iPhoneOS、arm64、最低 iOS 17.0。実行ファイルに NativeCameraSession と PTPObjectTransferCursor の参照を確認 |
| IPA の取得と再検査 | PASS | 3,751,510 バイト。署名用のロードコマンド・プロファイル・権限説明キーなし。アイコンとライセンス文書を収録。不要な SDK・第三者 LUT は検出されず |
| Simulator 起動・XCTest | PASS | iPhone 17 Pro、iOS 26.5。セッション型のリンク、ライセンス読出し、Wi-Fi と USB-C の分割計算の4件に成功。失敗0件 |
| Windows での署名・導入、実機起動 | NOT_RUN | iPhone でビルド番号とオフライン診断を確認する必要がある |
| 再署名・上書き更新 | NOT_RUN | 実機での更新およびデータ保持は未確認。転送台帳と写真保存は後続の実装対象 |

[IPA 成果物](https://github.com/fluxrozin/nikosync/actions/runs/53071674981/artifacts/18372679675) の SHA-256 は `a80244897feb1180d8ef0d2b9fb4f95c0400753a8f69135403f89f7fc9c918fe`。ダウンロードしたファイルと GitHub の記録が一致。保持期限は 2027-01-15 01:54 UTC。期限後は[ビルド手順](../development.md)から新しい IPA を生成する。

## 試験ごとの記録票

同一試験でも実機・デモ・再生、接続方式、モード、設定が異なる場合は分けて記入する。ビルド試験は対象環境も区別する。

| 項目 | 記入内容 |
|---|---|
| 識別 | run_id、test_id、実施日時・タイムゾーン、実施者の仮 ID、実機／デモ／再生／ビルド |
| 版 | アプリのビルド識別子、Actions の実行 ID、ランナーイメージ、上流 SHA、Xcode、Swift、SDK、iPhone・OS、ZR・FW |
| 機材と環境 | レンズ、カードの種類・枚数・残量、接続構成、帯域・距離、ケーブル・ハブ、給電方向、室温、画面輝度 |
| 条件 | モード、LV、撮影・記録設定、転送・保存範囲、初期状態 |
| 操作 | 前提、再現手順、期待値、実測値・単位、測定起点と終点、復元結果 |
| 集計 | 試行数、成功数、失敗数、タイムアウト数、分位点、最大値、少数時の個別値 |
| 結論 | 機能判定、性能判定、証跡の相対パス、制約、失敗原因、次の対策と再試験条件 |

診断イベントは JSON Lines、条件・集計は JSON または CSV、手順と判断は Markdown で保存し、同じ `run_id` で関連付ける。画像や機材の個体情報を含む生ログは共有しない。[記録と匿名化](../development.md)も参照。
