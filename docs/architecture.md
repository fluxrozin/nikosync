# 設計方針

[文書一覧](README.md) · [写真管理とデータ保全](media.md) · [上流の参照先](references.md)

M0-2 では [NikoSyncApp](../NikoSync/NikoSyncApp.swift) の起動画面を [Wi-Fi 接続](../NikoSync/ConnectionView.swift)にした。利用者が検索または接続を選ぶと通信を開始する。M0-1 の [オフライン診断](../NikoSync/NikonAdapter.swift)も引き続き利用できる。撮影、レビュー、保存の構成と型名は以降の設計案。

## 環境と依存境界

- 初期対応はiPhone、iOS 17以上を暫定下限とする。iPadの横長画面、縦横回転、Dynamic Type、VoiceOver、日英ローカライズに初期から備える。依存のSwift tools 6.0に対応するXcodeを選び、実際のXcode、Swift、SDK、OSの版を記録する。
- Windows 11・WSL2 Ubuntu で開発する。GitHub Actions の macOS ランナー（GitHub 提供）で Simulator 試験と、実機向けのビルド・署名・TestFlight への送信を行う。手元の Mac は使わない。CI での試験、署名と送信、iPhone での起動を別々に確認する。[配布手順](release.md)と[検証版の提案](development.md)を参照。
- 制御はSwift Concurrency、表示はSwiftUI。必要な箇所だけUIKit、ImageIO、Core Image、Metal、Vision、Core ML、PhotoKitを使う。履歴・転送台帳は永続化し、SwiftDataまたはSQLite等を既存構成・障害復旧試験で選ぶ。大容量画像はファイルとして管理する。

| 項目 | 基準 |
|---|---|
| 直接依存 | [OpenCine](https://github.com/erik-sutton95/OpenCine/tree/0a4d93f49f60c0473d78551e57caebb2ed84eab3) のSwiftPM製品 `OpenCineNikon` |
| 動作・設計の参照 | [OpenZCine](https://github.com/erik-sutton95/OpenZCine/tree/f472d186bf79dfcb137d8f98926c4103e16676e9) と [固定版の指定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/opencine-pins.txt) |
| 基盤の依存 | OpenCineCore、OpenCineMedia、OpenCineCameraVocabulary、OpenCineGyro、間接的にOpenCineMotion。追加の表示補助にOpenCineAppleを検討 |
| 採用しない初期依存 | OpenZCine本体、OpenZCineCore、MonitorUI、ZIPFoundation、Sentry、Frame.io、外部配信、Android用製品、Nikon公式SDK |

[OpenZCine の固定指定](https://github.com/erik-sutton95/OpenZCine/blob/f472d186bf79dfcb137d8f98926c4103e16676e9/opencine-pins.txt)と照合したリビジョンは次のとおり。

| リポジトリ | 固定リビジョン | 用途 |
|---|---|---|
| OpenCine | `0a4d93f49f60c0473d78551e57caebb2ed84eab3` | SwiftPM で `https://github.com/erik-sutton95/OpenCine.git` と revision を指定し、OpenCineNikon のみを直接リンク |
| OpenZCine | `f472d186bf79dfcb137d8f98926c4103e16676e9` | 設計と動作例の参照用 |

OpenCine の [Swift tools 指定と OS 下限](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Package.swift#L1-L57)、[製品宣言](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Package.swift#L99)、[Nikon ターゲット](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Package.swift#L308-L311)、[間接依存](https://github.com/erik-sutton95/OpenCine/blob/0a4d93f49f60c0473d78551e57caebb2ed84eab3/Package.swift#L286)を確認した。パッケージの iOS 下限は 17。アプリでの解決、公開 API の利用、リンク、同梱物の検証状況は [M0-1 の記録](m0/results.md)を参照。

Xcode プロジェクトのパッケージ依存に固定 URL・revision・製品を指定し、[Package.resolved](../NikoSync.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) を管理する。隣接する OpenZCine のチェックアウトは不要。上流のmainを自動追従しない。APIが異なる場合は固定版の公開宣言を確認し、アダプター内で吸収する。固定版の不具合を理由に無断で全面フォークしない。更新候補は差分、ライセンス、回帰試験を比較する。

## 制御とデータの流れ

撮影セッションは接続を張り直しても継続できる。接続の世代が変わるたびに古い応答を無効にし、カードを再照合する。

```mermaid
flowchart TD
    UI["SwiftUI"] --> APP["撮影セッションと操作状態"]
    APP --> PORT["CameraService"]
    PORT --> REAL["OpenCineNikon アダプター"]
    PORT --> DEMO["仮想カメラ・匿名化した記録再生"]
    REAL --> LINK["Wi-Fi または USB-C"]
    PORT --> LV["ライブビュー表示"]
    PORT --> EVT["撮影イベントとカード差分の照合"]
    EVT --> LEDGER["カット情報と対象ファイルの保存予定を記録"]
    LEDGER --> VIEW["最新写真の表示・解析"]
    LEDGER --> SAVE["永続転送キュー"]
    SAVE --> STORE["端末内ファイルの検証・確定と台帳更新"]
    STORE --> OUT["保存先別の書き出し"]
```

保存予定の記録後はレビューと転送を独立させる。原本の転送完了を待たずに表示を開始し、表示の取り消しは保存に伝えない。

| 境界 | 責務 |
|---|---|
| CameraService | 接続、切断、能力、プロパティ、ライブビュー、撮影、イベント、記録媒体、部分読取を独自型で公開。実機、デモ、匿名化した記録再生を差し替え可能にする |
| ConnectionCoordinator | 接続先、ペアリング、許可、接続世代、復帰、タイムアウト、明示切断の管理。1ボディに接続を多重生成しない |
| CommandScheduler | 共有PTPセッションの優先順位と処理量を制御する。上流の直列化・イベント管理と競合する第2の通信ループを作らない |
| LiveViewPipeline | JPEGとヘッダーの取得、最新フレーム優先のデコード、座標変換、描画、遅延・停止監視 |
| CaptureCoordinator | 設定の読戻し、AF・撮影・録画の状態、押下と解放、指令の実行結果と実際の記録の対応付け |
| MediaReconciler | カードごとの初期一覧、イベント取り込み、差分照合、RAWペア・連写・バックアップの関係付け |
| ReviewPipeline | サムネイル、プレビュー、高精細切り出し、追従・固定表示。遅れて届いた旧画面を破棄する |
| TransferQueue / LibraryStore | ファイル単位の予定、再試行、部分転送、永続化、書き出し、容量と復旧。表示のキャンセルに巻き込まない |
| Analysis / Diagnostics | 端末内解析、負荷制御、匿名化した構造化ログ、計測と集計。解析不能でもシャッターは使える |

名前は設計例。M0は少数のターゲットとテスト可能な境界から始める。UI更新はMainActor、通信状態・転送の共有状態はactor等で所有者を決める。画像デコード・解析・ファイルI/Oでメインスレッドを塞がない。接続世代が古いコールバックは新しいセッションに反映しない。

## 接続状態と復帰

1. 未接続から探索・選択、許可・承認、接続中、能力取得を経て利用可能にする。拒否、取消、Busy、通信失敗、カードなしを区別する。
2. スリープ、圏外、背面移行、切断で中断したら転送状態を保持し、映像と解析を停止する。待機時間に上限を設け、手動切断時は自動再接続を止める。
3. 復帰時はボディとプロファイルを照合し、能力を再取得する。別ボディ・別カード・列挙失敗を区別し、同一性が確認できた対象のみ再開する。元の基準一覧と照合し、中断中の新着を回収する。

### Wi-Fi

ZR の［PCと接続］からカメラ AP と［カメラコントロールモード］を試す。[ニコンの説明](https://onlinemanual.nikonimglib.com/zr/ja/09-09-06.html)は PC 向けで、NikoSync での動作は M0-2 で確認する。PTP/IP、TCP 15740、Bonjour `_ptp._tcp` を基準に上流の探索を優先する。再接続で GUID を維持し、IP 単独で相手を判定しない。承認時の AP 再起動後に再接続できることを確かめる。

- [ConnectionModel](../NikoSync/ConnectionModel.swift) が接続処理を1つに制限する。承認直後は登録を保存して仮接続を閉じる。カメラ AP では最長90秒、前面で承認先の TCP 15740 を確認する。応答が途切れた後に再び受け付けるまで PTP/IP の初期化を待つ。ルーターと iPhone 共有では5秒後に照合する。保存先への接続中に一時的な通信エラーや Busy があれば1回再試行する。承認コマンドは再送しない。確立後の通信断や背面移行からの復帰時は自動再接続を1回試みる。手動切断時は停止する。
- [WiFiCamera](../NikoSync/WiFiCamera.swift) は OpenCineNikon の探索と PTP/IP を使用する。制御モードに入る前に機種と個体番号を検査し、再接続時は保存した個体番号のハッシュと照合する。個体を識別できなければ中止する。イベント用ソケットの受信タスクを接続の管理タスクから分離した。映像断で受信を止めても復帰処理は続ける。手動切断は両方を止める。
- 0.2.3 では「カメラ AP」→「自動検出して接続」で保存先の TCP 15740 を優先する。未登録または応答がない場合、約45秒を上限に Bonjour と Wi-Fi 内の応答確認を繰り返す。Bonjour が空のときだけ Wi-Fi のプライベート IPv4 とネットマスクから端末の /24 を上限に範囲を決める。保存先とゲートウェイを優先し、以降は32件ずつ応答のある組まで確認する。取得した候補が1件ならそのまま接続し、複数なら利用者が選ぶ。応答だけで機種を決めない。ルーター・iPhone 共有では Bonjour と手入力を使う。
- 端末の UserDefaults に接続用 GUID、1台分の登録（ローカル IPv4、接続方式、個体番号のハッシュ、確認状態）、最大100件の試行記録を保存する。確認番号は保存しない。「登録を忘れる」で GUID を残して登録と記録を消す。利用者が共有できる項目は[試験手順](m0/wifi.md)を参照。

### USB-C

ImageCaptureCore とデータ通信用ケーブルで MTP/PTP を試す。[ZR の USB 設定](https://onlinemanual.nikonimglib.com/zr/ja/09-09-10.html)の［iPhone］は NX MobileAir 用で、内蔵通信や給電に制約がある。NikoSync の必須設定とはしない。USB ストリーミング（UVC/UAC）は別経路。制御モード切替が本体操作に及ぼす影響は M0-8 で確認する。

## M0-3 のライブビュー

- [LivePreview](../NikoSync/LivePreview.swift) は照合済みの `NativeCameraSession` を借り、`NikonMonitorRuntime(ownsLink: false)` で表示用ストリームを1本だけ動かす。明示的に開始するまで映像を要求しない。イベント用ソケットの読出しは引き続き ConnectionModel が所有する。LV 開始時に PTP セッションや撮影通知用の読み手を増やさない。
- [WiFiCamera](../NikoSync/WiFiCamera.swift) の通信処理で表示用サイズと圧縮の元の値を控える。読めた項目だけ SDK の書込みを許可し、成功応答を記録する。停止時は先読み完了後、アプリが開始した LV のみ終了する。現在値が書込み時と一致する場合のみ値を戻す。録画イベントまたはヘッダーが録画中を示す間は LV 開始・終了と表示設定の変更を抑止する。通信断、録画中、カメラ側の拒否では復元が完了しない場合がある。
- SDK が次の1枚を先読み中に ImageIO で JPEG を展開する。メインスレッド外で1枚ずつ処理し、8 MiB、1辺4096画素、総画素数4,194,304を上限とする。[描画面](../NikoSync/PreviewView.swift)は最新の1枚だけを参照し、UIKit の描画が重なった場合も同一フレームを二重集計しない。直前と同じ JPEG・回転は再描画せず、SDK の監視を継続する。
- [計測](../NikoSync/PreviewMeter.swift)は単調時計を使用。フレーム履歴を保持せず、1秒ごとの fps とアプリ内遅延の度数分布を集計する。実際の被写体から画面までの遅延は別に測る。[記録仕様と実機確認](m0/live-view.md)を参照。

## M0-4 の本体操作とアプリ制御

- [CameraControls](../NikoSync/CameraControls.swift) が照合済みの接続に対し、同時に1件だけ操作を受け付ける。PTP/IP 通信は SDK が直列化する。LV 中の AF 駆動・単写後はフレーム間で1回ずつ完了を確認する。処理中の応答があれば40 ms 以上空け、単写は2秒、0.4.5 から AF は5秒で新しい確認を打ち切る。新しいタップは前回の AF 完了待ちだけを終了できる。終了時は操作を取り消して処理中の指令が終わるまで待つ。切断をまたいで再送しない。
- 0.4.5 のタッチ AF は、利用者のタップとダブルタップを区別する。最初に触れた時の描画範囲と位置を保持し、表示条件の変更時は送らない。前回の合焦失敗を新しいタップへの拒否と混同しないよう、AF 位置変更前に準備状態を問い合わせない。映像の鮮度、撮影モード、フォーカスモード、録画状態の確認は継続する。
- 0.4.6 では最初の位置変更後の枠待ちを廃止した。静止画 AF-S で拡大・被写体検出・追尾のない単一枠が2フレーム以上安定していた場合に、直前の結果を次のタップに限って使う。6秒未満、同じ表示条件、同じ枠、各軸で枠寸法の1/8以内の再タップが対象。中心との差が1/4を超える軸だけ逆方向に最大1/2補正する。1.5倍を超えるずれ、画面の座標範囲外、補正の連鎖を避ける。黄丸と実線は元の入力と ZR が返した主枠を示す。効果は実機で確認する。
- [操作試験](m0/controls.md)のモードはアプリ側の権限と記録条件を表す。カメラの Remote 固定と連写枚数設定は使わない。単写は開始応答と DeviceReady の結果を区別し、絞りは列挙値と読戻しで変更・復元を確認する。録画は開始した接続とイベント・ヘッダーの状態を照合する。
- [通信処理](../NikoSync/WiFiCamera.swift)で接続ごとに直近32件のイベント、通常と異なる応答、指令を保持する。映像の取得だけは Busy 系の明示的応答に対して100 ms 間隔で最大4回再要求する。再要求は初回から600 ms 未満の間に限り、各要求は SDK の独立したトランザクションとして扱う。拒否を理由にシャッターや録画を再送しない。
- [座標変換](../NikoSync/ControlPolicy.swift)は UIKit の描画矩形を使う。全体表示では余白を除外し、拡大時は画面外に延びた部分を含む矩形を基準にする。ZR の回転を逆変換し、ヘッダーの座標系で AF 位置を要求する。カメラ側の拡大窓は SDK が補正する。0.4.4 では回転や表示モード変更で描画条件が変わった時点で古い入力を無効にする。タップ後の主 AF 枠とタップ位置の差は当初の表示条件で測る。選択中の被写体枠は別に描く。
- 0.4.4 の「現在のピントで撮影」は接続先が `InitiateCaptureRecInMedia` を宣言した場合だけ許可する。選択は1回の要求に閉じ、通常の撮影と同じモード・ドライブ・シャッター速度・準備状態の確認を行う。失敗後に撮影方法を変えて自動再試行しない。

## M0-5 の撮影通知

[LivePreview](../NikoSync/LivePreview.swift) の接続期間中、対応機で `GetEventEx` を一度に1件だけ実行する。映像停止時は750 ms 周期（0.6.0 だけ400 ms 以上。電子音が抜けたため 0.6.1 で戻し、切り分け用に選択できる）、映像中はフレームの区切りで前回応答から400〜2000 ms 経過後に試す。通信時間が長いほど間隔を広げ、操作処理中は発行を見送る。イベントソケットからの通知も同じ接続内の集合で照合する。`ObjectAdded` の有効なハンドルを重複排除し、`CaptureComplete` は別に数える。切断時にハンドルを破棄する。

0.5.0 の [CardLedger](../NikoSync/CardLedger.swift) が通知とカード別のハンドル一覧を照合する。

- 接続直後の一覧を基準とし、以後の差分を新規とする。通知の有無と前後で分けて数える。基準に含まれ、通知も届いたファイルは新旧不明とする。
- 固定版の `mediaHandleSnapshot` を使い、一覧の取得失敗を空のカードと区別する。0.5.1 から、`0x2013`（利用不可）と `0x2008`（無効な ID）を返した保存先はカードなしとして扱い、失敗に数えない。失敗したカードは前回の状態を保つ。一覧から消えたカードは、次に現れたとき基準を取り直す。
- 照合は LV 停止中、操作処理中でも録画中でもないときに限る。LV や操作が始まれば PTP 処理の切れ目で中止し、後でやり直す。間隔は10秒以上、かつ前回の所要時間の20倍以上とする。
- 新規ファイルだけ `GetObjectInfo` で種別を読む。ハンドルとファイル名は保存しない。

再接続をまたぐ基準の引継ぎ、永続台帳、保存のための転送は未実装。

## M0-6 の撮影後の写真表示

[ShotReview](../NikoSync/ShotReview.swift) が通知とカード差分の両方から新しいファイルを受け取り、最新の1カットだけを表示する。

- 通知の到着順を撮影順とみなし、新しい方から `GetObjectInfo` を読む。固定版の `NikonStillReviewSelection` で同じカットの JPEG・HEIF を RAW より優先する。組の片方が遅れて届いても別のカットにしない。
- サムネイルは `getUprightThumb`、鮮明な画像は `NikonStillReviewImageReader` で読む。向きを反映し、長辺3072画素以下に縮小して展開する。
- 新しいファイル、LV、操作を検知すると、次の分割読取の前で止める。Swift のタスクは取り消さない。取消しは SDK の通信に割り込むため、切断処理のときだけ使う。
- 差分だけで見つけたファイルが表示中のカットより古ければ表示しない。表示を省いても、将来の保存対象からは外さない。
- 読めないファイルは検出から4秒まで再試行する。サムネイルも写真も読めなければ、前の写真を消す。
- 0.6.1 では、撮影後の読取を「なし」「サムネイル」「鮮明まで」から選べる。分割の最大値も約1 MB と256 KiB から選べる。電子音への影響を調べるための設定で、製品の機能ではない。

## 共有セッションの制約

- **イベントの読出しは1か所。** 上流のポーリングと競合させない。LV 停止中にも読めるか、LV 開始・停止時に読み手が二重にならないかを M0-5 で検証する。空応答だけでは同期完了にできない。[表示と保存を分ける根拠](references.md)を参照。
- **撮影指令は結果を照合。** 押下・解放と記録の有無を追跡する。応答消失時は状態を取得し、無条件に再送しない。取消・画面遷移・中断時にはアプリが始めた操作だけ安全に終了を試みる。判定不能なら本体での確認を促す。
- **通信の優先順位は分割境界で反映。** 停止・解除・レリーズを優先し、進行中の PTP 処理を強制中断しない。イベント照合と転送が長時間待たされていないか監視する。詳細は[製品要件 L01〜L05](requirements.md)を参照。

## 未決事項

M0-1 で依存解決と必要権限、M0-4〜6 で本体操作・イベント・画像の取得経路、M0-7〜9 でカードの識別、分割読取と再開の可否を判断する。永続化方式は強制終了からの復旧試験を踏まえて選ぶ。描画・熱・電池の調整値は M0-3、10 の結果で見直す。
