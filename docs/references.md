# 固定版の参照先と先行調査

[文書一覧](README.md) · [設計方針](architecture.md) · [開発と配布](development.md)

原資料の付録 A・B を用途別に整理した参照集。元の調査名は `OpenZCine_ZR_iOS_Reuse_Audit_20270101.md`。調査本体はこのリポジトリに含まれない。今回照合した範囲は[精査メモ](review.md)に記載した。その他の実装説明、CI の数値、Issue の状態は引き継ぎ時点の記録として扱う。

## 固定版のコードを読む順序

[依存の固定先](architecture.md)を確認してから、必要な経路をたどる。更新時は該当箇所と変更理由を残す。

| 目的 | 再利用候補とソース | アプリ側で受け持つ部分 |
|---|---|---|
| Wi-Fi接続 | [establish](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L137-L176)、[PTPIPTransport](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift)、[NikonAppleDiscoverySources](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonAppleDiscoverySources.swift) | 接続先選択、GUIDの維持、ボディ側の確認とペアリング承認、再接続画面 |
| USB接続 | [USBCameraDeviceBrowser](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/USBCameraTransport.swift#L99-L200)、[USBCameraTransport](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/USBCameraTransport.swift#L307-L523) | 利用許可、機器選択、抜き差し・復帰、ボディ操作可否の実証 |
| ライブビュー | [startPreview](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L291-L310)、[フレーム取得](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonLiveViewPump.swift#L67-L96)、[JPEGとヘッダー](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPLiveViewObject.swift#L5-L30) | JPEGデコード、表示方向、拡大、フレーム落ちの管理。二重で取得ループを走らせない |
| 設定・AF | [設定読書き、changeAfArea、afDrive、mfDrive](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L671-L853) | 有効な設定値の提示、縦位置・余白・クロップを踏まえたAF座標変換、結果の読戻し |
| 静止画・動画 | [単写、終了、録画](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L440-L597)、[StillCapture](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/StillCapture.swift) | 連写時の指離し、アプリ中断時の停止、拒否理由の表示。撮影コマンドは応答消失時に無条件再送しない |
| 本体シャッター検知 | [pollDeviceEvents](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L320-L340)、[ポーリング統合](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L519-L551) | 通知の受け口を一つにし、表示用・保存用へ配る。カード差分で欠落を補う |
| 撮影後の表示 | [候補の選定と画像読込](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession+StillReview.swift#L6-L47)、[NEFプレビュー抽出](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L217-L243) | 低解像度から高解像度への差し替え、目元の拡大表示 |
| 原本取得 | [情報・部分転送](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1594-L1699)、[PTPObjectTransferCursor](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPObjectTransfer.swift#L108-L204) | 一時ファイル、転送台帳、整合性確認、保存先選択、再開 |
| 一覧・評価 | [一覧サービスの境界](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMediaService.swift#L196-L207)、[評価値の読書き](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1713-L1745) | 撮影単位の整理、端末内の星評価、任意の同期。初期版でカメラ側への書込みは不要 |
| 撮影補助 | [ScopeMath](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineMedia/ScopeMath.swift)、[MonitorAssistEngine](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineApple/MonitorAssistEngine.swift)、[MonitorStillExifReader](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineApple/MonitorStillExifReader.swift) | 画像の変換、表示負荷の測定。ピーキングは瞳の合焦判定とは別機能 |

接続を抽象化する [NikonConnectPort](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonIntegration.swift#L48-L91) はアプリが実装するインターフェース。1台用の試作はNativeCameraSessionを直接利用できる。[同セッションはNikonMonitorLinkにも適合](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L692-L696)するため、制御とライブビューを同じセッション上に統合できる。[上流の権限宣言](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/Info.plist) は参考とし、利用するローカルネットワーク、Bonjour、外部カメラ、写真への追加等の用途に絞る。

## カメラ AP の接続手順の照合

M0-2 の実機で探索と承認後の接続に失敗したため、固定版 OpenZCine の iOS アプリが OpenCineNikon を呼ぶ順序を確認した。[0.2.3 の設計](architecture.md)に反映した点と差分を示す。

| 段階 | OpenZCine の処理 | NikoSync の選択 |
|---|---|---|
| ネットワーク参加後 | [保存先へ直接接続、探索を約45秒待って接続](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L4120-L4187)。[探索処理](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeCameraDiscovery.swift#L13-L22)は SDK の [NikonDiscovery](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonDiscovery.swift#L100-L184) を使用 | 利用者の操作で保存先の応答確認、Bonjour、Wi-Fi 内で TCP の応答確認。初期化を二重に行わず、本接続で機種を確認。複数候補は利用者が選択 |
| 承認 | [仮セッションを閉じ、本体での確定を待つ](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L4979-L5001) | 番号の照合とアプリでの明示的な承認を維持。承認成功時と本体照合完了時を別に記録 |
| AP の再開 | [90秒の監視、切断と復帰の確認、既知のホストへの再接続](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L7073-L7165) | TCP 15740 のみで監視。[上流の署名設定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/Runner.entitlements)にある Wi-Fi 情報取得や Hotspot Configuration は追加しない。iOS が戻らなければ「設定」で再参加 |
| 接続失敗 | [接続確立の再試行条件と待機](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L7998-L8060) | 保存済み登録の一時的な通信失敗は1秒、Busy は5秒待って1回再試行。初回承認や別ボディの拒否は再試行しない |

接続時の相違点も残る。OpenZCine は [SDK の承認後の制御モード切替](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1853-L1896)まで進め、[承認後に通信が切れた場合](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L5115-L5148)も復帰を待つ。NikoSync は承認成功を受けた時点で仮接続を閉じ、保存先への接続で同一ボディを確認してから制御モードに入る。[接続元の識別情報](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPHandshake.swift#L9-L29)は既存登録との整合のため、保存済み GUID と従来のアプリ名を維持した。これらの違いが実機に及ぼす影響は未確認。

## M0-3 のライブビューで確認した処理

| 処理 | 固定版で確認した箇所 | NikoSync での扱い |
|---|---|---|
| 開始 | OpenZCine の [startLiveView](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L8690-L8772) と SDK の [startPreview](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L293-L408) | 接続済みのセッションを借りて `picture` を要求する。利用者が開始するまで待ち、時計同期、撮影制御、別のイベント読出しを加えない |
| 表示設定 | [サイズと圧縮の選択肢](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/SetupStreamSettings.swift#L60-L133)、[書込みと代替値](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L592-L607)、[OpenZCine の再設定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9162-L9195) | SDK の列挙型から要求値を得る。変更は停止中に限定し、元の設定を保護する。実寸は JPEG を展開して測る |
| 受信・描画 | [先読みと監視](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonLiveViewPump.swift#L99-L241)、[受信時の処理](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9569-L9628)、[縦横の解釈](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPLiveViewObject.swift#L52-L85) | 先読み、連続不良、同一 JPEG の監視は SDK を使用。アプリ側は ImageIO と UIKit で最新画像を表示し、受信と描画を個別に数える |
| 終了 | [stopPreview と取得完了待ち](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L429-L444)、[録画中の背面移行](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9482-L9501) | 取得ループの終了と本体の LV 終了を区別する。録画中の終了要求を通信層でも抑止する。切断時は再接続後に利用者が LV を再開する |

OpenZCine の映像合成、他端末への配信、HDMI 入力は取り込まない。上流での動作例は NikoSync の実機試験とは別に扱う。[実機試験手順](m0/live-view.md)を参照。

## M0-4 の本体操作・撮影制御・通信断

| 調査箇所 | 0.4.0 での扱い |
|---|---|
| OpenZCine の[静止画モード再入場](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L10837-L10855)と[連写時の制御権取得](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L13924-L13964)、SDK の[リモート固定](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L768-L812) | アプリの Remote 選択時にリモート固定を行わない。単写には連写用のモード変更や設定書込みを加えない。本体ダイヤルが維持されるかは実測する |
| OpenZCine の[フレーム間の AF 位置変更と駆動](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9656-L9698)と SDK の[AF モード別判定](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/StillCapture.swift#L208-L244) | 実際の表示範囲を逆変換し、ヘッダーで得た座標系に限り送信。静止画と動画で AF モードを読み分け、位置変更と駆動を区別 |
| SDK の[単写と準備完了確認](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L435-L473)、[録画指令](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L545-L591)、[設定の読書き](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L671-L732) | 接続照合済みのセッションで利用者が明示的に選んだ指令を実行。アプリが開始した録画だけ停止可。絞りは書込み可能な列挙値だけを試す |
| OpenZCine の[イベント受信と切断](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9320-L9368)、SDK の[生存確認応答](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift#L482-L502) | イベント読出しは既存の1か所を維持。アイドルのタイムアウトは無視し、終了と受信したイベントの種類を記録する |
| SDK の[リンク喪失の分類](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonLiveViewPump.swift#L29-L48)と[映像再開・復旧要求の分岐](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonMonitorRuntime.swift#L353-L405) | イベント側と映像側を別記。固定版の復旧要求の分類には理由文字列の既知部分だけを照合し、未知の理由は other とする。通信層の型付きエラーと数値応答を別に残す。SDK 更新時に分類を再試験する |

### 通信断後の復帰と撮影通知（0.4.6）

- OpenZCine は[複数の通信断の報告をまとめる](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L8370-L8396)。[イベント受信の終了も復帰の契機にする](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9320-L9364)。NikoSync は復帰後の再操作を利用者に委ねる。
- SDK は[イベントの生存確認に応答する](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift#L482-L500)。[受信中のタスク取消](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift#L749-L760)は [shutdown で受信を中断する](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift#L652-L667)。終了順序だけから両方のソケットをカメラが切ったとは判定できない。
- [撮影通知をフレーム間で読む処理](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9741-L9766)と[キューを消費する SDK の実装](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L324-L341)を確認した。NikoSync は LV 停止中も同じ読み手を使う。取得間隔は独自設定。
- AF は下記の位置変更直後に駆動する順序に合わせた。再タップでの位置補正と即時タッチ AF の2本指操作は NikoSync 独自の試験。

### 全画面タッチ AF と新しいタップの優先（0.4.5）

- OpenZCine の[映像とタッチ操作の構成](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/MonitorExperience.swift#L277-L334)では AF の有効状態と操作欄の表示を分けている。表示切替には OpenZCine がスワイプ、NikoSync がダブルタップを使う。
- [位置変更と駆動](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9656-L9733)で新しいタップを前の駆動結果の確認より先に扱う。NikoSync もタッチ AF だけは前回の `DeviceReady` を前提にしない。位置変更時の一時的な拒否は [SDK の処理](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L743-L766)に任せる。
- [実機から戻る枠を描く方針](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L11950-L11959)を維持した。駆動前に枠のずれを測り小さなずれを1回補正する処理は NikoSync 独自の実験で、実機での効果は未確認。

### 主 AF 枠とピントを維持する単写（0.4.4）

- [OpenCine のヘッダー定義](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPLiveViewObject.swift#L201-L206)と [OpenZCine の枠表示](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NikonFocusMarks.swift#L58-L78)で先頭が主 AF 枠、後続が被写体の枠と確認した。[タップの座標変換](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L11788-L11822)と同様に描画された映像領域を基準とし、表示切替で領域が変わったら再描画まで入力を見送る。
- OpenZCine は[手動でピントを決めたときとフォーカススタック時](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L13950-L13961)に再 AF を省く。NikoSync では撮影ごとに明示的に選ぶ。SDK の [CaptureSort](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/StillCapture.swift#L142-L149) は通常が `0xFFFFFFFE`、ピント維持が `0xFFFFFFFF`。AF モードでも再 AF を省けるかは SDK 側でも実機確認事項になっている。

### タッチ AF と単写の完了確認（0.4.3）

- OpenZCine は [AF 駆動後](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L9699-L9733)と[撮影後](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L13976-L14009)に、フレーム間で1回ずつ準備状態を問い合わせる。NikoSync も LV 中に完了まで待つループを外した。AF の結果は利用者に明示するため、回数を4回に固定せず、時間を基準に確認する。
- [映像の先読み](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonLiveViewPump.swift#L168-L202)と[通信の直列化](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPIPTransport.swift#L362-L377)を確認した。アプリは次の JPEG 展開完了を待たずに操作を開始する。撮影設定の事前確認と録画中の保護は維持する。
- SDK は [AF 枠を拡大範囲の座標に変換](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/PTPLiveViewObject.swift#L704-L728)し、[位置変更時に全体座標に戻す](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L743-L755)。NikoSync は表示の回転・切り抜きを補正し、表示後に拡大範囲が移動した場合は古いタップを破棄する。

### ビルド8の通信断で分かること

[M03-AP-03](m0/results.md) の `lost` は [0.3.1 のイベント監視終了](https://github.com/fluxrozin/nikosync/blob/1f1123781d1eb1ba59e833a8e507f70c3b351457/NikoSync/ConnectionModel.swift#L262-L284)と[映像側の復旧要求](https://github.com/fluxrozin/nikosync/blob/1f1123781d1eb1ba59e833a8e507f70c3b351457/NikoSync/LivePreview.swift#L173-L187)で共通だった。描画済みで再開試行0回のため、最初のフレームの失敗、再開失敗、複数回の停止から復旧を断念した経路は該当しない。映像取得中のリンク喪失またはイベント受信側の異常終了が残る。単に映像取得が Busy を返しただけなら、固定版では再開試行を経る。今回の切断を Busy や特定の本体操作のせいと断定できない。新しい[実機試験](m0/controls.md)では、各操作の目印と両経路の記録を突き合わせる。

## 表示と保存を分ける根拠

1. **イベントの読み出し**　GetEventExは読み出し時にキューをクリアする。[実装](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L324-L339) はエラーや正常応答以外でも空配列を返す。端末側で「新着なし」と「読み出し失敗」を区別できない場合があり、イベントだけで全件転送の完了を判定できない。
2. **連写**　[アプリ側の即時表示](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L12912-L12933) は一連の連写終了後に最後の1枚をレビューし、前の表示タスクをキャンセルする。[本体撮影フィルター](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L317-L350) は本体側イベントを800ミリ秒の静穏期間でまとめ、アプリ撮影後は4秒間、後続イベントで延長しながら重複扱いする。実際の本体撮影が直後に混在する場合もあるので保存判定に使わない。
3. **レビュー用の制限**　[方針定数](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L27-L42) は最大64件の通知、探索窓4秒、150ミリ秒間隔、表示画像は60,000,000バイト未満。[通知収集](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L123-L171) は件数超過時に古い通知を捨てる。いずれも表示用の設計値で、カメラの性能上限ではない。
4. **RAW+JPEGとNEF**　[同一カットの候補選び](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NikonStillReview.swift#L68-L83) はJPEG等を優先する。NEF単独では先頭を調べ、埋め込みJPEGを部分取得する。RAW原本の保存や現像は別処理。[iOSの表示処理](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L12939-L12979) は画面サイズに縮小しているので、瞳の等倍確認には高解像度の画像から対象部分を取り直す。
5. **永続保存**　NikonMediaBrowseのthumbnails、transfers、deletionはこの版ではnil。原本の分割転送は [NikonMediaObjectTransfer.stream](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/MediaLibrary.swift#L1147-L1185) が実例であり、iOSアプリ側がファイル寿命を管理する。標準の分割サイズはWi-Fiで1 MiB、USBで4 MiB。[テザーセッションの抽出](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineMedia/MonitorMediaTetherSession.swift#L62-L81) は時計差5秒を許容した一覧フィルターで、永続的な転送台帳を提供しない。

## 再配布前の確認先

| 部品 | 原資料の方針と確認項目 |
|---|---|
| OpenCineNikonと依存先 | [Apache 2.0全文](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/LICENSE) と [OpenCine NOTICE](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/NOTICE) を同梱。初期版はNOTICE原文を保持し、採用モジュールを併記する。[第三者告知](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/THIRD-PARTY-NOTICES.md) を更新時に確認 |
| OpenZCineのコードもコピーする場合 | [OpenZCine NOTICE](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/NOTICE) の関連表示も追加。共通のApache全文は両者に適用されることを明記すれば重複掲載は不要 |
| Wang Yuehua氏のR3D NE Monitor | **除外**。[個別許諾の記録](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/THIRD-PARTY-NOTICES.md#L49-L65) にはOpenZCineへの収録承認とクレジットについて記載があるが、別アプリへの再配布許諾を確認できない。[Swift内の埋め込み](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/Sources/OpenZCineCore/MonitorLUTContributedTable.swift#L1-L17) と [参照経路](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/Sources/OpenZCineCore/MonitorLUT.swift#L86-L92) がある。メニューを隠すだけで済ませない。採用する場合は別途権利範囲を確認する |
| MonitorUI | 初期版では除外。使う場合、SoraはSIL OFL 1.1、LucideはISCと一部MIT、Tabler由来の図形はMIT。配布する各素材のライセンス・著作権表示を残す |
| ZIPFoundation | OpenZCineのiOS本体は0.9.20、MIT。LUTアーカイブを扱わない初期版では除外 |
| Sentry | [Xcodeリンク設定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner.xcodeproj/project.pbxproj#L1498-L1527)、[別パッケージ](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Packages/OpenCineSentryApple/Package.swift#L10-L27)、[診断送信の構成](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/ReliabilityDiagnostics.swift#L6-L58) を確認。OpenZCineのiOS本体にはsentry-cocoa 9.24.0が入る。送信が有効かとSDKの同梱は別問題。フォーク時は[MIT](https://github.com/getsentry/sentry-cocoa/blob/9.24.0/LICENSE.md)と[付属の第三者告知](https://github.com/getsentry/sentry-cocoa/blob/9.24.0/THIRD_PARTY_NOTICES.md)も確認。推奨構成では依存しない |
| Nikon SDKとlibgphoto2 | [出典の説明](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/docs/nikon-sdk.md)、[管理者のSDK契約に関する説明](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/docs/nikon/README.md) と [外部参照](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/THIRD-PARTY-NOTICES.md#L67-L74) を確認。管理者はMTP仕様書の参照契約を持つと説明。SDKファイル・libgphoto2コードの再配布はないとの記載。採用経路でリンク依存は見当たらず、LGPLをアプリ全体に適用すべき根拠は確認できない。管理者の契約が継承されるとは扱わず、自分でSDKを使う場合は[ニコンの条件](https://sdk.nikonimaging.com/apply/)を別途確認 |

[Apple審査ガイドライン4.1、5.2.1](https://developer.apple.com/jp/app-store/review/guidelines/)を踏まえ、独自アイコン・名称・操作画面を使用する。対応機種は説明欄で必要な範囲に絞り、ニコン公式・提携・認定と誤認させない。類似UIのまま名称を替えた提出には模倣の審査リスクがある。

## 上流の試験と回帰項目

| 確認内容 | 結果 |
|---|---|
| [OpenCineの固定版CI](https://github.com/erik-sutton95/OpenCine/actions/runs/52868293879) | SwiftパッケージのmacOSホスト試験・iOSビルドのジョブは成功。独自アプリと実機の組合せは未検証 |
| [OpenZCineの通常CI](https://github.com/erik-sutton95/OpenZCine/actions/runs/52876354829) | Native Swift/iOSは成功。共有シナリオのiOS検査はスキップ |
| [同じOpenZCine版の夜間試験](https://github.com/erik-sutton95/OpenZCine/actions/runs/53024633505) | [iOSのテストログ](https://github.com/erik-sutton95/OpenZCine/actions/runs/53024633505/job/164186353126)の集計の一つは756件中743成功・6失敗・7スキップ。縦画面ヘッダーのアクセシビリティ等で失敗。[共有シナリオ](https://github.com/erik-sutton95/OpenZCine/actions/runs/53024633505/job/164186353162)でもLUT操作や比較画面等の失敗あり。これらはZRのPTP通信不良を示す結果ではない |
| 上流の自動試験 | [開始禁止・Busy](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Tests/OpenCineNikonTests/NativeLiveViewEntryTests.swift#L10-L58)、[ライブビューの休止と回復](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Tests/OpenCineNikonTests/NikonLiveViewPumpTests.swift#L9-L156)、[レリーズ制御](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Tests/OpenCineNikonTests/NativeStillCommandAdmissionTests.swift#L114-L178)、[NEF・キャンセル・連写](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Tests/OpenCineNikonTests/NikonStillReviewTests.swift#L128-L243)、[サイズ境界と部分転送](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Tests/OpenCineNikonTests/NativeObjectTransferTests.swift#L8-L100) を確認。機材固有の動作を模擬テストだけで確定することはできない |

**USB-Cには追加検証が必要。** [ZR接続ガイド](https://opencapture.org/openzcine/docs/devices/zr/connection/) はiOSのImageCaptureCore経路の実機検証を保留としている。[USB接続時の代替処理](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Sources/OpenCineNikon/NativeCameraSession.swift#L1862-L1875) はリモートモードに切り替える場合がある。[写真モード再入場](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/ios/Runner/NativeAppRoot.swift#L10845-L10854) では本体操作を戻す処理もある。接続、映像、ボディ側の物理シャッター、アプリからのレリーズを別項目で評価する。[ニコンのZR取扱説明書](https://onlinemanual.nikonimglib.com/zr/ja/09-09-10.html)の「iPhone」はNX MobileAir向けなので、自作アプリの必須設定とはみなさない。

[USB再接続とZRでの接続失敗報告 #254](https://github.com/erik-sutton95/OpenZCine/issues/254)、[ZRのDXモード停止履歴 #283](https://github.com/erik-sutton95/OpenZCine/issues/283)、[Z6IIIでの撮影直後表示 #273](https://github.com/erik-sutton95/OpenZCine/issues/273)はいずれもクローズ済み。現行版の既知不具合と断定せず、回帰確認に使う。

## 仕様・手順の確認先

- ニコン ZR取扱説明書　[ネットワークの併用制限](https://onlinemanual.nikonimglib.com/zr/ja/09-09.html) ／ [PCと接続](https://onlinemanual.nikonimglib.com/zr/ja/09-09-06.html) ／ [USB](https://onlinemanual.nikonimglib.com/zr/ja/09-09-10.html)
- ニコン ZR記録仕様　[ファイルサイズと連続撮影可能コマ数](https://onlinemanual.nikonimglib.com/zr/ja/15-11.html) ／ [副スロットの機能](https://onlinemanual.nikonimglib.com/zr/ja/09-03-45.html) ／ [RAW記録](https://onlinemanual.nikonimglib.com/zr/ja/09-03-08.html)
- OpenZCine開発者資料　[接続](https://opencapture.org/openzcine/docs/devices/zr/connection/) ／ [トランスポート](https://opencapture.org/openzcine/docs/protocol/ptpip-transport/) ／ [ライブビュー](https://opencapture.org/openzcine/docs/protocol/live-view/) ／ [ZR撮影制御](https://opencapture.org/openzcine/docs/devices/zr/controls/) ／ [画像転送](https://opencapture.org/openzcine/docs/devices/zr/media/)
- Apple　[ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore/) ／ [バックグラウンド移行時の処理](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time) ／ [App Reviewガイドライン](https://developer.apple.com/jp/app-store/review/guidelines/)
- Apache　[License 2.0 原文](https://www.apache.org/licenses/LICENSE-2.0) ／ [FAQ](https://www.apache.org/foundation/license-faq.html)
