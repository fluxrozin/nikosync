# Nikon ZR 互換性表

[文書一覧](../README.md) · [試験計画](test-plan.md) · [実施状況と判定の定義](results.md)

**ビルド5でカメラ AP の再接続に15回連続で成功した。** ビルド17では通信断3回の後に iPhone 側で Wi-Fi に再参加し、ビルド18では通信断2回の後に ZR 側の接続設定を作り直した。いずれもその後の試行で復帰を確認。ZR の FW、iPhone 機種、iOS は未記録。

[M0-3 のライブビュー試験](live-view.md)ではサイズ「中」・圧縮「標準」で15分以上の描画と正常停止を確認した。別の試行で ZR 本体の操作中に通信断が発生したため、撮影・AF・録画操作との共存は未判定。

[M0-4 の操作試験](controls.md)ではビルド13の Tether で接続のみと映像併用を比較した。両条件とも9項目に「操作可」の判定があり、追加試験で静止画の保存を確認した。Remote は単写・絞り変更と復元・動画録画が成立。ビルド17では単写20回がすべて300 ms 以内に応答。ビルド18で全画面と再タップを確認し、AF 枠の中心ずれと通信断が残る。

## 接続方式とモード

| 接続方式 | Tether | Remote | Monitor |
|---|---|---|---|
| Wi-Fi カメラ AP | PARTIAL | PARTIAL | NOT_RUN |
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
| [M02-AP-06](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・既存の設定 | PASS | 対象外 | 対象外 | 対象外 | 不明 | NOT_RUN | アプリの未登録状態から復元。探索込み1.767秒、以後の再接続3/3 |
| [M04-AP-01](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Tether・LV オフ | 接続済み | 対象外 | PARTIAL | NOT_RUN | 不明 | NOT_RUN | 9項目が操作可。静止画ファイルと設定差分は未確認 |
| [M04-AP-02](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Tether・LV 中・標準 | 接続済み | PARTIAL | PARTIAL | NOT_RUN | 不明 | NOT_RUN | 9試行で通信断の記録なし。再生・メニューで描画が一時停止。録画中の LV 停止時は設定復元を見送り |
| [M04-AP-03](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Tether・LV オフ／オン | 接続済み | PARTIAL | PASS（単写） | 対象外 | 不明 | NOT_RUN | 利用者が本体単写と静止画の保存を確認。操作時刻は未記録 |
| [M04-AP-04](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Remote・LV オフ | 接続済み | 対象外 | 未判定 | PASS（単写・絞り） | 不明 | NOT_RUN | 単写応答123 ms。設定読出しと絞りの復元を確認 |
| [M04-AP-05](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Remote・静止画 LV | 接続済み | PARTIAL | 未判定 | PARTIAL | 不明 | NOT_RUN | 単写応答317 ms。保存と絞りの復元を確認。タッチ AF は12回とも完了確認で合焦失敗 |
| [M04-AP-06](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.2 (13) | Wi-Fi AP・Remote・動画 LV | 接続済み | PARTIAL | 未判定 | PASS（録画開始・停止） | 不明 | NOT_RUN | 録画状態の変化と動画の保存を確認。開始応答1,417 ms |
| [M04-AP-07](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.3 (14) | Wi-Fi AP・Remote・静止画 LV | 接続済み | PARTIAL | 未判定 | PARTIAL | 不明 | NOT_RUN | タッチ AF で位置変更完了23件、合焦失敗8件、未確認2件、事前拒否1件。横向きで枠のずれ。最長描画間隔127 ms |
| [M04-AP-08](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.3 (14) | Wi-Fi AP・Remote・LV オフ | 接続済み | 対象外 | 未判定 | PARTIAL | 不明 | NOT_RUN | 単写6/6応答。300 ms 以内3件、最長2,792 ms |
| [M04-AP-09](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.3 (14) | Wi-Fi AP・Remote・静止画 LV | 接続済み | PARTIAL | 未判定 | PARTIAL | 不明 | NOT_RUN | 単写5/5応答。300 ms 以内1件、最長3,255 ms。最長描画間隔3,238 ms |
| [M02-AP-07](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.4 (17) | Wi-Fi AP・復帰 | PARTIAL | 対象外 | 未判定 | 対象外 | 不明 | NOT_RUN | 通信断3件。手動再接続2/3。Wi-Fi 再参加を伴う手動復帰に成功（アプリの探索と接続で296 ms） |
| [M04-AP-10](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.4 (17) | Wi-Fi AP・Remote・静止画 LV | PARTIAL | PARTIAL | 未判定 | PARTIAL | 不明 | NOT_RUN | 1回目は32秒で通信断。横向きで測定した20件中2件はタップ位置が枠外。最大47.2 pt |
| [M04-AP-11](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.4 (17) | Wi-Fi AP・Remote・静止画 LV | 復帰後 | PARTIAL | 未判定 | PASS（単写） | 不明 | NOT_RUN | 10/10保存。応答の中央値は通常192 ms、ピント維持指定172 ms。実際の再 AF の有無は未確認 |
| [M04-AP-12](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.4 (17) | Wi-Fi AP・Remote・LV オフ | 接続済み | 対象外 | 未判定 | PASS（単写） | 不明 | NOT_RUN | 10/10保存。応答の中央値は通常178 ms、ピント維持指定168 ms。実際の再 AF の有無は未確認 |
| [M02-AP-08](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.5 (18) | Wi-Fi AP・復帰 | PARTIAL | 対象外 | 未判定 | 対象外 | 不明 | NOT_RUN | 手動再接続2/4。ZR の接続設定を作り直した後は探索と接続で321 ms |
| [M04-AP-13](results.md) | ZR・FW 不明／iPhone・OS 不明／0.4.5 (18) | Wi-Fi AP・Remote・静止画 LV | PARTIAL | PARTIAL | 未判定 | PARTIAL | 不明 | NOT_RUN | 全画面・再タップ成功。51件で駆動受理。横向きの中心ずれは平均10.3 pt。LV 3回中2回で通信断 |
| [M05-AP-02](results.md) | ZR・FW 不明／iPhone・OS 不明／0.5.0 (5) | Wi-Fi AP・Tether・LV オフ、Remote・静止画 LV | 接続済み | PARTIAL | 未判定 | PASS（単写） | 不明 | NOT_RUN | RAW＋JPEG の新規42ファイルすべてに通知。照合は最大174 ms。空の保存先の応答により全12回が不完全 |
| [M06-AP-01](results.md) | ZR・FW 不明／iPhone・OS 不明／0.6.0 (6) | Wi-Fi AP・Tether・LV オフ | 接続済み | 対象外 | PARTIAL | 対象外 | JPEG 3024×2016 と RAW。スロットは不明 | PARTIAL（表示のみ） | 16カットを鮮明表示。検出から JPEG は中央値874 ms、RAW 内の JPEG は573 ms と610 ms。操作の遅れなし。合焦音とシャッター音が鳴らないことがある |

- **接続と復帰**は検出、承認、能力取得、再接続を区別する。USB は列挙、制御モード切替、抜き差し後の復帰も記録する。
- **操作**は半押し・AF、物理シャッター、ダイヤル、背面表示、再生、メニュー、アプリレリーズ、タッチ AF、設定読戻し、録画を個別に記録する。
- **画像**は記録形式、圧縮、画質、階調、主副スロットと記録方式、サムネイル、鮮明表示、選択原本、全件保存・再開を区別する。NEF の転送、埋め込み JPEG の抽出、RAW 現像も区別する。
- **適用範囲**は実機で確認した条件に限る。USB の接続成功だけで本体操作を、1カードの成功だけで分割記録の全件保存を認定しない。デモや再生の結果は実機の表に転記しない。
