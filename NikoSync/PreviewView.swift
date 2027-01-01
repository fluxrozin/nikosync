import OpenCineNikon
import SwiftUI
import UIKit

// UIKit coalesces setNeedsDisplay calls. Only the newest decoded picture is
// retained. Count a frame after drawing, never on a timer or SwiftUI update.
final class PreviewCanvas: UIView {
    weak var preview: LivePreview?

    override func draw(_ rect: CGRect) {
        UIColor.black.setFill()
        UIRectFill(bounds)
        guard let preview, let picture = preview.picture, !bounds.isEmpty else { return }
        let size = picture.image.size
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        picture.image.draw(in: CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                      width: width, height: height))
        preview.didDraw(picture)
    }
}

private struct LiveSurface: UIViewRepresentable {
    let preview: LivePreview

    func makeUIView(context: Context) -> PreviewCanvas {
        let canvas = PreviewCanvas()
        canvas.contentMode = .redraw
        canvas.backgroundColor = .black
        canvas.preview = preview
        preview.redraw = { [weak canvas] in canvas?.setNeedsDisplay() }
        return canvas
    }

    func updateUIView(_ uiView: PreviewCanvas, context: Context) {}
}

private extension PreviewRun.Result {
    var title: String {
        switch self {
        case .stopped: return "停止しました"
        case .startFailed: return "映像を開始できません。ZR の撮影モードや使用状態を確認してください。"
        case .lost: return "通信が途切れました。接続状態と ZR 本体を確認してください。"
        case .disconnected: return "切断のため停止しました"
        case .background: return "バックグラウンド移行で停止しました"
        case .thermal: return "高温のため停止しました。端末が冷えてから再開してください。"
        case .memory: return "メモリ不足で停止しました。他のアプリを閉じてください。"
        case .battery: return "電池残量が少ないため停止しました。充電してください。"
        case .interrupted: return "中断・最終保存時点"
        }
    }
}

private extension PreviewSample {
    var duration: String {
        let seconds = max(0, elapsedMS - (firstDrawMS ?? elapsedMS)) / 1000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    var rates: String {
        String(format: "受信 %.1f   描画 %.1f fps", receiveFPS, drawFPS)
    }
}

struct PreviewView: View {
    @ObservedObject var preview: LivePreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { preview.stop(); dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("ライブビューを閉じる")
                Text("ライブビュー").font(.headline)
                Spacer()
                if let sample = preview.current?.sample {
                    Text(sample.duration).font(.headline.monospacedDigit())
                        .foregroundStyle(sample.elapsedMS - (sample.firstDrawMS ?? sample.elapsedMS) >= 900_000
                                         ? Color.mint : Color.primary)
                }
                if preview.active {
                    Button("停止") { preview.stop() }
                        .buttonStyle(.bordered).tint(.orange)
                        .disabled(preview.phase == .stopping)
                }
            }
            if preview.active {
                LiveSurface(preview: preview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Nikon ZR のライブ映像")
                    .overlay { state }
                if let run = preview.current {
                    ViewThatFits {
                        HStack { Text(run.sample.rates); Spacer(); Text(resolution(run)) }
                        VStack { Text(run.sample.rates); Text(resolution(run)) }
                    }
                    .font(.subheadline.monospacedDigit())
                    Text("最長間隔 \(run.sample.maxGapMS) ms ・ 受信から描画 最長 \(run.sample.maxRenderMS) ms")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let run = preview.current {
                            PreviewSummary(run: run)
                        }
                        Text("映像サイズ").font(.headline)
                        Picker("映像サイズ", selection: $preview.size) {
                            Text("小").tag(LiveViewStreamPreset.fast)
                            Text("中").tag(LiveViewStreamPreset.balanced)
                            Text("大").tag(LiveViewStreamPreset.quality)
                        }
                        Text("JPEG 圧縮").font(.headline)
                        Picker("JPEG 圧縮", selection: $preview.compression) {
                            Text("速度優先").tag(LiveViewQualityBias.latency)
                            Text("標準").tag(LiveViewQualityBias.balanced)
                            Text("画質優先").tag(LiveViewQualityBias.detail)
                        }
                        Text("表示用の設定を ZR に要求します。記録画質は変更しません。本体の操作に制限がかかる場合があります。")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("15分試験では映像が動き続けていることを確認し、終了時に「停止」を押してください。映像は保存しません。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical)
                }
                Button { preview.start() } label: {
                    Label(preview.attached ? "ライブビューを開始" : "ZR に接続してください", systemImage: "play.fill")
                        .bold().frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!preview.attached)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .background(Color.black.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            preview.stop(.memory)
        }
        .onDisappear { preview.stop() }
    }

    private func resolution(_ run: PreviewRun) -> String {
        run.width > 0 ? "\(run.width) × \(run.height)" : "寸法を確認中"
    }

    @ViewBuilder private var state: some View {
        if preview.phase == .stopping {
            ProgressView("停止処理中…")
        } else if preview.phase == .opening {
            ProgressView("ZR の映像を待っています…")
        } else if let stale = preview.current?.sample.staleMS, stale > 0 {
            Text(String(format: "映像停止  %.1f 秒", Double(stale) / 1000))
                .padding().background(.black.opacity(0.8), in: Capsule()).foregroundStyle(.orange)
        } else if preview.phase == .restarting || preview.busy {
            Text(preview.busy ? "カメラ処理中" : "映像を再開中…")
                .padding().background(.black.opacity(0.8), in: Capsule())
        }
    }
}

private struct PreviewSummary: View {
    let run: PreviewRun
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(run.result.title).font(.headline)
            if run.recordingAtStop {
                Text("ZR が録画中のため、本体のライブビュー終了と設定の復元を見送りました。録画終了後に本体を確認してください。")
                    .foregroundStyle(.orange)
            } else if !run.cleanupConfirmed {
                Text("終了処理を確認できません。ZR のライブビューと設定を確認してください。")
                    .foregroundStyle(.orange)
            }
            Text("\(run.sample.duration) ・ \(run.width) × \(run.height) ・ \(run.route.rawValue)")
            Text(run.sample.rates)
            if let rx = run.sample.receiveP05, let fps = run.sample.drawP05 {
                Text("1秒ごとの下位5%点　受信 \(rx) ・ 描画 \(fps) fps")
            }
            if let p95 = run.sample.renderP95MS {
                Text("受信から描画 p95　\(p95) ms")
            }
            Text("受信 \(run.sample.received) 枚 ・ 描画 \(run.sample.drawn) 枚 ・ 読込失敗 \(run.unreadable) 枚")
            Text("最長描画間隔 \(run.sample.maxGapMS) ms ・ 復帰 \(run.sample.recoveries) 回")
            Text("受信から描画 最長 \(run.sample.maxRenderMS) ms")
            if let peak = run.peakMemoryMiB { Text("メモリ最大 \(peak) MiB") }
            if run.acceptedSize == nil || run.acceptedCompression == nil {
                Text("表示設定の一部は適用を確認できませんでした。").foregroundStyle(.orange)
            }
        }
        .font(.footnote.monospacedDigit())
    }
}

struct PreviewHistory: View {
    @ObservedObject var preview: LivePreview
    @State private var confirm = false
    var body: some View {
        List {
            if preview.history.isEmpty {
                Text("ライブビューの停止後に結果を表示します。")
            } else {
                Section {
                    ShareLink(item: preview.report) {
                        Label("匿名記録を共有（JSON Lines）", systemImage: "square.and.arrow.up")
                    }
                    Button("履歴を消去…", role: .destructive) { confirm = true }
                }
                Section("直近20回・新しい順") {
                    ForEach(preview.history, id: \.run_id) { run in
                        PreviewSummary(run: run)
                    }
                }
            }
        }
        .navigationTitle("ライブビュー試験")
        .confirmationDialog("ライブビュー履歴を消去しますか？", isPresented: $confirm) {
            Button("消去", role: .destructive) { preview.clearHistory() }
        }
    }
}
