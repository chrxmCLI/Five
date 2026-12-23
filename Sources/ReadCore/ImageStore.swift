import CryptoKit
import Foundation

/// Pictures of saved articles on this device. The least recently used ones go first.
actor ImageStore {
    private let folder: URL
    private let limit: Int
    private var size: Int?

    init(folder: URL, limit: Int = 100 * 1024 * 1024) {
        self.folder = folder
        self.limit = limit
    }

    private func file(_ path: String) -> URL {
        let name = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name)
    }

    func contains(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path).path) }

    func data(_ path: String) -> Data? {
        let url = file(path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    func store(_ data: Data, path: String) {
        guard data.count <= limit / 4 else { return }
        do {
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var target = folder
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try target.setResourceValues(values)
            }
            let known = contains(path)
            #if os(iOS)
            try data.write(to: file(path), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file(path), options: .atomic)
            #endif
            if known { size = nil } else if let total = size { size = total + data.count }
            trim()
        } catch { /* An image that cannot be kept is loaded again next time. */ }
    }

    private func trim() {
        if let size, size <= limit { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        var files = found.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return (url: url, bytes: values?.fileSize ?? 0, used: values?.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.bytes }
        if total > limit {
            files.sort { $0.used < $1.used }
            // Leave some room, so that not every new picture starts another round.
            for file in files where total > limit * 4 / 5 {
                if (try? FileManager.default.removeItem(at: file.url)) != nil { total -= file.bytes }
            }
        }
        size = total
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
        size = nil
    }
}
