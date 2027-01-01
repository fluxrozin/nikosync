# M0 試験結果

[文書一覧](../README.md) · [試験手順・合格条件・性能目標](test-plan.md) · [互換性表](compatibility.md)

**M0-2 のカメラ AP 標準操作は実機で不合格。** 自動検出と承認後の接続確認の両方が失敗した。0.2.3 の実機試験は未実施。実機の判定に模擬応答による試験や上流の CI の結果は含めない。

## 実施状況

| ID | 試験 | 機能 | 性能 | 最初に残す証跡 |
|---|---|---|---|---|
| M0-1 | 依存・ビルド | PASS（未署名 IPA まで） | — | [Actions #1](https://github.com/fluxrozin/nikosync/actions/runs/53071674981) と下記の工程別記録 |
| M0-2 | Wi-Fi 接続（実機） | FAIL | NOT_RUN | `M02-AP-02`。自動検出、承認後の接続完了を[実機試験手順](wifi.md)で再試験し、再接続10回を確認する |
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

### カメラ AP での初回登録（M02-AP-01）

2027-01-01 の実機報告。対象は 0.2.0（ビルド 2）、ZR の FW、iPhone 機種と OS は未記録。試行 ID は記録用に付与し、端末のログは取得していない。

1. iPhone は ZR の Wi-Fi に参加し、ZR は Wireless Transmitter Utility の起動を案内するペアリング待ち画面に到達。
2. 「近くのカメラを検索」では候補が表示されなかった。Bonjour の広告、受信、アドレス解決のどこで止まったかは未特定。
3. iPhone の Wi-Fi 詳細の「ルーター」に表示された IPv4 を手入力すると確認番号が表示された。番号の一致と承認、AP 再起動後の照合、機種・カード情報の読出し、再接続回数と所要時間は未確認。

### 初回承認後の接続確認（M02-AP-02）

2027-01-01 の追加報告。接続画面は 0.2.1 の表示と一致。試行ごとのビルド番号は旧版の履歴に含まれない。

- 検索候補は表示されなかった。履歴には `pairing · confirmed` と、その後の `verification · network` が残った。ZR が承認コマンドに成功を返し、接続確認は失敗した。カメラ側の設定保存の完了は不明。
- 旧版は承認後に仮接続を閉じ、5秒待って照合を始めていた。Wi-Fi の復帰が遅れた模擬条件で同じ結果を再現した。実機では失敗箇所が旧版の記録にないため、原因は未確定。
- 自動検出は FAIL、手入力での承認応答は PASS、承認後の接続完了は FAIL。機種・カード情報の取得と再接続10回は NOT_RUN。0.2.3 は登録を維持した状態からの復帰と、新規登録時の標準操作を分けて検証する。

### 0.2.3 のビルドとテスト

2027-01-01 03:05 UTC に [コミット 93afd80](https://github.com/fluxrozin/nikosync/commit/93afd809f78857bf7b6ecb575d4a8aa1808353c8) から [Actions #5](https://github.com/fluxrozin/nikosync/actions/runs/53079911968/job/164366940295) を開始。対象は NikoSync 0.2.3（ビルド 5）。[OpenZCine の接続処理との比較](../references.md)を踏まえ、自動検出から接続に進み、承認後は Wi-Fi の復帰を待つよう変更した。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| WSL の Swift 模擬試験 | PASS | 探索処理5件。加えて通信部分を置き換えた接続状態の試験で、応答の中断・復帰後の自動照合、手動照合、権限拒否、時間切れ、取消を確認 |
| 実機向けビルドと IPA の再検査 | PASS | iPhoneOS 26.5 SDK、arm64、最低 iOS 17.0。署名・プロファイルなし。ローカルネットワークの用途説明、Bonjour 宣言、同梱ライセンス、SHA-256 を確認 |
| iPhone Simulator | PASS | 20件、失敗0件。模擬 PTP 応答による自動検出から承認、AP 復帰、一時的な接続拒否を経た照合成功、複数候補での選択待ち、切断が起きない場合の待機、取消、時間切れ後の登録保持を含む |
| ZR・iPhone での再試験 | NOT_RUN | 上書き更新後の登録保持、保存先への接続、新規登録での自動検出と AP 復帰後の自動照合、再接続10回は未検証 |

[IPA 成果物](https://github.com/fluxrozin/nikosync/actions/runs/53079911968/artifacts/18378086168) は 3,912,432 バイト。SHA-256 は `b0c210f9c4a9f6c6187e046374688f393f60842afea26d1987b34e626a5a07ab`。保持期限は 2027-01-15 03:17 UTC。

### 0.2.2 のビルドとテスト

2027-01-01 02:49 UTC に [コミット b22e5b6](https://github.com/fluxrozin/nikosync/commit/b22e5b6532bf0357f0a2b592e80b1a4a149472bc) から [Actions #4](https://github.com/fluxrozin/nikosync/actions/runs/53078239426/job/164361569029) を実行。対象は NikoSync 0.2.2（ビルド 4）。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| WSL の Swift 模擬試験 | PASS | Wi-Fi のルーター候補を事前接続なしで提示。カメラ AP 承認後は手動確認まで待機。旧形式の保存先と履歴を読み出し、新旧の履歴を混在させて再読込 |
| iPhone Simulator | PASS | 16件、失敗0件 |
| 実機向けビルドと IPA の再検査 | PASS | iPhoneOS、arm64、最低 iOS 17.0。署名・プロファイルなし。ローカルネットワークの用途説明、Bonjour 宣言、同梱ライセンス、SHA-256 を確認 |
| 実機での再試験 | NOT_RUN | [承認後の接続確認手順](wifi.md)で Wi-Fi に再参加し、保存先から本体照合を試す。端末上での上書き更新とデータ保持も未検証 |

[IPA 成果物](https://github.com/fluxrozin/nikosync/actions/runs/53078239426/artifacts/18377167154) は 3,891,617 バイト。SHA-256 は `c40c19f4fc8c29d1efca4a4ebd0e980827f90b2301312053ff63b778df16925d`。保持期限は 2027-01-15 02:54 UTC。

### 0.2.1 のビルドとテスト

2027-01-01 02:32 UTC に [コミット 2244748](https://github.com/fluxrozin/nikosync/commit/224474845b30644430da86b56b9f5f1ff24f00b0) から [Actions #3](https://github.com/fluxrozin/nikosync/actions/runs/53076441549/job/164355813325) を実行。対象は NikoSync 0.2.1（ビルド 3）。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| 検索処理の比較 | PASS | Bonjour が空でカメラ AP のゲートウェイが TCP 15740 に応答する模擬条件で、0.2.0 では候補0件、0.2.1 では1件。WSL 内の Swift コンテナで探索処理を取り出し、通信なしで実行 |
| 実機向けビルドと IPA の再検査 | PASS | iPhoneOS、arm64、最低 iOS 17.0。署名・プロファイルなし。ローカルネットワークの用途説明、Bonjour 宣言、同梱ライセンス、SHA-256 を確認 |
| Simulator 起動・XCTest | PASS | iPhone 17 Pro、iOS 26.5。既存9件と[探索の回帰試験](../../NikoSyncTests/ConnectionTests.swift)5件の合計14件に成功。失敗0件。ゲートウェイの有無、探索範囲、通信拒否、Wi-Fi の変化、他方式への影響を模擬条件で確認 |
| 実機での再試験 | FAIL | 検索候補なし。承認の成功応答後、接続確認に失敗。詳細は M02-AP-02 |

[IPA 成果物](https://github.com/fluxrozin/nikosync/actions/runs/53076441549/artifacts/18375149340) は 3,883,647 バイト。SHA-256 は `af78ccaf44aa5432c48be36d1e81ce05123ce8216700778cb1e6c545712c0aeb`。保持期限は 2027-01-15 02:35 UTC。

### 0.2.0 のビルドとテスト

2027-01-01 02:07 UTC に [コミット 83f517a](https://github.com/fluxrozin/nikosync/commit/83f517ab6edf2c2c95e08de5f4bd1e581c525b91) から [Actions #2](https://github.com/fluxrozin/nikosync/actions/runs/53073660682/job/164346769223) を実行。NikoSync 0.2.0（ビルド 2）、Bundle ID は `com.fluxrozin.nikosync`。

実行環境は macos-26（イメージ 20261215.0569.1）、macOS 26.7.3、Xcode 26.6（17F113）、Swift 6.3.3、iPhoneOS SDK 26.5。[ビルド手順](../development.md)の `bash scripts/ios.sh` を `resolve`、`package`、`test` の順で実行し、すべて成功。

| 工程 | 判定 | 確認内容 |
|---|---|---|
| 実機向けビルド | PASS | OpenCine の固定版、ライセンス文書、依存ロックが一致。iPhoneOS、arm64、最低 iOS 17.0 |
| IPA の取得と再検査 | PASS | 3,869,042 バイト。署名用のロードコマンド・プロファイルなし。ローカルネットワークの利用説明と Bonjour の `_ptp._tcp` を確認。その他の用途説明なし |
| Simulator 起動・XCTest | PASS | iPhone 17 Pro、iOS 26.5。接続5件と既存4件の合計9件に成功。失敗0件 |
| [模擬 PTP 応答](../../NikoSyncTests/ConnectionTests.swift) | PASS | 初回承認と照合後、同じ GUID で再承認なしの再接続10/10。連打、同じ IP の別ボディ、拒否・取消・時間切れ、通信断と背面移行からの復帰、手動切断、記録の匿名化を確認。無線通信は使用していない |
| [WSL 集計例](wifi.md) | PASS | 合成データで成功8件・時間切れ1件・取消1件の集計と、記録なし・全件失敗時の出力を確認 |
| 実機 | FAIL | 検索候補なし。カメラ AP への手入力で確認番号を表示。詳細は M02-AP-01 |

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
