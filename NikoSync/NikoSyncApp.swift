import SwiftUI

@main
struct NikoSyncApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ConnectionView()
            }
            .preferredColorScheme(.dark)
            .tint(.mint)
        }
    }
}

struct DiagnosticsView: View {
    @State private var overUSB = false
    private let info = Bundle.main.infoDictionary ?? [:]

    var body: some View {
        List {
            Section {
                Label("オフライン診断", systemImage: "viewfinder")
                    .font(.title2.bold())
                    .foregroundStyle(.mint)
                Text("この診断では、カメラと通信せずに読み出し計画を計算します。")
                    .foregroundStyle(.secondary)
            }
            Section("分割読み出しのシミュレーション") {
                Picker("接続方式", selection: $overUSB) {
                    Text("Wi-Fi").tag(false)
                    Text("USB-C").tag(true)
                }
                .pickerStyle(.segmented)
                if let sizes = try? NikonAdapter.sampleReadSizes(overUSB: overUSB) {
                    LabeledContent("仮想ファイル", value: "5 MiB")
                    LabeledContent("読み出し回数", value: "\(sizes.count) 回")
                    HStack(spacing: 5) {
                        ForEach(sizes.indices, id: \.self) { index in
                            let mib = Int(sizes[index] / 1_048_576)
                            Text("\(mib)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(.mint, in: RoundedRectangle(cornerRadius: 7))
                                .accessibilityLabel("\(index + 1) 回目、\(mib) MiB")
                        }
                    }
                    Text("各欄は 1 回に要求する容量（MiB）です。実際の通信速度は測定していません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("読み出し計画を作成できません", systemImage: "exclamationmark.triangle")
                }
            }
            Section("ビルド情報") {
                LabeledContent("バージョン", value: info["CFBundleShortVersionString"] as? String ?? "不明")
                LabeledContent("ビルド", value: info["CFBundleVersion"] as? String ?? "不明")
                Text(NikonAdapter.sessionName)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                NavigationLink("OpenCine とライセンス") {
                    LicenseView()
                }
            }
        }
        .navigationTitle("NikoSync")
    }
}

private struct LicenseView: View {
    var body: some View {
        List {
            Section("OpenCineNikon · Apache License 2.0") {
                Text(NikonAdapter.revision).font(.footnote.monospaced())
                Text("OpenCineCore / OpenCineMedia / OpenCineCameraVocabulary / OpenCineGyro / OpenCineMotion")
                    .font(.footnote)
            }
            ForEach(["NOTICE", "LICENSE"], id: \.self) { file in
                NavigationLink(file) {
                    ScrollView {
                        Text((try? NikonAdapter.notice(file)) ?? "文書を読み込めません。")
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .padding()
                    }
                    .navigationTitle(file)
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .navigationTitle("OpenCine")
    }
}
