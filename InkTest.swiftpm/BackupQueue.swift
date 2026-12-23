import Foundation

/// Remembers which pages the PC does not have yet, also after the app stops.
struct BackupQueue: Codable, Equatable {
    /// The number changes with each edit. If it changes during an upload, the page must go again.
    private(set) var changed: [UUID: Int] = [:]
    private(set) var deleted: Set<UUID> = []

    var isEmpty: Bool { changed.isEmpty && deleted.isEmpty }

    mutating func pageChanged(_ id: UUID) { changed[id, default: 0] += 1 }

    mutating func pageDeleted(_ id: UUID) {
        changed[id] = nil
        deleted.insert(id)
    }

    mutating func uploaded(_ id: UUID, revision: Int?) {
        if changed[id] == revision { changed[id] = nil }
    }

    mutating func sentDeleted(_ ids: Set<UUID>) { deleted.subtract(ids) }

    /// Changed pages, and pages that the PC does not know, for example in a new backup folder.
    func uploads(local: [UUID], known: [UUID]) -> [UUID] {
        let known = Set(known)
        return local.filter { changed[$0] != nil || !known.contains($0) }
    }
}
