# Nikon ZR 互換性表

[文書一覧](../README.md) · [試験計画](test-plan.md) · [実施状況と判定の定義](results.md)

**カメラ AP で自動検出と新規登録後の自動復帰を確認し、再接続に15回連続で成功した。** ZR の FW、iPhone 機種、iOS は未記録。撮影モード別の対応は未確認。

[M0-3 のライブビュー試験](live-view.md)ではサイズ「中」・圧縮「標準」で15分以上の描画と正常停止を確認した。別の試行で ZR 本体の操作中に通信断が発生したため、撮影・AF・録画操作との共存は未判定。

## 接続方式とモード

| 接続方式 | Tether | Remote | Monitor |
|---|---|---|---|
| Wi-Fi カメラ AP | NOT_RUN | NOT_RUN | NOT_RUN |
| Wi-Fi ルーター経由 | NOT_RUN | NOT_RUN | NOT_RUN |
| iPhone インターネット共有 | NOT_RUN | NOT_RUN | NOT_RUN |
| USB-C | NOT_RUN | NOT_RUN | NOT_RUN |

実機試験後に機種・FW・端末・OS・ビルドの組合せ別に表を分ける。判定には[試験結果](results.md)の `run_id` と条件別の制約を添える。一部のみ成立する場合は `PARTIAL` と成立条件を示す。

## 条件別の記入欄

同じ接続でも LV の ON/OFF で本体操作が変わる可能性がある。異なる条件、形式、スロットは行を分け、未試験の機能は `NOT_RUN` とする。

| run_id | 機種・FW／端末・OS／版 | 接続・モード・LV 設定 | 接続と復帰 | LV 表示 | 本体操作 | アプリ操作 | 画質・スロット | レビュー・原本転送 | 制約 |
|---|---|---|---|---|---|---|---|---|---|
| [M02-AP-01](results.md) | ZR・FW 不明／iPhone・OS 不明／0.2.0 (2) | Wi-Fi AP・初回登録・LV なし | FAIL | 対象外 | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 検索候補なし。IP 手入力で確認番号の表示まで到達 |
| [M02-AP-02](results.md) | ZR・FW 不明／iPhone・OS 不明／接続画面は 0.2.1 相当 | Wi-Fi AP・初回照合・LV なし | FAIL | 対象外 | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 検索候補なし。承認に成功応答。承認後の接続確認は通信エラー |
| [M02-AP-03](results.md) | ZR・FW 不明／iPhone・OS 不明／0.2.3 (5) | Wi-Fi AP・登録済み・LV なし | PASS | 対象外 | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 前回の登録を残して自動検出と接続完了に成功 |
| [M02-AP-04](results.md) | ZR・FW 不明／iPhone・OS 不明／0.2.3 (5) | Wi-Fi AP・新規登録直後・LV なし | PASS | 対象外 | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 承認後の自動復帰に成功。AP 復帰待ち19.472秒、本体照合と情報読出し0.195秒 |
| [M02-AP-05](results.md) | ZR・FW 不明／iPhone・OS 不明／0.2.3 (5) | Wi-Fi AP・再接続・LV なし | PASS | 対象外 | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 再登録なしで15/15。直近10回の p95 は235ミリ秒。探索時間は別計測 |
| [M03-AP-01](results.md) | ZR・FW 不明／iPhone・OS 不明／0.3.0 (7) | Wi-Fi AP・LV 中・標準 | 対象外 | PARTIAL | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 640×424、22.031秒、平均描画29.23 fps |
| [M03-AP-02](results.md) | ZR・FW 不明／iPhone・OS 不明／0.3.0 (7) | Wi-Fi AP・LV 中・標準 | 対象外 | PARTIAL | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 640×424、40.899秒、平均描画27.80 fps |
| [M03-AP-03](results.md) | ZR・FW 不明／iPhone・OS 不明／0.3.1 (8) | Wi-Fi AP・LV 中・標準 | PARTIAL | FAIL（15分未達） | 未判定 | NOT_RUN | 不明 | NOT_RUN | 640×424、平均27.93 fps。開始13分29秒で本体操作中に通信断。登録を残して手動再接続 |
| [M03-AP-04](results.md) | ZR・FW 不明／iPhone・OS 不明／0.3.1 (8) | Wi-Fi AP・LV 中・標準 | 手動復帰後 | PASS（15分表示） | NOT_RUN | NOT_RUN | 不明 | NOT_RUN | 640×424、初描画から15分42秒、平均28.37 fps。正常停止。被写体から表示までの遅延は未測定 |
| 未実施 | ZR・詳細未記録 | Wi-Fi AP・Tether・OFF | NOT_RUN | 対象外 | NOT_RUN | NOT_RUN | JPEG・1カード | NOT_RUN | 最小確認の予定条件 |

- **接続と復帰**は検出、承認、能力取得、再接続を区別する。USB は列挙、制御モード切替、抜き差し後の復帰も記録する。
- **操作**は半押し・AF、物理シャッター、ダイヤル、背面表示、再生、メニュー、アプリレリーズ、タッチ AF、設定読戻し、録画を個別に記録する。
- **画像**は記録形式、圧縮、画質、階調、主副スロットと記録方式、サムネイル、鮮明表示、選択原本、全件保存・再開を区別する。NEF の転送、埋め込み JPEG の抽出、RAW 現像も区別する。
- **適用範囲**は実機で確認した条件に限る。USB の接続成功だけで本体操作を、1カードの成功だけで分割記録の全件保存を認定しない。デモや再生の結果は実機の表に転記しない。
