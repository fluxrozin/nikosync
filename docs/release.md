# TestFlight での配布

[文書一覧](README.md) · [開発と配布](development.md)

**実機への配布は TestFlight に一本化する（2027-01-02 決定）。** 同日、0.4.6 (3.1) を送信して iPhone に入れ、ZR に接続できることを利用者が確認した。未署名 IPA の生成は廃止した。ビルドには Xcode 27.2・iOS 27.2 SDK を使う。対応 OS は iOS 17 以降のまま。

## 最初に一度だけ行うこと

1. Apple Developer で、下の表の App ID を登録する。
2. 既存の配布用証明書を選び、この App ID の App Store Connect 用プロファイルを作る。`~/apple-signing/profiles/NikoSync_App_Store.mobileprovision` に置く。
3. App Store Connect に NikoSync のアプリを登録する。App ID の登録だけでは足りず、アプリがないと送信が検証コードなしで失敗する。
4. 後述の Secrets を登録する。値をリポジトリ、ログ、チャットに書かない。

| 項目 | 登録する内容 |
|---|---|
| App ID の説明（Description） | `NikoSync` |
| Bundle ID | `com.nikosync.app`（Explicit）。最初のビルドを送信した後は変更できない |
| 機能（Capabilities） | 追加しない |
| プロファイル名 | `NikoSync App Store` |

ID は他の自作アプリと同じ `com.<アプリ名>.app` の形にそろえる。拡張やテストの ID は、`com.nikosync.app.tests` のように末尾へ足す。

| Secret | 内容 |
|---|---|
| `APP_PROFILE_BASE64` | 手順2のプロファイルの Base64 |
| `DIST_P12_BASE64`、`DIST_P12_PASSWORD` | 配布用証明書と秘密鍵（`.p12`）の Base64、そのパスワード |
| `ASC_KEY_P8`、`ASC_KEY_ID`、`ASC_ISSUER_ID` | App Store Connect の API キー（`.p8`）の中身、Key ID、Issuer ID |

ファイルから登録するコマンドは次のとおり。リポジトリのルートで実行する。

```bash
base64 -w0 ~/apple-signing/profiles/NikoSync_App_Store.mobileprovision | gh secret set APP_PROFILE_BASE64
```

```bash
base64 -w0 ~/apple-signing/distribution.p12 | gh secret set DIST_P12_BASE64
```

```bash
cat ~/apple-signing/AuthKey_*.p8 | gh secret set ASC_KEY_P8
```

残りの3件は `gh secret set DIST_P12_PASSWORD` のように名前だけを指定し、表示される入力欄に値を貼る。Key ID は `.p8` のファイル名の `AuthKey_` に続く部分、Issuer ID は App Store Connect の API キーの画面で確認する。

## 配布する

1. `main` で [iOS ワークフロー](../.github/workflows/ios.yml)が成功していることを確かめる。文書だけのコミットでは自動で動かないため、必要なら手動で実行する。
2. Actions で [TestFlight](../.github/workflows/testflight.yml) を実行する。初回は `upload` をオフにして、署名と検査だけを試す。
3. `upload` をオンにして実行し直す。送信できるのは、iOS ワークフローが成功した `main` のコミットだけ。
4. App Store Connect で処理が終わるのを待ち、「内部テスト」のグループに自分とビルドを加える。
5. iPhone の TestFlight アプリから入れる。ZR の Wi-Fi に参加すると通信できなくなることがあるため、インストールは参加前に済ませる。

ビルド番号は TestFlight ワークフローの実行番号で、整数にする（`4` など）。最初に送信した `3.1` だけは旧形式。再実行（Re-run）しても番号は変わらず、同じ番号は二度送信できない。送信後に別のビルドを送るときは、**Run workflow** から新しく実行する。廃止した未署名 IPA の番号（`19` など）とは別の系列。ビルドを使えるのは[90日間](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)。

## 申告の根拠

- **暗号化**　`ITSAppUsesNonExemptEncryption` は `NO`。アプリが使うのは iOS 標準の CryptoKit による SHA-256 のハッシュ計算だけで、リンクする OpenCine のモジュールに暗号化の処理は見つかっていない。暗号を使う機能や依存を加えたら見直す。
- **プライバシー**　追跡とデータ収集はなし。[マニフェスト](../NikoSync/PrivacyInfo.xcprivacy)には、設定と記録の保存（`UserDefaults`）、OpenCine による経過時間の計測（`systemUptime`）、アプリ内ファイルの更新日時の3件を申告する。OpenCine の固定版を更新したら、使う API を照合し直す。

## 旧版からの切り替え

- 署名元が変わるため、未署名 IPA から入れた版への上書きやデータの引き継ぎは期待しない。必要な操作記録を共有で書き出してから、旧版を削除する。ZR の登録もやり直す前提とする。
- 配布用証明書と既存のプロファイルの期限は2028-01-01。更新したら Secrets も登録し直す。
