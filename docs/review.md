# 引き継ぎ資料の精査メモ

[文書一覧](README.md) · [固定版の参照先と先行調査](references.md) · [M0 試験計画](m0/test-plan.md)

**最優先の未検証事項は、Wi-Fi 接続中に LV を止めたまま、ZR 本体で続けて撮った写真を正しく検出・表示できるか。** 固定版には通知読出しとレビュー用の処理がある。実機での本体操作の維持、取りこぼしの回収、保存の完全性は別々に確かめる。

## 固定版と照合した点

| 原資料 | 確認できたこと | M0 への反映 |
|---|---|---|
| §2.2 依存 | [OpenZCine の指定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/opencine-pins.txt)と [OpenCine の製品・依存宣言](architecture.md)は原資料と整合。OpenZCine 自身は隣接チェックアウトを使用 | M0-1 で NikoSync 単独の SwiftPM 解決と実機用アダプターのリンクを検証 |
| §5.2 イベント取得 | [pollDeviceEvents](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L324-L339) は失敗時にも空配列を返す。上流の[呼出し制御](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L519-L551)はフレーム番号を受け取る | M0-5 で LV 停止中の駆動と開始・停止時の二重読出しを確認。イベント受信と差分回収は別計測 |
| 付録 A 連写 | [本体撮影フィルター](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L317-L350)は800msの静穏期間を置き、アプリ撮影後の4秒窓を延長し得る。[通知保持](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L123-L171)は[上限64件](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L27-L42) | M0-5 でアプリ撮影直後に本体撮影。M0-9 で64件超を模擬。レビューの採否を保存対象の判定に流用しない |
| §5.2 原本取得 | [一覧の転送サービス](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMediaService.swift#L196-L207)は nil。[セッションの部分読取](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1594-L1699)と[分割カーソル](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPObjectTransfer.swift#L108-L204)がある | M0-6、9 でサイズ確定、読取、ファイル確定、再開を個別に確認 |
| §3.1 USB | [制御切替の代替処理](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1862-L1875)でリモートモードへ移る場合がある。[ニコンの設定説明](https://onlinemanual.nikonimglib.com/zr/ja/09-09-10.html)では［iPhone］は NX MobileAir 用 | M0-8 で列挙、映像、本体操作、アプリ撮影、転送を個別判定。USB の速度優位も未確定 |

[OpenCine](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/LICENSE) と [OpenZCine](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/LICENSE) の LICENSE 冒頭で Apache License 2.0 の表記を確認した。[提供 LUT の告知](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/THIRD-PARTY-NOTICES.md#L49-L65)から NikoSync での再配布可否は確定できないため除外方針を維持する。全依存の権利調査、配布物の点検、上流 CI の再実行、Apple の最新権限要件の確認は未実施。

## 誤解を避けるために明確にした点

| 原資料の読み分け | 整理した扱い |
|---|---|
| §2.3 の図では通知から表示と保存へ直接分岐するが、§5.2 では保存予定の記録が先 | [設計図](architecture.md)では対象ファイルの予定記録後に分岐。プレビューは原本の転送完了を待たない |
| §5.2 と M0-7 の「件数が一致」 | [カット、物理コピー、保存予定](media.md)は記録方式別に照合。RAW＋JPEG の50カットは100ファイル。バックアップは同一性の確認後に統合 |
| §7.2 の基準は SDR。M0-7 には HEIF 分割も含まれる | [ニコンの副スロット仕様](https://onlinemanual.nikonimglib.com/zr/ja/09-03-45.html)に従い、RAW＋HEIF と HEIF＋HEIF の分割は HLG の別条件で試す |
| §4 の標準表示上限は20fps。§8.1 の理想は30fps | 設定別に集計し、理想値は高性能設定で比較する。撮影からの時間とイベント検出後の時間も分ける |
| §7 の検証画面と §6、§9 の製品 UI 試験 | M0 は5領域。被写体モードなどの UI 試験は該当機能の導入時に行う。M0-9 の障害模擬は M0 に含める |

## 実測前に決めないこと

- **鮮明なプレビューの最低寸法**は、製品の基準としては未定。[0.6.0 の試験](m0/review.md)では長辺1920画素を使う。M0-6 の前に試験条件ごとに対象画像の種別と寸法を定義し、サムネイルだけで終わった件数を残す。
- **初期走査中の新着や交換カードの識別**に必要な情報は実機で調べる。同一性が不明なら未確定として残し、自動統合や別ファイルへの転送再開を避ける。
- **復帰の時間上限、再試行回数、差分照合の頻度**は未定。各試験で採用した値と失敗件数、本体への影響を記録し、結果に基づいて調整する。
