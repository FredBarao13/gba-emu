import Foundation

// File operations on save files, with no UIKit so they can be tested on Linux
// (scripts/test_layout_linux.sh).
//
// A "save unit" is everything that belongs to one save file, found by its base name:
//   Saves/<base>.sav        what the game saved in-game
//   States/<base>/          the 10 save states and the resume point
//   Backups/<base>/         automatic copies of the .sav
// The main save's base name is the ROM's file name without extension; an extra save is
// "<rom> - <name>".

struct SaveDirs {
    var saves: URL
    var states: URL
    var backups: URL
    var trash: URL

    /// The folders the app really uses.
    static var app: SaveDirs {
        return SaveDirs(saves: AppPaths.saves, states: AppPaths.states, backups: AppPaths.backups, trash: AppPaths.trash)
    }

    func savePath(_ base: String) -> URL { return saves.appendingPathComponent(base + ".sav") }
    func statesPath(_ base: String) -> URL { return states.appendingPathComponent(base, isDirectory: true) }
    func backupsPath(_ base: String) -> URL { return backups.appendingPathComponent(base, isDirectory: true) }

    /// The three places of one save unit.
    func parts(_ base: String) -> [URL] {
        return [savePath(base), statesPath(base), backupsPath(base)]
    }
}

enum SaveOpsError: LocalizedError, Equatable {
    case emptySource
    case sameSave
    case destinationBusy
    case nameExists
    case notFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .emptySource:
            return "O save de origem ainda está vazio (nunca foi salvo dentro do jogo)."
        case .sameSave:
            return "Origem e destino são o mesmo save."
        case .destinationBusy:
            return "Já existem arquivos com esse nome."
        case .nameExists:
            return "Já existe um save com esse nome."
        case .notFound:
            return "Não encontrado."
        case .failed(let message):
            return "Não foi possível concluir: \(message)"
        }
    }
}

/// One save that was deleted and is waiting in the "Apagados" folder.
struct TrashEntry: Identifiable, Equatable {
    let id: String              // folder name
    let gameStem: String
    let gameTitle: String
    /// "" = it was the main save.
    let profile: String
    let reason: String
    let deletedAt: Date
    let hasSave: Bool
    let stateCount: Int
    let bytes: Int64
}

private struct TrashMeta: Codable {
    var gameStem: String
    var gameTitle: String
    var profile: String
    var reason: String
    var deletedAt: Date
}

enum SaveOps {
    /// How long a deleted save stays restorable.
    static let trashDays = 30

    private static var fm: FileManager { return FileManager.default }

    // MARK: - Queries

    static func exists(_ url: URL) -> Bool {
        return fm.fileExists(atPath: url.path)
    }

    /// True when any file of this save unit is on the disk.
    static func unitExists(_ dirs: SaveDirs, _ base: String) -> Bool {
        return dirs.parts(base).contains { exists($0) }
    }

    // MARK: - Moving a unit (with undo)

    /// Moves a list of (from, to) pairs. If one fails, the ones already done are undone.
    private static func moveAll(_ pairs: [(URL, URL)]) throws {
        var done: [(URL, URL)] = []
        do {
            for (from, to) in pairs where exists(from) {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if exists(to) {
                    throw SaveOpsError.destinationBusy
                }
                try fm.moveItem(at: from, to: to)
                done.append((from, to))
            }
        } catch {
            for (from, to) in done.reversed() {
                try? fm.moveItem(at: to, to: from)
            }
            if let known = error as? SaveOpsError { throw known }
            throw SaveOpsError.failed(error.localizedDescription)
        }
    }

    private static func unitPairs(_ dirs: SaveDirs, from: String, to: String) -> [(URL, URL)] {
        return Array(zip(dirs.parts(from), dirs.parts(to)))
    }

    // MARK: - Replace a save with other progress

    /// Writes `source`'s content over the save `destBase`. `beforeOverwrite` is called with the
    /// destination .sav (only if it exists) so the caller can back it up first. The destination's
    /// resume point is dropped (it belongs to the old progress); its save states stay.
    static func copyProgress(_ dirs: SaveDirs, source: URL, destBase: String, beforeOverwrite: (URL) -> Void) throws {
        let destination = dirs.savePath(destBase)
        if source.standardizedFileURL == destination.standardizedFileURL {
            throw SaveOpsError.sameSave
        }
        guard let data = try? Data(contentsOf: source), !data.isEmpty else {
            throw SaveOpsError.emptySource
        }
        do {
            try fm.createDirectory(at: dirs.saves, withIntermediateDirectories: true)
            if exists(destination) {
                beforeOverwrite(destination)
            }
            try data.write(to: destination, options: .atomic)
        } catch {
            throw SaveOpsError.failed(error.localizedDescription)
        }
        let states = dirs.statesPath(destBase)
        try? fm.removeItem(at: states.appendingPathComponent("auto.ss"))
        try? fm.removeItem(at: states.appendingPathComponent("auto.sig"))
    }

    // MARK: - Make a secondary save the main one

    /// The files of `secondaryBase` become the main save, and the old main save's files become
    /// `newBase`. Nothing is copied or lost: states and backups travel with their save. If any
    /// step fails everything goes back where it was. `newBase` may equal `secondaryBase`.
    static func promote(_ dirs: SaveDirs, mainBase: String, secondaryBase: String, newBase: String) throws {
        guard mainBase != secondaryBase, newBase != mainBase else {
            throw SaveOpsError.sameSave
        }
        if newBase != secondaryBase && unitExists(dirs, newBase) {
            throw SaveOpsError.destinationBusy
        }
        let temporary = mainBase + " - __troca__"
        if unitExists(dirs, temporary) {
            throw SaveOpsError.destinationBusy
        }
        var done: [(URL, URL)] = []
        let steps: [(String, String)] = [(mainBase, temporary), (secondaryBase, mainBase), (temporary, newBase)]
        do {
            for (from, to) in steps {
                let pairs = unitPairs(dirs, from: from, to: to)
                try moveAll(pairs)
                done.append(contentsOf: pairs.filter { exists($0.1) })
            }
        } catch {
            for (from, to) in done.reversed() {
                try? fm.moveItem(at: to, to: from)
            }
            if let known = error as? SaveOpsError { throw known }
            throw SaveOpsError.failed(error.localizedDescription)
        }
    }

    // MARK: - Trash ("Apagados")

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Moves the whole unit into the trash folder. Returns the entry id, or nil when there was
    /// nothing to move (an empty save is not worth keeping).
    @discardableResult
    static func moveToTrash(_ dirs: SaveDirs, base: String, gameStem: String, gameTitle: String,
                            profile: String, reason: String, now: Date = Date()) throws -> String? {
        guard unitExists(dirs, base) else { return nil }
        let id = "\(stamp.string(from: now))-\(UUID().uuidString.prefix(8))"
        let folder = dirs.trash.appendingPathComponent(id, isDirectory: true)
        let pairs: [(URL, URL)] = [
            (dirs.savePath(base), folder.appendingPathComponent("save.sav")),
            (dirs.statesPath(base), folder.appendingPathComponent("states", isDirectory: true)),
            (dirs.backupsPath(base), folder.appendingPathComponent("backups", isDirectory: true)),
        ]
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try moveAll(pairs)
            let meta = TrashMeta(gameStem: gameStem, gameTitle: gameTitle, profile: profile, reason: reason, deletedAt: now)
            try encoder().encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        } catch {
            // moveAll already put the files back; remove the empty folder.
            try? fm.removeItem(at: folder)
            if let known = error as? SaveOpsError { throw known }
            throw SaveOpsError.failed(error.localizedDescription)
        }
        return id
    }

    private static func size(of url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        for name in (try? fm.subpathsOfDirectory(atPath: url.path)) ?? [] {
            total += size(of: url.appendingPathComponent(name))
        }
        return total
    }

    /// Entries of the trash, newest first. `stem` limits them to one game.
    static func trashEntries(_ dirs: SaveDirs, gameStem: String? = nil) -> [TrashEntry] {
        guard let names = try? fm.contentsOfDirectory(atPath: dirs.trash.path) else { return [] }
        var result: [TrashEntry] = []
        for name in names {
            let folder = dirs.trash.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
                  let meta = try? decoder().decode(TrashMeta.self, from: data) else { continue }
            if let stem = gameStem, meta.gameStem != stem { continue }
            let states = folder.appendingPathComponent("states", isDirectory: true)
            let stateCount = ((try? fm.contentsOfDirectory(atPath: states.path)) ?? []).filter { $0.hasSuffix(".ss") && $0 != "auto.ss" }.count
            result.append(TrashEntry(id: name, gameStem: meta.gameStem, gameTitle: meta.gameTitle, profile: meta.profile,
                                     reason: meta.reason, deletedAt: meta.deletedAt,
                                     hasSave: exists(folder.appendingPathComponent("save.sav")),
                                     stateCount: stateCount, bytes: size(of: folder)))
        }
        return result.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Puts a trash entry back as the save `toBase` (which must be free).
    static func restore(_ dirs: SaveDirs, entryID: String, toBase: String) throws {
        let folder = dirs.trash.appendingPathComponent(entryID, isDirectory: true)
        guard exists(folder.appendingPathComponent("meta.json")) else { throw SaveOpsError.notFound }
        if unitExists(dirs, toBase) { throw SaveOpsError.destinationBusy }
        let pairs: [(URL, URL)] = [
            (folder.appendingPathComponent("save.sav"), dirs.savePath(toBase)),
            (folder.appendingPathComponent("states", isDirectory: true), dirs.statesPath(toBase)),
            (folder.appendingPathComponent("backups", isDirectory: true), dirs.backupsPath(toBase)),
        ]
        try moveAll(pairs)
        try? fm.removeItem(at: folder)
    }

    static func deleteEntry(_ dirs: SaveDirs, entryID: String) {
        try? fm.removeItem(at: dirs.trash.appendingPathComponent(entryID, isDirectory: true))
    }

    /// Deletes what has been in the trash for more than `trashDays` days.
    @discardableResult
    static func purgeExpired(_ dirs: SaveDirs, now: Date = Date()) -> Int {
        guard let names = try? fm.contentsOfDirectory(atPath: dirs.trash.path) else { return 0 }
        let limit = TimeInterval(trashDays) * 86_400
        var removed = 0
        for name in names {
            let folder = dirs.trash.appendingPathComponent(name, isDirectory: true)
            var date: Date?
            if let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
               let meta = try? decoder().decode(TrashMeta.self, from: data) {
                date = meta.deletedAt
            } else {
                date = (try? fm.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
            }
            if let date = date, now.timeIntervalSince(date) > limit {
                try? fm.removeItem(at: folder)
                removed += 1
            }
        }
        return removed
    }

    // MARK: - Names

    /// `wanted` (or `fallback` when empty), with " 2", " 3"... added until `isFree` accepts it.
    static func uniqueName(wanted: String, fallback: String, isFree: (String) -> Bool) -> String {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = AppPaths.sanitize(trimmed.isEmpty ? fallback : trimmed)
        if isFree(root) { return root }
        var number = 2
        while !isFree("\(root) \(number)") {
            number += 1
        }
        return "\(root) \(number)"
    }
}
