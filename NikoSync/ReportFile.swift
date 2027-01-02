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
        url = directory.appendingPathComponent(
            Self.name(kind.rawValue, build: build, now: now, timeZone: timeZone) + ".jsonl")
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try Data(contents.utf8).write(to: url, options: .atomic)
        } catch {
            remove()
            throw error
        }
    }

    /// Every non-empty report in one zip. Foundation creates the archive when a
    /// folder is read for uploading, so no compression library is needed.
    init(all reports: [(kind: Kind, contents: String)],
         build: String? = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
         now: Date = Date(), timeZone: TimeZone = .current) throws {
        let files = FileManager.default
        directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = Self.name("Logs", build: build, now: now, timeZone: timeZone)
        url = directory.appendingPathComponent(name + ".zip")
        let folder = directory.appendingPathComponent(name, isDirectory: true)
        do {
            let filled = reports.filter { !$0.contents.isEmpty }
            guard !filled.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for report in filled {
                let file = Self.name(report.kind.rawValue, build: build, now: now, timeZone: timeZone) + ".jsonl"
                try Data(report.contents.utf8).write(to: folder.appendingPathComponent(file), options: .atomic)
            }
            var refusal: NSError?
            var failure: Error?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &refusal) { archive in
                do { try files.copyItem(at: archive, to: url) } catch { failure = error }
            }
            if let error = refusal ?? failure { throw error }
            try files.removeItem(at: folder)
        } catch {
            remove()
            throw error
        }
    }

    private static func name(_ kind: String, build: String?, now: Date, timeZone: TimeZone) -> String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.timeZone = timeZone
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let version = build.map { "-b\($0)" } ?? ""
        return "NikoSync-\(kind)\(version)-\(stamp.string(from: now))"
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    deinit { remove() }
}

struct ReportShareButton: View {
    private let title: String
    private let make: () throws -> ReportFile
    @State private var file: ReportFile?
    @State private var failed = false

    init(kind: ReportFile.Kind, contents: @escaping () -> String) {
        title = "匿名記録を共有（JSON Lines）"
        make = { try ReportFile(kind: kind, contents: contents()) }
    }

    init(all reports: @escaping () -> [(kind: ReportFile.Kind, contents: String)]) {
        title = "すべての匿名記録を共有（zip）"
        make = { try ReportFile(all: reports()) }
    }

    var body: some View {
        Button {
            do {
                file = try make()
            } catch {
                failed = true
            }
        } label: {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .sheet(item: $file) { report in
            ReportShareSheet(file: report)
        }
        .alert("共有ファイルを作成できません", isPresented: $failed) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("記録があるか、空き容量が足りているかを確認してください。記録は変更していません。")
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
