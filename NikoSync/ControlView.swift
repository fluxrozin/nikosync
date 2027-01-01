import SwiftUI

struct ControlBar: View {
    @ObservedObject var controls: CameraControls
    let connected: Bool
    let live: Bool
    @State private var confirm: CameraAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Menu {
                        ForEach(BodyAction.allCases, id: \.self) { item in
                            Button(item.rawValue) { controls.mark(item) }
                        }
                    } label: {
                        Label(controls.marker?.rawValue ?? "本体操作", systemImage: "camera")
                    }
                    .accessibilityIdentifier("bodyAction")
                    if let trial = controls.currentBodyTrial, trial.outcome == .marked || !connected {
                        GradeMenu(row: trial, controls: controls)
                            .accessibilityIdentifier("gradeBodyAction")
                    }
                    if connected {
                        Button("設定読出し") { controls.request(.inspect) }
                            .disabled(controls.working || controls.recording == true)
                        if controls.mode == .remote {
                            if controls.ownsMovie {
                                Button("録画停止") { confirm = .movieStop }.tint(.red)
                            } else if controls.recording != true {
                                Button("単写") { confirm = .release }
                                if live {
                                    Button(controls.touchEnabled ? "タッチAF オン" : "タッチAF オフ") {
                                        controls.touchEnabled.toggle()
                                    }.tint(controls.touchEnabled ? .mint : .gray)
                                    Button("録画開始") { confirm = .movieStart }.tint(.red)
                                }
                                Button("絞り試験") { confirm = .aperture }
                            }
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(controls.working)
            }
            if controls.historySaveFailed {
                Label("操作記録を保存できませんでした。もう一度判定してください。", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            } else if let trial = controls.currentBodyTrial, let action = trial.body,
                      !connected || controls.history.first?.id == trial.id {
                if trial.outcome == .marked {
                    Text("判定待ち　\(action.rawValue)")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("bodyGradePending")
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text("保存済み　\(action.rawValue)・\(trial.outcome.rawValue)")
                            .accessibilityIdentifier("bodyGradeSaved")
                    }
                    .font(live ? .caption.bold() : .callout.bold())
                    .foregroundStyle(.mint)
                }
            }
            if controls.working {
                Text("カメラの応答待ち…").font(.caption)
            } else if let row = controls.history.first, row.action != nil || row.loss != nil {
                Text(row.summary).font(.caption.monospacedDigit()).lineLimit(live ? 1 : nil)
                    .foregroundStyle([.complete, .restored, .moved].contains(row.outcome) ? Color.mint : .orange)
            }
        }
        .confirmationDialog(confirm?.rawValue ?? "操作の確認", isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }
        ), titleVisibility: .visible, presenting: confirm) { action in
            if action == .release && controls.canPreserveFocus {
                Button("AFして撮影") { controls.request(.release) }
                Button("現在のピントで撮影") { controls.request(.release, preserveFocus: true) }
            } else {
                Button(action.rawValue + "を実行") { controls.request(action) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { action in
            switch action {
            case .release:
                Text("カードに1枚記録します。空き容量、静止画・単写・1秒以内の設定を確認してください。" +
                     (controls.canPreserveFocus ? "「現在のピントで撮影」は再AFを省くため、先にピントを合わせてください。" : ""))
            case .movieStart:
                Text("動画モードでカードに録画します。容量と温度を確認してください。切断時は ZR 本体で録画を停止してください。")
            case .movieStop:
                Text("この接続でアプリから開始した録画を停止します。")
            default:
                Text("絞りを隣の値に変更し、読戻し後に元の値へ戻します。操作中はダイヤルに触れず、終了後に本体の設定を確認してください。")
            }
        }
    }
}

private struct GradeMenu: View {
    let row: ControlRecord
    @ObservedObject var controls: CameraControls
    var body: some View {
        Menu(row.outcome == .marked ? "判定・" + (row.body?.rawValue ?? "") : "判定を変更") {
            ForEach([ControlRecord.Outcome.passed, .restricted, .unknown], id: \.self) { result in
                Button(result.rawValue) { controls.grade(row.id, result) }
            }
        }
    }
}

private extension ControlRecord {
    var summary: String {
        var parts = [title, outcome.rawValue]
        if action == .focus {
            if let afMode { parts.append(afMode) }
            if let afTap {
                parts.append(afTap.landscape ? "横" : "縦")
                if afTap.hiddenControls { parts.append("操作欄なし") }
            }
            if let ackMS { parts.append("位置受理 \(ackMS) ms") }
            if let afInputMS, let afDriveMS { parts.append("指を置いてから駆動応答まで \(afInputMS + afDriveMS) ms") }
            if let afCorrectionMS { parts.append("位置補正 \(afCorrectionMS) ms") }
            if let afDriveMS { parts.append("駆動受理 \(afDriveMS) ms") }
            if afBoxCount == 0 { parts.append("枠なし") }
            if let afOffset {
                parts.append("枠中心との差 \(afOffset.dxPt), \(afOffset.dyPt) pt")
            }
            if let response { parts.append(String(format: "0x%04X", response)) }
            return parts.joined(separator: " ・ ")
        }
        if let preserveFocus { parts.append(preserveFocus ? "再AFなし" : "通常") }
        if let selector { parts.append(selector == 0 ? "静止画" : selector == 1 ? "動画" : "モード不明") }
        if let drive { parts.append(drive == 1 ? "単写" : "ドライブ " + String(drive)) }
        if let shutter, shutter & 0xFFFF != 0 {
            parts.append("\(shutter >> 16)/\(shutter & 0xFFFF) 秒")
        }
        let values = [before, readback, after].compactMap { $0 }.map { String(format: "F%.2f", Double($0) / 100) }
        if !values.isEmpty { parts.append(values.joined(separator: " → ")) }
        if let ackMS { parts.append("応答 \(ackMS) ms") }
        if let response { parts.append(String(format: "0x%04X", response)) }
        return parts.joined(separator: " ・ ")
    }
}

struct ControlHistory: View {
    @ObservedObject var controls: CameraControls
    @State private var clear = false
    var body: some View {
        List {
            Section {
                if controls.historySaveFailed {
                    Label("操作記録を保存できませんでした。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if controls.history.isEmpty {
                    Text("本体操作を選ぶか、アプリから操作すると記録されます。")
                } else {
                    ReportShareButton(kind: .controls) { controls.report }
                    Button("操作履歴を消去…", role: .destructive) { clear = true }
                        .disabled(controls.working)
                }
            } footer: {
                Text("通信断の調査には、ライブビューと接続試験の記録も併せて保存してください。")
            }
            Section("直近100件・新しい順") {
                ForEach(controls.history) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.summary)
                        Text([row.route?.rawValue ?? "未接続", row.mode.rawValue,
                              row.previewID == nil ? "LV オフ" : "LV オン",
                              "\(row.ms) ms"].joined(separator: " ・ "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if row.body != nil { GradeMenu(row: row, controls: controls) }
                        if let trace = row.trace, !trace.entries.isEmpty {
                            DisclosureGroup("直前の通信記録") {
                                ForEach(trace.entries.indices, id: \.self) { index in
                                    let item = trace.entries[index]
                                    Text("\(item.ms) ms  " + item.kind.rawValue + " " +
                                         [item.code, item.response].compactMap { $0 }
                                        .map { String(format: "%04X", $0) }.joined(separator: " → "))
                                        .font(.caption.monospacedDigit())
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("操作試験")
        .confirmationDialog("操作履歴を消去しますか？", isPresented: $clear) {
            Button("消去", role: .destructive) { controls.clear() }
        }
    }
}
