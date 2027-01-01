import SwiftUI
import UIKit

struct ConnectionView: View {
    @StateObject private var model = ConnectionModel()
    @Environment(\.scenePhase) private var scene
    @FocusState private var enteringIP: Bool
    @State private var confirmForget = false

    var body: some View {
        List {
            Section {
                status
                if case .ready(let info) = model.phase {
                    details(info)
                    Button("切断", role: .destructive) { model.disconnect() }
                } else if !model.phase.canStart && model.phase != .closing {
                    Button("キャンセル", role: .cancel) { model.disconnect() }
                }
            } header: {
                Text("M0-2   /   Wi-Fi 接続")
            }
            if model.phase.canStart {
                setup
                destination
            }
            Section {
                NavigationLink("接続試験の記録（\(model.attempts.count)）") {
                    HistoryView(model: model)
                }
                NavigationLink("オフライン診断とビルド情報") { DiagnosticsView() }
            }
        }
        .navigationTitle("NikoSync")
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
            Label(model.profile == nil ? "未登録" : "未接続", systemImage: "camera")
                .font(.title2.bold())
        case .searching:
            ProgressView("カメラを検索中…")
            if model.route == .camera {
                Text("Bonjour で見つからない場合は、接続中の Wi-Fi 内で PTP/IP を確認します。約20秒かかることがあります。")
            }
        case .connecting: ProgressView("ZR に接続中…")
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
        case .restarting:
            ProgressView("再接続の待機中…")
            Text("ZR の Wi-Fi が再開したら、同じネットワークに参加してください。自動で1回再接続します。")
        case .ready:
            Label("接続済み", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.mint).font(.title2.bold())
            Text("本体を照合しました。撮影・画像転送は未実装です。").font(.footnote)
        case .failed(let error):
            Label("接続できません", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(.orange)
            Text(error.message)
        }
    }

    @ViewBuilder private var setup: some View {
        Section("接続の準備") {
            Picker("接続先の種類", selection: $model.route) {
                ForEach(WiFiRoute.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if model.route == .camera {
                Text("ZR の［PCと接続］で［カメラコントロールモード］を選び、iPhone を ZR の Wi-Fi に接続します。初回は Wireless Transmitter Utility の案内を表示したまま検索してください。")
            } else {
                Text("ZR の［PCと接続］でカメラコントロールを選び、ルーターまたはこの iPhone の共有ネットワークに参加させてください。")
            }
            Text("別の制御アプリとの接続を先に終了してください。ローカルネットワークへのアクセスが必要です。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var destination: some View {
        Section {
            Button { enteringIP = false; model.discover() } label: {
                Label("近くのカメラを検索", systemImage: "magnifyingglass")
            }
            if let search = model.search {
                Text(search.status.message)
                    .font(.callout)
                if search.rows.isEmpty, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("NikoSync の設定を開く", destination: settings)
                }
                ForEach(search.rows) { row in
                    Button { model.host = row.host; enteringIP = false } label: {
                        LabeledContent(row.name, value: row.host)
                    }
                }
            }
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
                Text(model.profile == nil ? "初回登録を開始" : "再接続")
                    .frame(maxWidth: .infinity).bold()
            }
            .buttonStyle(.borderedProminent)
            .disabled(CameraCandidate.localAddress(model.host) == nil)
            if model.profile != nil {
                Button("登録を忘れる…", role: .destructive) { confirmForget = true }
            }
        } header: {
            Text(model.profile?.verified == true ? "登録済みの ZR" : "接続先")
        } footer: {
            if model.route == .camera {
                Text("ZR の Wi-Fi に直接参加しているときに検索してください。Bonjour と PTP/IP を確認します。手入力する場合は Wi-Fi 詳細の「ルーター」欄を確認してください。")
            } else {
                Text("Bonjour の検出結果を選ぶか、カメラ自身のローカル IPv4 を入力してください。")
            }
        }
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
                Text("初回承認・承認後の照合・自動復帰は別集計です。末尾の履歴には取消も含みます。")
                    .font(.footnote)
            }
            if !model.attempts.isEmpty {
                Section {
                    ShareLink(item: model.report) { Label("匿名記録を共有（JSON Lines）", systemImage: "square.and.arrow.up") }
                    Button("履歴を消去…", role: .destructive) { clear = true }
                }
            }
            Section("接続履歴・最大100件") {
                ForEach(model.attempts) { attempt in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(attempt.route.rawValue) · \(attempt.kind.rawValue) · \(attempt.outcome)")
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
        case .permission: return "「設定」で NikoSync のローカルネットワークを許可してください。"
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
