import Foundation

struct SaveBackup: Identifiable, Hashable {
    var id: String { return url.lastPathComponent }
    let url: URL
    let date: Date
    let reason: String
    let size: Int
}

/// Automatic copies of the battery save (.sav). A copy is made every time a game is
/// opened, before a state is loaded (which also restores the game's save to the moment
/// of the state) and before a save is replaced. Only the newest ones are kept.
enum SaveBackups {
    static let keepCount = 10
    private static let fm = FileManager.default

    private static var formatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }

    static func directory(baseName: String) -> URL {
        return AppPaths.backups.appendingPathComponent(baseName, isDirectory: true)
    }

    /// Copies `saveURL` unless it is missing/empty or identical to the newest backup.
    @discardableResult
    static func snapshot(saveURL: URL, baseName: String, reason: String) -> Bool {
        guard let data = try? Data(contentsOf: saveURL), !data.isEmpty else { return false }
        let dir = directory(baseName: baseName)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        if let newest = list(baseName: baseName).first, let previous = try? Data(contentsOf: newest.url), previous == data {
            return false
        }
        let name = "\(formatter.string(from: Date()))_\(AppPaths.sanitize(reason)).sav"
        do {
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
        } catch {
            return false
        }
        prune(baseName: baseName)
        return true
    }

    /// Newest first.
    static func list(baseName: String) -> [SaveBackup] {
        let dir = directory(baseName: baseName)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var result: [SaveBackup] = []
        for name in names where name.hasSuffix(".sav") {
            let url = dir.appendingPathComponent(name)
            let attributes = try? fm.attributesOfItem(atPath: url.path)
            let date = (attributes?[.modificationDate] as? Date) ?? Date.distantPast
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            let stem = (name as NSString).deletingPathExtension
            let reason = stem.components(separatedBy: "_").dropFirst().joined(separator: "_")
            result.append(SaveBackup(url: url, date: date, reason: reason, size: size))
        }
        return result.sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
    }

    private static func prune(baseName: String) {
        let all = list(baseName: baseName)
        if all.count > keepCount {
            for old in all.dropFirst(keepCount) {
                try? fm.removeItem(at: old.url)
            }
        }
    }

    /// Replaces the save with a backup (the current one is backed up first). The resume
    /// point of that save is deleted because it belongs to the old progress.
    static func restore(_ backup: SaveBackup, to saveURL: URL, baseName: String) throws {
        snapshot(saveURL: saveURL, baseName: baseName, reason: "antes-de-restaurar")
        let data = try Data(contentsOf: backup.url)
        try data.write(to: saveURL, options: .atomic)
        StateStore(baseName: baseName).deleteAutoState()
    }
}
