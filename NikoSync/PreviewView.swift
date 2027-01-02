import OpenCineNikon
import SwiftUI
import UIKit

// UIKit coalesces setNeedsDisplay calls. Only the newest decoded picture is
// retained. Count a frame after drawing, never on a timer or SwiftUI update.
final class PreviewCanvas: UIView, UIGestureRecognizerDelegate {
    weak var preview: LivePreview?
    var fill = false { didSet { if oldValue != fill { setNeedsDisplay() } } }
    var hiddenControls = false
    var toggleControls: (() -> Void)?
    private var touchStart: (view: FocusViewport, point: CGPoint, began: ContinuousClock.Instant)?
    var immediateAF = false {
        didSet {
            if immediateAF != oldValue { installGestures() }
        }
    }
    private var shown: FocusViewport?
    private var target: (view: FocusViewport, point: FocusGrid.Point)?
    private var clearTarget: Task<Void, Never>?
    var showFocus = false {
        didSet {
            guard oldValue != showFocus else { return }
            if !showFocus { target = nil }
            setNeedsDisplay()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview?.layout(landscape: bounds.width > bounds.height)
    }

    func installGestures() {
        touchStart = nil
        for recognizer in gestureRecognizers ?? [] { removeGestureRecognizer(recognizer) }
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let toggle = UITapGestureRecognizer(target: self, action: #selector(toggleBars))
        single.delegate = self
        if immediateAF {
            toggle.numberOfTouchesRequired = 2
        } else {
            toggle.numberOfTapsRequired = 2
            single.require(toFail: toggle)
        }
        addGestureRecognizer(single)
        addGestureRecognizer(toggle)
    }

    // Freeze the touch-down position and layout before UIKit disambiguates
    // a single tap from the gesture that reveals the controls.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchStart = shown.map { ($0, touch.location(in: self), .now) }
        return true
    }

    @objc func toggleBars() {
        touchStart = nil
        toggleControls?()
    }

    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        defer { touchStart = nil }
        guard let controls = preview?.controls else { return }
        guard showFocus, controls.touchEnabled, controls.recording != true else {
            if hiddenControls { toggleBars() }
            return
        }
        guard let (view, location, down) = touchStart, shown == view,
              let point = view.point(location, bounds: bounds, fill: fill) else {
            controls.showFocusNotice("映像内の位置をもう一度タップしてください")
            return
        }
        let began = ContinuousClock.now
        Task { [weak self] in
            await controls.finishFocusPoll()
            guard let self, self.showFocus, controls.touchEnabled else { return }
            guard self.shown == view, self.bounds == view.bounds, self.fill == view.fill,
                  milliseconds(since: began) < 500 else {
                controls.showFocusNotice("表示が変わりました。もう一度タップしてください")
                return
            }
            self.focus(at: point, view: view, controls: controls, inputMS: milliseconds(since: down))
        }
    }

    private func focus(at point: FocusGrid.Point, view: FocusViewport, controls: CameraControls, inputMS: Int) {
        if controls.request(.focus, point: point, displayed: view.grid, viewport: view,
                            hiddenControls: hiddenControls, afInputMS: inputMS) {
            target = (view, point)
            clearTarget?.cancel()
            clearTarget = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                self?.target = nil
                self?.setNeedsDisplay()
            }
            setNeedsDisplay()
        } else {
            controls.showFocusNotice(controls.working ? "処理中です。もう一度タップしてください" : "AF 位置を指定できません")
        }
    }

    override func draw(_ rect: CGRect) {
        UIColor.black.setFill()
        UIRectFill(bounds)
        shown = nil
        guard let preview, let picture = preview.picture, !bounds.isEmpty else { return }
        let rect = PreviewLayout.rect(for: picture.image.size, in: bounds, fill: fill)
        picture.image.draw(in: rect)
        if showFocus, let grid = picture.grid, let focus = picture.focus {
            let view = FocusViewport(grid: grid, bounds: bounds, image: rect, fill: fill)
            shown = view
            drawFocus(focus, view: view)
        } else {
            target = nil
        }
        preview.didDraw(picture)
    }

    private func drawFocus(_ focus: PTPLiveViewFocusInfo, view: FocusViewport) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: view.image)
        func outline(_ path: UIBezierPath, color: UIColor) {
            UIColor.black.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 4
            path.stroke()
            color.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        if let target, target.view == view {
            let p = view.grid.position(x: CGFloat(target.point.x), y: CGFloat(target.point.y), in: view.image)
            outline(UIBezierPath(ovalIn: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)),
                    color: .systemYellow)
        } else {
            target = nil
        }
        // Nikon box zero is the AF area. A selected face/eye can be well
        // outside its centre and must not replace it as the tap feedback.
        guard let primary = focus.boxes.first else { return }
        func path(_ box: PTPLiveViewAFBox) -> UIBezierPath {
            UIBezierPath(rect: view.box(x: box.centerX, y: box.centerY,
                                        width: box.width, height: box.height))
        }
        if let index = focus.selectedBoxIndex, index > 0, focus.boxes.indices.contains(index) {
            context.saveGState()
            context.setLineDash(phase: 0, lengths: [4, 4])
            outline(path(focus.boxes[index]), color: .white)
            context.restoreGState()
        }
        let color: UIColor
        if focus.focusDriving == true { color = .systemCyan }
        else if focus.focusResult == .focused { color = .systemGreen }
        else if focus.focusResult == .notFocused { color = .systemOrange }
        else { color = .white }
        outline(path(primary), color: color)
    }
}

private struct LiveSurface: UIViewRepresentable {
    let preview: LivePreview
    let fill: Bool
    let showFocus: Bool
    let hiddenControls: Bool
    let immediateAF: Bool
    let toggleControls: () -> Void

    func makeUIView(context: Context) -> PreviewCanvas {
        let canvas = PreviewCanvas()
        canvas.contentMode = .redraw
        canvas.backgroundColor = .black
        canvas.preview = preview
        canvas.installGestures()
        preview.redraw = { [weak canvas] in canvas?.setNeedsDisplay() }
        return canvas
    }

    func updateUIView(_ uiView: PreviewCanvas, context: Context) {
        uiView.fill = fill
        uiView.showFocus = showFocus
        uiView.immediateAF = immediateAF && showFocus
        uiView.hiddenControls = hiddenControls
        uiView.toggleControls = toggleControls
    }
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
    @ObservedObject var controls: CameraControls
    @Environment(\.dismiss) private var dismiss
    @AppStorage("previewFill") private var fill = false
    @AppStorage("immediateAF") private var immediateAF = false
    @State private var clean = false

    init(preview: LivePreview) {
        self.preview = preview
        controls = preview.controls
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if preview.active {
                LiveSurface(preview: preview, fill: fill,
                            showFocus: controls.touchEnabled && controls.recording != true,
                            hiddenControls: clean, immediateAF: immediateAF, toggleControls: toggleControls)
                .ignoresSafeArea()
                .accessibilityLabel("Nikon ZR のライブ映像")
                .accessibilityAction(named: Text(clean ? "操作欄を表示" : "操作欄を隠す")) { toggleControls() }
                if !clean {
                    VStack(spacing: 0) {
                        header
                        Spacer()
                        footer
                    }
                }
                state.allowsHitTesting(false)
                if let message = controls.focusNotice {
                    Text(message)
                        .font(.callout.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.8), in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, clean ? 12 : 54)
                        .allowsHitTesting(false)
                }
            } else {
                VStack(spacing: 0) {
                    header
                    settings
                }
            }
            if controls.recording == true {
                Text(controls.ownsMovie ? "● REC" : "● 録画状態を本体で確認")
                    .font(.caption.bold()).padding(6).background(.red, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, clean ? 4 : 54)
                    .allowsHitTesting(false)
            }
        }
        .statusBarHidden(preview.active && clean)
        .persistentSystemOverlays(preview.active && clean ? .hidden : .automatic)
        .onChange(of: preview.attached) { _, attached in
            if !attached { dismiss() }
        }
        .onChange(of: preview.active) { _, _ in clean = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            preview.stop(.memory)
        }
        .onDisappear { preview.stop() }
    }

    private func toggleControls() {
        clean.toggle()
        if clean {
            controls.showFocusNotice(controls.touchEnabled && controls.recording != true
                ? "タップで AF ・ " + revealGesture + "で操作欄を表示" : "タップで操作欄を表示")
        } else {
            controls.showFocusNotice(nil)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { preview.stop(); dismiss() } label: {
                Image(systemName: "xmark").frame(width: 40, height: 44)
            }
            .accessibilityLabel("ライブビューを閉じる")
            if preview.active {
                if let sample = preview.current?.sample {
                    Text(sample.duration).font(.headline.monospacedDigit())
                        .foregroundStyle(sample.elapsedMS - (sample.firstDrawMS ?? sample.elapsedMS) >= 900_000
                                         ? Color.mint : Color.primary)
                }
                Spacer()
                Button { fill.toggle() } label: {
                    Image(systemName: fill ? "rectangle.compress.vertical" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(fill ? "全体表示に戻す" : "画面いっぱいに表示")
                Button(action: toggleControls) {
                    Image(systemName: "eye.slash").frame(width: 44, height: 44)
                }
                .accessibilityLabel("操作欄を隠す。ダブルタップで戻る")
                Button("停止") { preview.stop() }
                    .buttonStyle(.bordered).tint(.orange)
                    .disabled(preview.phase == .stopping || controls.working)
            } else {
                Text("ライブビューと操作試験").font(.headline)
                    .accessibilityIdentifier("controlTitle")
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .background(.black.opacity(0.65))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let run = preview.current {
                Text(run.sample.rates + "   " + resolution(run))
                    .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
                Text("\(controls.mode.rawValue) ・ 最長間隔 \(run.sample.maxGapMS) ms ・ \(fill ? "画面いっぱい" : "全体表示")")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            ControlBar(controls: controls, connected: preview.attached, live: true)
        }
        .padding(10)
        .background(.black.opacity(0.72))
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let run = preview.current { PreviewSummary(run: run) }
                if preview.attached {
                    Picker("試験モード", selection: Binding(get: { controls.mode }, set: controls.select)) {
                        ForEach(TestMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                    }
                    .disabled(controls.working || controls.recording == true)
                    if controls.mode == .remote {
                        Toggle("即時タッチAF（操作欄は2本指タップ）", isOn: $immediateAF)
                    }
                    Text(modeHint).font(.callout)
                    ShotReviewView(review: preview.review)
                    SoundTestSettings(preview: preview, review: preview.review)
                    CaptureSignalView(preview: preview)
                } else {
                    Text("未接続の基準試験").font(.headline)
                }
                Text(preview.attached
                     ? "「本体操作」で操作を選び、ZR で実行後に「判定」で結果を選ぶと自動保存されます。"
                     : "「本体操作」で操作を選び、ZR で試してください。「判定」で結果を選ぶと自動保存されます。")
                    .font(.footnote).foregroundStyle(.secondary)
                ControlBar(controls: controls, connected: preview.attached, live: false)
                if !preview.attached {
                    let count = controls.history.filter {
                        $0.sessionID == nil && $0.body != nil && $0.outcome != .marked
                    }.count
                    Text("未接続の判定済み記録　\(count) 件")
                        .font(.subheadline.monospacedDigit())
                    Text("左上の「×」で戻ると「操作試験の記録」で履歴を確認・変更できます。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if preview.attached {
                    Divider()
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
                    Picker("表示範囲", selection: $fill) {
                        Text("全体表示").tag(false)
                        Text("画面いっぱい").tag(true)
                    }
                    Text("画面いっぱいでは映像の端を切り取ります。目のアイコンで操作欄を隠せます。映像は保存しません。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .pickerStyle(.segmented)
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            if preview.attached {
                Button { preview.start() } label: {
                    Label("ライブビューを開始", systemImage: "play.fill").bold().frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal).padding(.vertical, 6)
                .background(.black)
                .disabled(controls.working || controls.recording == true)
            }
        }
    }

    private var revealGesture: String { immediateAF ? "2本指タップ" : "ダブルタップ" }

    private var modeHint: String {
        switch controls.mode {
        case .tether: return "本体優先。まず映像を開始せずに本体操作を確認します。ライブビュー併用時は本体の操作が制限される場合があります。"
        case .remote: return "タッチAFをオンにすると操作欄を隠しても映像をタップできます。\(revealGesture)で操作欄を切り替えます。黄丸はタップ位置、実線は ZR の主AF枠、白い破線は被写体枠です。緑は合焦、橙は未合焦、白は不明、青は駆動中です。"
        case .monitor: return "本体操作と映像確認用です。アプリから撮影や AF を行いません。"
        }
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
            Text(run.loss?.label ?? run.result.title).font(.headline)
            if let mode = run.mode {
                Text(mode.rawValue + " ・ " + (run.bodyAction?.rawValue ?? "本体操作の指定なし"))
            }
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
                    ReportShareButton(kind: .liveView) { preview.report }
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
