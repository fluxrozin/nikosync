import Foundation

// Exported counts only. Handles and filenames never leave CardLedger.
struct CardAudit: Codable, Equatable {
    var scans = 0
    var incomplete = 0
    var baseline = 0
    var added = 0
    /// Announced no later than the listing that first contained the file.
    var notified = 0
    /// Listed first, announced afterwards.
    var late = 0
    /// Listed, never announced so far. Recovered only by the card difference.
    var silent = 0
    /// Announced before a complete listing began, but never listed.
    var unlisted = 0
    /// Announced, but already in the baseline. Old or new cannot be decided.
    var uncertain = 0
    var removed = 0
    var cardChanges = 0
    var jpeg = 0
    var raw = 0
    var heif = 0
    var movie = 0
    var other = 0
    var unread = 0
    var lastMS: Int?
    var durationMS: Int?
    var maxDurationMS: Int?
    var maxLagMS: Int?
}

/// Reconciles ObjectAdded handles with card listings for one connection.
struct CardLedger {
    struct Location: Hashable {
        let storage: UInt32
        let handle: UInt32
    }

    enum Kind { case jpeg, raw, heif, movie, folder, other }

    private struct File {
        let listedMS: Int
        var kind: Kind?
    }

    private var present: [UInt32: Set<UInt32>] = [:]
    private var baseline = Set<Location>()
    private var files: [Location: File] = [:]
    private var announced: [UInt32: Int] = [:]
    private var listed = Set<UInt32>()
    private var completeStartMS: Int?
    private var counts = CardAudit()

    mutating func announce(_ handle: UInt32, at ms: Int) {
        if announced[handle] == nil { announced[handle] = ms }
    }

    /// `cards` holds only storages that acknowledged their listing. A refused
    /// card keeps its previous state; it must never look like an empty card.
    mutating func absorb(_ cards: [UInt32: Set<UInt32>], complete: Bool, startMS: Int, endMS: Int) {
        for (storage, handles) in cards {
            listed.formUnion(handles)
            if let previous = present[storage] {
                counts.removed += previous.subtracting(handles).count
                for handle in handles.subtracting(previous) {
                    let location = Location(storage: storage, handle: handle)
                    guard files[location] == nil, !baseline.contains(location) else { continue }
                    files[location] = File(listedMS: endMS)
                }
            } else {
                baseline.formUnion(handles.map { Location(storage: storage, handle: $0) })
            }
            present[storage] = handles
        }
        if complete {
            // A card that left the storage list needs a new baseline on return.
            for storage in present.keys where cards[storage] == nil {
                present[storage] = nil
                baseline = baseline.filter { $0.storage != storage }
                counts.cardChanges += 1
            }
            completeStartMS = startMS
        } else {
            counts.incomplete += 1
        }
        counts.scans += 1
        counts.lastMS = endMS
        counts.durationMS = endMS - startMS
        counts.maxDurationMS = max(counts.maxDurationMS ?? 0, endMS - startMS)
    }

    var unread: [Location] {
        files.filter { $0.value.kind == nil }.map(\.key)
            .sorted { ($0.storage, $0.handle) < ($1.storage, $1.handle) }
    }

    mutating func classify(_ location: Location, as kind: Kind) {
        files[location]?.kind = kind
    }

    static func kind(format: UInt16, filename: String) -> Kind {
        if format == 0x3001 { return .folder }
        switch filename.split(separator: ".").last?.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "nef", "nrw": return .raw
        case "hif", "heif", "heic": return .heif
        case "mov", "mp4", "nev", "r3d": return .movie
        default: return .other
        }
    }

    var audit: CardAudit {
        var result = counts
        result.baseline = baseline.count
        let old = Set(baseline.map(\.handle))
        let fresh = Set(files.keys.map(\.handle))
        for (location, file) in files {
            switch file.kind {
            case .folder: continue
            case .jpeg: result.jpeg += 1
            case .raw: result.raw += 1
            case .heif: result.heif += 1
            case .movie: result.movie += 1
            case .other: result.other += 1
            case nil: result.unread += 1
            }
            result.added += 1
            guard let ms = announced[location.handle] else {
                result.silent += 1
                continue
            }
            if ms <= file.listedMS {
                result.notified += 1
                result.maxLagMS = max(result.maxLagMS ?? 0, file.listedMS - ms)
            } else { result.late += 1 }
        }
        for (handle, ms) in announced where !fresh.contains(handle) {
            if old.contains(handle) { result.uncertain += 1 }
            else if let start = completeStartMS, ms < start, !listed.contains(handle) {
                result.unlisted += 1
            }
        }
        return result
    }
}
