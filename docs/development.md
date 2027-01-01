# 開発・試験環境と配布前の確認事項

[文書一覧](README.md) · [上流と権利関係の参照先](references.md) · [成果物と報告](roadmap.md)

## 作業の範囲

実装着手時に作業ディレクトリ、適用される `AGENTS.md`、Git の状態、既存構成とツールを確認する。名前は[命名表](README.md)に従い、既存の識別子、署名、保存データ、CI との互換性を保つ。既存 Bundle ID は無断で変更しない。

未コミットの変更、原画像、カード内データを保護する。明示的な依頼があるまでコミット、push、PR 作成、外部公開、ストア提出、課金を伴う操作は行わない。

M0 着手時は短い実行計画を示し、固定版の依存、実装、ライセンスを確認して M0-1 から進める。実機がない場合も独立して進められる試験、計測、集計、手順を整える。実際のコードや実測と原資料の差は根拠とともに残す。製品 UI の装飾、AI 学習、他社機種、広告、課金は後段とする。

## デモと自動試験

1. カメラなしでUIを操作できるデモを初期から提供する。実機と明確に区別し、架空の設定、権利確認済みのサンプル、人工的なテストパターンを使用。接続、LV、設定変更、疑似撮影、連写、転送、カード満杯、電池低下、権限拒否、通信断、復帰を再現する。
2. 疑似時計、固定シード、差し替え可能なファイルストアを使う。イベントの遅着・欠落・逆順、古い接続の応答、範囲外AF、撮影指令の応答消失、重複登録、異なるカードの同名画像、壊れたプレビュー、NEFの向き、転送中の再起動、0バイト応答、4GiB境界をテストする。
3. デモ撮影から画像選択、最新追従、被写体モードの閲覧制限、再接続までをUI試験にする。実機記録再生には個人情報を除去した最小の合成イベントや許可済みデータを使用し、無加工の通信キャプチャをリポジトリに入れない。
4. カメラ本体での試験は実験条件を記録して同じ順で反復する。ZRのDX連続表示、USB抜き差し、短い背面移行、RAW＋JPEGの遅着、露出モード変更後の表示は回帰項目として維持する。

被写体モードなど製品機能に依存する UI 試験は、その機能を導入した段階で追加する。M0 の必須模擬試験は[試験計画](m0/test-plan.md)を参照。

## ビルド環境と実機確認（決定）

手元の Mac は使わない。当面は有料の Apple Developer Program に加入せず、TestFlight も使用しない。自分の iPhone で検証するため、CI の成果物は未署名 IPA とする。

| 環境 | 作業 |
|---|---|
| Windows 11・WSL2 Ubuntu | 編集、Git 操作、Apple 環境に依存しないテスト、匿名化した結果の集計 |
| GitHub Actions の macOS ランナー（GitHub 提供） | Xcode で依存解決、Simulator 試験、汎用 iOS 端末向けビルド。未署名 IPA を Actions の成果物として保存 |
| Windows 11 | 対象ビルドの IPA をダウンロードし、導入ツールで署名して手元の iPhone にインストール |
| 手元の iPhone と Nikon ZR | 起動、接続、撮影、転送、性能の実測。診断画面と匿名ログで挙動を確認 |

- 純粋な状態遷移、台帳、照合ロジック、ログ集計等は可能な範囲でLinuxでもテストできるように分ける。Darwin依存のセッション、ImageCaptureCore、SwiftUIをLinuxで動かせると仮定しない。
- macOSランナーの待ち時間を考慮し、軽い検査とApple環境必須の検査を分ける。SwiftPMのキャッシュキーには依存ロック、Xcode、OS、アーキテクチャを含める。重複する通常ビルドの取消、手動起動、対象パス、テストの分割を検討する。
- CIには実在する共有scheme、利用可能な Simulator、Xcode版、依存解決、テスト、汎用端末ビルド、結果の保存を設定する。READMEに実際に使ったコマンドと未実行コマンドを区別して記載。不要な有料ランナーや大量ジョブを自動起動しない。
- Apple Account の認証情報、署名鍵、プロビジョニングプロファイルはリポジトリ、CI、成果物に入れない。Apple へのアップロード工程は設けない。

## ビルドとテスト

[iOS ワークフロー](../.github/workflows/ios.yml) は `main` へのアプリ、テスト、Xcode プロジェクト、ビルドスクリプト、ワークフローの変更で起動する。ドキュメントだけの変更では起動しない。手動で再実行するには [Actions](https://github.com/fluxrozin/nikosync/actions/workflows/ios.yml) で **Run workflow** を選ぶ。

macOS ランナーがリポジトリのルートで実行する手順は次のとおり。手元の Windows で Xcode コマンドを実行する必要はない。

| 手順 | 確認内容 |
|---|---|
| `bash scripts/ios.sh resolve` | Xcode・Swift・SDK の版を出力し、OpenCine のチェックアウトを依存ロック、表示用 SHA、同梱する LICENSE・NOTICE と照合 |
| `bash scripts/ios.sh package` | 共有スキーム NikoSync の Release を実機用にビルドし、署名の有無、プラットフォーム、リンク先、IPA の内容を確認 |
| Actions の成果物を保存 | `build/NikoSync-unsigned.ipa` をそのまま14日間保存。ビルド番号は Actions の実行番号。SHA-256 はビルドログに出力 |
| `bash scripts/ios.sh test` | 利用可能な iPhone Simulator で Debug のアプリを起動し、[オフライン診断](../NikoSyncTests/NikoSyncTests.swift)と[接続状態・模擬 PTP 応答](../NikoSyncTests/ConnectionTests.swift)を XCTest で確認 |

IPA のアップロード後にテストを行う。実行結果ではテスト工程の成否も確認する。取得した IPA は WSL2 でも `python3 scripts/verify_ipa.py <IPAのパス>` で対象機器・識別子・同梱ファイルを再検査できる。署名そのものはランナーの `codesign` で確認する。

M0-2 と M0-3 は、[Info.plist](../NikoSync/Info.plist) にローカルネットワークの利用説明と Bonjour の `_ptp._tcp` を宣言する。IPA 検査ではこの2項目と余分な用途説明がないことを確認する。Wi-Fi 参加は手動で、USB、位置情報、内蔵カメラ、写真ライブラリへのアクセスは要求しない。起動だけで探索を始めない。

「オフライン診断とビルド情報」→「OpenCine とライセンス」から、採用モジュールと [LICENSE](../NikoSync/ThirdPartyNotices/OpenCine/LICENSE)・[NOTICE](../NikoSync/ThirdPartyNotices/OpenCine/NOTICE) を確認できる。

## 未署名 IPA からの実機導入（未検証）

[通常の iOS は実行コードに署名を要求する](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web)。未署名の状態で Windows に渡し、iPhone への導入時に署名する。導入ツールの選定と NikoSync での動作確認は未完了。

1. CI では実機向けのアプリを `Payload/NikoSync.app` として IPA にまとめ、ビルド識別子とともに保存する。Simulator 用アプリは含めない。
2. Windows で対象の IPA を取得する。無料の Apple Account で署名・導入できる第三者製ツールの候補に [Sideloadly](https://sideloadly.io/) がある。利用前に認証情報の扱いを確認する。
3. iPhone で必要に応じて [デベロッパモード](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/)を有効にし、起動したビルドの識別子を照合する。ローカルネットワークや USB カメラへのアクセスは実機で確認する。
4. [無料アカウントのプロビジョニングプロファイルは発行から7日間有効](https://developer.apple.com/help/account/basics/about-your-developer-account)。コードに変更がなければ同じ IPA を使って署名を更新する。元のアプリを削除せずに更新し、設定・転送台帳・保存画像の引き継ぎを試験用データで確認する。

## 検証版の実行時設定（提案・未採用）

検証版には設定と計測結果を確認する専用画面を組み込む。Mac のデバッガや開発サーバーへの常時接続を前提にせず、ZR の Wi-Fi に接続したまま端末内で試行を繰り返せるようにする。

| 変更例 | 反映方法 |
|---|---|
| 表示倍率、ガイドの濃さ、表示 fps 上限 | あらかじめ用意した範囲で画面から即時変更 |
| プレビュー寸法、差分照合の間隔、転送の分割サイズ | 設定を保存し、次の試行開始時に反映。進行中の撮影・転送には割り込まない |
| Swift／SwiftUI の修正、新しい画面構造、通信・復旧ロジック、依存や権限の変更 | GitHub Actions で未署名 IPA を再生成し、Windows から署名・更新 |

たとえば M0-6 で同じ撮影条件のままプレビュー寸法を変え、鮮明表示までの時間と受信量を比較する。各試行の `run_id` にビルド識別子と適用した設定値を記録する。設定は既定値に戻せるようにし、必要なら「ファイル」から設定用 JSON を読み込めるようにする。

JSON は既知の項目、型、範囲を検証し、不正なら元の設定を維持する。撮影指令や保存対象の変更、実行コードは受け付けない。[iOS のコード署名](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web)と [App Review ガイドライン 2.5.2](https://developer.apple.com/app-store/review/guidelines/#software-requirements)を踏まえ、外部コードの差し替えは行わない。

## 権限と個人情報

以下は設計時の候補。使用 API と署名条件が定まった時点で必要性を再確認する。

- ローカルネットワークは `NSLocalNetworkUsageDescription`、Bonjour使用時は `NSBonjourServices` の `_ptp._tcp`、外部カメラ制御は `NSCameraUsageDescription`、写真への追加だけなら `NSPhotoLibraryAddUsageDescription` を検討し、実際のAPIに必要な説明と権限だけを設定する。自動Wi-Fi参加の権限と署名制約を確認し、手動接続経路も残す。不要な位置情報、マイク、写真全体へのアクセスを求めない。
- アカウント不要、通信と解析は端末内・カメラ間を既定とする。人物の同定や顔情報の外部送信は行わない。被写体モードでは他セッションへの遷移、共有、削除、アプリ切替時のプレビュー漏れを防ぐ。権限拒否時も利用できる機能を残す。
- 認証情報、SSID、個体番号、IP、GPS、顔画像、原本、ファイル名、署名データを公開ログ、CI成果物、Git履歴に残さない。必要な識別には試験内だけの仮IDを使う。診断データの保存範囲、保持期間、利用者による削除を設計する。

## 同梱物と配布

原資料の配布方針を以下に示す。実際の採用一覧、告知文、配布可否は未確定。[固定版の LICENSE・NOTICE と除外対象](references.md)を採用時、更新時、配布前に実物と突き合わせる。

- OpenCineとOpenZCineは調査した固定版でApache License 2.0。配布時は全文、採用部分に関係するNOTICEと帰属表示を同梱し、設定からオフラインで読めるようにする。改変ファイルは変更を明記し、ソース配布時の該当表示を維持する。依存元、版、使用製品、ライセンス、改変、同梱物を一覧化する。非公開ソース・買い切り等は選択肢であり、収益化方式は未決定。
- OpenZCine内のWang Yuehua氏提供の `R3D NE Monitor` は、別アプリへの再配布範囲が未確認。`MonitorLUTContributedTable.swift` に埋め込まれた値を含め、権利確認までは配布物から除外する。独自・権利確認済み・ユーザー指定のLUTを扱う。
- 上流のNikon SDK参照許諾が自動継承されると判断しない。メーカー資料・SDK・ロゴを無断で同梱しない。第三者ライセンスは依存更新時と配布前に再点検。NikoSyncのアイコン、説明、UIは独自に設計し、ニコン公式・提携アプリとの誤認を避ける。公開前にApp Store Connectでの名称の利用可否、対象地域の商標、最新のApple審査要件とプライバシー表示を確認する。名称に問題が見つかった場合は根拠を報告し、独断で改名しない。審査用のデモと実機動作の説明を準備する。
