import Foundation
import SwiftUI
import UIKit

/// Each share owns a private directory so two exports in the same second
/// cannot overwrite one another, even if the visible names are identical.
final class ReportFile: Identifiable {
    enum Kind: String { case wifi = "WiFi", liveView = "LiveView", controls = "Controls", review = "Review" }

    let url: URL
    private let directory: URL

    init(kind: Kind, contents: String,
         build: String? = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
         now: Date = Date(), timeZone: TimeZone = .current) throws {
        let files = FileManager.default
        directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.timeZone = timeZone
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let version = build.map { "-b\($0)" } ?? ""
        let name = "NikoSync-\(kind.rawValue)\(version)-\(stamp.string(from: now)).jsonl"
        url = directory.appendingPathComponent(name)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try Data(contents.utf8).write(to: url, options: .atomic)
        } catch {
            remove()
            throw error
        }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    deinit { remove() }
}

struct ReportShareButton: View {
    let kind: ReportFile.Kind
    let contents: () -> String
    @State private var file: ReportFile?
    @State private var failed = false

    var body: some View {
        Button {
            do {
                file = try ReportFile(kind: kind, contents: contents())
            } catch {
                failed = true
            }
        } label: {
            Label("匿名記録を共有（JSON Lines）", systemImage: "square.and.arrow.up")
        }
        .sheet(item: $file) { report in
            ReportShareSheet(file: report)
        }
        .alert("共有ファイルを作成できません", isPresented: $failed) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("空き容量を確認し、もう一度お試しください。試験記録は残っています。")
        }
    }
}

private struct ReportShareSheet: UIViewControllerRepresentable {
    let file: ReportFile

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        // Keep the file alive while another app or the Files picker reads it.
        controller.completionWithItemsHandler = { [file] _, _, _, _ in file.remove() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
