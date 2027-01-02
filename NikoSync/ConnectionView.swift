import SwiftUI
import UIKit

struct ConnectionView: View {
    @StateObject private var model = ConnectionModel()
    @Environment(\.scenePhase) private var scene
    @FocusState private var enteringIP: Bool
    @State private var showPreview = false
    @State private var confirmForget = false

    private var pendingAP: Bool {
        model.profile?.verified == false && model.profile?.route == .camera && model.route == .camera
    }

    private var unregisteredAP: Bool {
        model.route == .camera && model.profile == nil
    }

    var body: some View {
        List {
            Section {
                status
                if case .ready(let info) = model.phase {
                    Button { showPreview = true } label: {
                        Label("ライブビューと操作試験", systemImage: "viewfinder")
                            .bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    ShotReviewView(review: model.preview.review)
                    SoundTestSettings(preview: model.preview, review: model.preview.review)
                    CaptureSignalView(preview: model.preview)
                    details(info)
                    Button("切断", role: .destructive) { model.disconnect() }
                } else if !model.phase.canStart && model.phase != .closing {
                    Button("キャンセル", role: .cancel) { model.disconnect() }
                }
            } header: {
                Text("M0-6   /   Wi-Fi 接続   ·   Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–")")
            }
            if model.phase.canStart {
                setup
                destination
            }
            Section {
                if model.phase.canStart {
                    Button("未接続で本体操作を記録") { showPreview = true }
                        .accessibilityIdentifier("offlineControls")
                }
                NavigationLink("操作試験の記録") { ControlHistory(controls: model.preview.controls) }
                NavigationLink("写真表示の記録") { ReviewHistory(review: model.preview.review) }
                NavigationLink("ライブビュー試験の記録") { PreviewHistory(preview: model.preview) }
                NavigationLink("接続試験の記録（\(model.attempts.count)）") {
                    HistoryView(model: model)
                }
                NavigationLink("オフライン診断とビルド情報") { DiagnosticsView() }
            }
            AllReports(model: model, preview: model.preview, controls: model.preview.controls)
        }
        .navigationTitle("NikoSync")
        .fullScreenCover(isPresented: $showPreview) { PreviewView(preview: model.preview) }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: scene) { _, phase in
            if phase == .background { model.setBackground(true) }
            if phase == .active { model.setBackground(false) }
        }
        .confirmationDialog("この iPhone の登録と試験記録を削除しますか？",
                            isPresented: $confirmForget, titleVisibility: .visible) {
            Button("登録を忘れる", role: .destructive) { model.forget() }
        } message: {
            Text("カメラ側の設定は変更しません。")
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .idle:
            if pendingAP {
                Label("承認済み・接続確認待ち", systemImage: "checkmark.circle")
                    .font(.headline)
            } else {
                Label(model.profile == nil ? "未登録" : "未接続", systemImage: "camera")
                    .font(.title2.bold())
            }
        case .searching:
            ProgressView("カメラを検索中…")
            if model.route == .camera {
                Text("約45秒間、Bonjour と PTP/IP の応答を探します。候補が1件なら自動で接続を開始します。")
            }
        case .connecting:
            ProgressView(unregisteredAP && model.useExistingSetup ? "ZR の既存の接続設定を確認中…" : "ZR に接続中…")
        case .reading: ProgressView("電池・カード情報を取得中…")
        case .closing: ProgressView("接続を終了中…")
        case .approval(let pin):
            Label("カメラと照合してください", systemImage: "number.square")
                .font(.headline)
            if let pin {
                Text(pin).font(.largeTitle.monospacedDigit().bold()).privacySensitive()
                Text("ZR の番号が一致した場合だけ続行し、カメラ側でも承認してください。")
                Button("番号が一致・承認する") { model.respond(true) }
            } else {
                Text("確認番号を読み取れません。登録を中止してやり直してください。")
            }
            Button("拒否", role: .destructive) { model.respond(false) }
        case .waitingForAP(let wentAway):
            ProgressView(wentAway ? "ZR の Wi-Fi の復帰を待っています…" : "承認済み・Wi-Fi の再起動待ち…")
            Text("ZR のペアリング完了画面を中央ボタンで確定してください。Wi-Fi の再開を最長90秒待ち、自動で接続します。")
            Text("iPhone が自動で戻らない場合は「設定」で ZR の Wi-Fi に再参加し、この画面に戻ってください。")
            Button("再参加済み・今すぐ接続を確認") { model.verifyNow() }
        case .restarting:
            ProgressView("再接続の待機中…")
            Text("ZR の Wi-Fi が再開したら、同じネットワークに参加してください。自動で1回再接続します。")
        case .ready:
            Label("接続済み", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.mint).font(.title2.bold())
            Text("本体を照合しました。撮影操作は Remote で有効になります。").font(.footnote)
        case .failed(let error):
            Label(pendingAP ? "承認後の接続を確認できません" : "接続できません", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(.orange)
            if let attempt = model.attempts.first, attempt.outcome == error.rawValue, let stage = attempt.stage {
                Text("停止箇所　\(stage.title)").font(.headline)
                Text(attempt.diagnostic).font(.footnote.monospaced()).textSelection(.enabled)
            }
            if unregisteredAP && error == .noChallenge {
                Text("ZR から新規登録の確認番号を取得できませんでした。以前このアプリで登録した設定を ZR で選んでいる場合は、その設定で接続を試せます。")
                Button("既存の設定で自動検出して接続") {
                    enteringIP = false
                    model.useExistingSetup = true
                    model.discover()
                }
                .buttonStyle(.borderedProminent)
            } else if unregisteredAP && model.useExistingSetup &&
                        (error == .profileRequired || error == .handshakeRejected || error == .rejected) {
                Text("ZR が接続を許可しませんでした。以前 NikoSync で登録した設定と他の端末の接続を確認してください。再登録する場合は、既存の設定を残し、ZR とアプリの両方で「新規追加」を選んでください。")
            } else {
                Text(error.message)
            }
            if error == .permission, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("NikoSync の設定を開く", destination: url)
            }
        }
    }

    @ViewBuilder private var setup: some View {
        Section("接続の準備") {
            Picker("接続先の種類", selection: $model.route) {
                ForEach(WiFiRoute.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if pendingAP {
                Text("1. ZR のペアリング完了画面を中央ボタンで確定し、［PCと接続］で保存した接続設定を選びます。")
                Text("2. iPhone を ZR の Wi-Fi に接続し、「自動検出して接続」を押します。再登録は不要です。")
            } else if model.route == .camera && model.profile != nil {
                Text("ZR の［PCと接続］で保存した接続設定を選び、iPhone をその Wi-Fi に接続してください。")
            } else if unregisteredAP {
                Text("ZR の［PCと接続］→［カメラコントロールモード］で使う接続設定を選んでください。")
                Picker("ZR の接続設定", selection: $model.useExistingSetup) {
                    Text("新規追加").tag(false)
                    Text("既存の設定").tag(true)
                }
                .pickerStyle(.segmented)
                if model.useExistingSetup {
                    Text("ZR で以前 NikoSync とペアリングした設定を選び、その Wi-Fi に参加してください。ZR が接続を許可すると、確認番号なしでこの iPhone に登録します。")
                } else {
                    Text("ZR の［接続設定］→［新規追加］で表示された Wi-Fi に参加し、Wireless Transmitter Utility の案内を表示したまま検索してください。")
                }
            } else {
                Text("ZR の［PCと接続］でカメラコントロールを選び、ルーターまたはこの iPhone の共有ネットワークに参加させてください。")
            }
            Text("別の制御アプリとの接続を先に終了してください。ローカルネットワークへのアクセスが必要です。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var destination: some View {
        Section {
            if model.route == .camera {
                Button { enteringIP = false; model.discover() } label: {
                    Label("自動検出して接続", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity).bold()
                }
                .buttonStyle(.borderedProminent)
                Text("ZR の Wi-Fi に直接参加してから押してください。候補が1件なら接続に進みます。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Button { enteringIP = false; model.discover() } label: {
                    Label("近くのカメラを検索", systemImage: "magnifyingglass")
                }
            }
            if let search = model.search {
                Text(search.status.message)
                    .font(.callout)
                if search.rows.isEmpty, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("NikoSync の設定を開く", destination: settings)
                }
                ForEach(search.rows) { row in
                    Button {
                        model.host = row.host
                        enteringIP = false
                        if model.route == .camera { model.connect() }
                    } label: {
                        LabeledContent(row.name, value: row.host)
                    }
                }
            }
        } header: {
            Text(model.profile?.verified == true ? "登録済みの ZR" : "接続先")
        }
        Section {
            TextField("カメラの IPv4 アドレス", text: $model.host)
                .focused($enteringIP).keyboardType(.decimalPad)
                .autocorrectionDisabled().privacySensitive()
            if let profile = model.profile {
                Button("保存先を使用（\(profile.route.rawValue)）") {
                    model.route = profile.route
                    model.host = profile.host
                }
            }
            Button {
                enteringIP = false
                model.connect()
            } label: {
                Text(manualTitle)
                    .frame(maxWidth: .infinity).bold()
            }
            .buttonStyle(.bordered)
            .disabled(CameraCandidate.localAddress(model.host) == nil)
            if model.profile != nil {
                Button("登録を忘れる…", role: .destructive) { confirmForget = true }
            }
        } header: {
            Text("手動接続")
        } footer: {
            if model.route == .camera {
                Text("自動検出に失敗した場合は、保存先か ZR の Wi-Fi 詳細にある「ルーター」欄の IPv4 を使えます。")
            } else {
                Text("Bonjour の検出結果を選ぶか、カメラ自身のローカル IPv4 を入力してください。")
            }
        }
    }

    private var manualTitle: String {
        if pendingAP { return "登録後の接続を確認" }
        if model.profile != nil { return "再接続" }
        return unregisteredAP && model.useExistingSetup ? "既存の設定で接続" : "初回登録を開始"
    }

    @ViewBuilder private func details(_ info: CameraInfo) -> some View {
        LabeledContent("機種", value: info.model)
        LabeledContent("ファームウェア", value: info.firmware.isEmpty ? "不明" : info.firmware)
        LabeledContent("電池", value: info.battery.map { "\($0)%" } ?? "不明")
        LabeledContent("プロパティ数", value: "標準 \(info.properties) / 拡張 \(info.vendorProperties)")
        if info.cards.isEmpty {
            Text("カード情報なし。未挿入または読取失敗の可能性があります。")
                .foregroundStyle(.orange)
        }
        ForEach(info.cards) { card in
            let space = card.free.flatMap { Int64(exactly: $0) }.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
            } ?? "不明"
            let frames = card.frames.map { " · \($0) 枚" } ?? ""
            LabeledContent(String(format: "カード %08X", card.id), value: "空き \(space)\(frames)")
        }
        Text("接続時の値です。").font(.footnote).foregroundStyle(.secondary)
    }
}

private struct AllReports: View {
    @ObservedObject var model: ConnectionModel
    @ObservedObject var preview: LivePreview
    @ObservedObject var controls: CameraControls
    @State private var confirm = false

    var body: some View {
        Section("試験記録") {
            ReportShareButton(all: { model.reports })
            Button("すべての試験記録を削除…", role: .destructive) { confirm = true }
                .disabled(preview.active || controls.working)
                .confirmationDialog("4種類の試験記録をすべて削除しますか？",
                                    isPresented: $confirm, titleVisibility: .visible) {
                    Button("すべて削除", role: .destructive) { model.clearReports() }
                } message: {
                    Text("操作、写真表示、ライブビュー、接続の記録を削除します。元に戻せません。ZR の登録と設定、接続中の接続記録は残ります。")
                }
        }
    }
}

private struct HistoryView: View {
    @ObservedObject var model: ConnectionModel
    @State private var clear = false
    var body: some View {
        List {
            Section("直近10回の手動再接続") {
                ForEach(WiFiRoute.allCases, id: \.self) { route in
                    let runs = model.attempts.filter { $0.route == route && $0.kind == .reconnect }.prefix(10)
                    LabeledContent(route.rawValue, value: "\(runs.filter { $0.outcome == "ready" }.count) / \(runs.count)")
                }
                Text("検索・初回承認・Wi-Fi 復帰待ち・承認後の照合・自動復帰は別集計です。末尾の履歴には取消も含みます。")
                    .font(.footnote)
            }
            if !model.attempts.isEmpty {
                Section {
                    ReportShareButton(kind: .wifi) { model.report }
                    Button("履歴を消去…", role: .destructive) { clear = true }
                }
            }
            Section("接続履歴・最大100件") {
                ForEach(model.attempts) { attempt in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(attempt.route.rawValue) · \(attempt.diagnostic)")
                        if let loss = attempt.loss {
                            Text(loss.label).foregroundStyle(.orange)
                        }
                        Text("\(attempt.date.formatted()) · \(attempt.elapsedMS) ms")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("接続試験")
        .confirmationDialog("この端末の接続履歴を消去しますか？", isPresented: $clear) {
            Button("消去", role: .destructive) { model.clearAttempts() }
        }
    }
}

private extension ConnectionAttempt {
    var diagnostic: String {
        [kind.rawValue, stage?.rawValue, outcome].compactMap { $0 }.joined(separator: " · ")
    }
}

private extension LinkStage {
    var title: String {
        switch self {
        case .restart: return "ZR の Wi-Fi 復帰待ち"
        case .handshake: return "PTP/IP の通信開始"
        case .session: return "カメラのセッション開始"
        case .identity: return "本体の照合"
        case .challenge: return "確認番号の取得・照合"
        case .confirmation: return "承認結果の受信"
        case .control: return "カメラ制御の開始"
        case .snapshot: return "電池・カード情報の取得"
        }
    }
}

private extension CameraSearch.Status {
    var message: String {
        switch self {
        case .bonjour: return "Bonjour で見つかりました。接続先を選んでください。"
        case .responder: return "PTP/IP の応答がありました。候補を選んで接続すると、機種を確認します。"
        case .noWiFi: return "検索に使える Wi-Fi の IPv4 がありません。ZR の Wi-Fi に参加してから再検索してください。"
        case .denied: return "通信が許可されていません。設定でローカルネットワークを許可して再検索してください。"
        case .interrupted: return "検索中に接続が変わりました。Wi-Fi を確認して再検索してください。"
        case .unanswered: return "Bonjour と PTP/IP の応答がありません。ローカルネットワークの許可と ZR の［PCと接続］を確認して再検索してください。"
        case .noBonjour: return "Bonjour で見つかりません。ローカルネットワークの許可を確認するか、カメラの IPv4 を入力してください。"
        }
    }
}

private extension LinkFailure {
    var message: String {
        switch self {
        case .restartTimeout: return "Wi-Fi の再開を確認できませんでした。登録は保存済みです。ZR の Wi-Fi に参加してから、自動検出して接続してください。"
        case .permission: return "「設定」で NikoSync のローカルネットワークを許可してください。"
        case .notListening: return "接続先が PTP/IP の接続を拒否しました。ZR の［PCと接続］で接続設定を選び、Wi-Fi の再開を待ってください。"
        case .profileRequired: return "ZR で保存済みの接続設定を確認してください。登録が消えている場合は再登録が必要です。"
        case .handshakeRejected: return "ZR が接続の開始を拒否しました。［PCと接続］の登録状態と他端末の接続を確認してください。"
        case .busy: return "カメラが使用中です。他の端末やアプリの接続を確認してください。"
        case .recording: return "録画中です。本体での録画終了後に再試行してください。"
        case .noChallenge: return "確認番号を取得できません。ZR で PC 接続の新規追加を開いてください。"
        case .rejected: return "承認されませんでした。カメラとアプリの登録状態を確認してください。"
        case .wrongBody: return "登録した ZR と異なります。接続先を確認してください。"
        case .unsupported: return "この検証版は Nikon ZR 専用です。"
        case .noIdentity: return "本体を識別できないため、接続を中止しました。"
        case .asleep: return "本体が応答しません。電源・スリープ・通信範囲を確認してください。"
        case .timeout: return "時間切れです。カメラと Wi-Fi の状態を確認して再試行してください。"
        case .dropped: return "接続が切れました。Wi-Fi を確認して再接続してください。"
        case .network: return "ZR の接続モード、IP、Wi-Fi とローカルネットワークの許可を確認してください。"
        case .cancelled: return "接続を取り消しました。"
        }
    }
}

struct CaptureSignalView: View {
    @ObservedObject var preview: LivePreview

    var body: some View {
        let events = preview.signals
        let cards = preview.cards
        VStack(alignment: .leading, spacing: 4) {
            Text("撮影通知 · 今回の接続").font(.subheadline.bold())
            Text("新規ID \(events.additions)　重複 \(events.duplicates)　完了通知 \(events.completions)")
                .monospacedDigit()
            Text(events.polling ? "RAW＋JPEG などで撮影枚数と異なります。"
                                : "GetEventEx 非対応。プッシュ通知のみ集計します。")
                .foregroundStyle(.secondary)
            Divider()
            Text("カード照合 · LV 停止中").font(.subheadline.bold())
            if cards.scans == 0 {
                Text("基準一覧を取得していません。取得が終わるまで撮影を待ってください。")
            } else {
                Text("新規 \(cards.added)　通知あり \(cards.notified)　通知が後 \(cards.late)　通知なし \(cards.silent)")
                    .monospacedDigit()
                Text("JPEG \(cards.jpeg)　RAW \(cards.raw)　HEIF \(cards.heif)　動画 \(cards.movie)　他 \(cards.other)　種別未取得 \(cards.unread)")
                    .monospacedDigit()
                Text("カードにない通知 \(cards.unlisted)　新旧不明 \(cards.uncertain)　削除 \(cards.removed)　カード変更 \(cards.cardChanges)")
                    .monospacedDigit()
                Text("基準 \(cards.baseline)件　照合 \(cards.scans)回（不完全 \(cards.incomplete)）　所要 \(cards.durationMS ?? 0) ms")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Button(preview.scanning ? "照合中…" : "今すぐ照合") { preview.requestScan() }
                .disabled(!preview.attached || preview.active || preview.scanning)
        }.font(.footnote)
    }
}
