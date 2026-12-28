import Foundation
import Darwin

/// Immutable URLs can cross actors. The lock protects the only mutable state,
/// including idempotent cleanup when cancellation and deallocation race.
final class PreviewWorkspace: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var lease: Int32

    init(parent: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: parent, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        Self.cleanAbandoned(in: parent)
        url = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        lease = open(url.appendingPathComponent(".lease").path, O_CREAT | O_RDWR, 0o600)
        guard lease >= 0, flock(lease, LOCK_EX | LOCK_NB) == 0 else {
            if lease >= 0 { close(lease) }
            try? fm.removeItem(at: url)
            throw EPUBParseError.invalidArchive
        }
    }

    func cleanup() {
        lock.lock()
        defer { lock.unlock() }
        guard lease >= 0 else { return }
        try? FileManager.default.removeItem(at: url)
        close(lease)
        lease = -1
    }

    deinit { cleanup() }

    private static func cleanAbandoned(in parent: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: parent,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]) else { return }
        var removed = 0
        for url in entries {
            guard removed < 32, UUID(uuidString: url.lastPathComponent) != nil,
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate,
                  modified < Date().addingTimeInterval(-86_400) else { continue }
            let fd = open(url.appendingPathComponent(".lease").path, O_RDWR | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                try? fm.removeItem(at: url)
                removed += 1
            }
            close(fd)
        }
    }
}
