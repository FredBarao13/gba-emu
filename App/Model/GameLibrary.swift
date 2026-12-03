import Foundation
import Combine

/// One game on the home screen. The ROM file itself lives in Documents/ROMs, so the
/// entry can always be rebuilt from that folder (see `reconcile`).
struct GameEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var fileName: String        // inside Documents/ROMs
    var title: String           // shown on the home screen (editable)
    var code: String            // 4-letter cartridge code
    var headerTitle: String
    var addedAt: Date
    var lastPlayed: Date?
    var profiles: [String]      // extra save files ("perfis"); the main one is implicit

    var stem: String { return (fileName as NSString).deletingPathExtension }

    var romURL: URL { return AppPaths.roms.appendingPathComponent(fileName) }

    /// Base name shared by the save, the states and the backups of one save file.
    func baseName(profile: String) -> String {
        return profile.isEmpty ? stem : "\(stem) - \(AppPaths.sanitize(profile))"
    }

    func saveURL(profile: String) -> URL {
        return AppPaths.saves.appendingPathComponent(baseName(profile: profile) + ".sav")
    }

    var cheatsURL: URL { return AppPaths.cheats.appendingPathComponent(stem + ".json") }

    var coverURL: URL { return AppPaths.covers.appendingPathComponent(stem + ".png") }

    var subtitle: String {
        if let known = ROMHeader(title: headerTitle, code: code, hasFixedByte: true).knownName {
            return known
        }
        return headerTitle.isEmpty ? code : headerTitle
    }
}

enum LibraryError: LocalizedError {
    case badSize
    case notAGBA
    case zipUnsupported
    case copyFailed(String)
    case profileExists
    case progressUnavailable
    case progressCopyFailed(String)

    var errorDescription: String? {
        switch self {
        case .profileExists:
            return "Já existe um save com esse nome."
        case .progressUnavailable:
            return "O jogo 1 ainda não tem progresso salvo. Salve dentro do jogo (pelo menu do jogo) e tente de novo."
        case .progressCopyFailed(let message):
            return "Não foi possível copiar o progresso: \(message)"
        case .badSize:
            return "O arquivo tem um tamanho inválido para uma ROM de GBA."
        case .notAGBA:
            return "O arquivo não parece ser uma ROM de GBA (.gba)."
        case .zipUnsupported:
            return "Arquivos .zip não são suportados. Extraia a ROM (.gba) primeiro."
        case .copyFailed(let message):
            return "Não foi possível copiar o arquivo: \(message)"
        }
    }
}

/// The list of imported games. Everything is persisted immediately, so the games stay
/// on the home screen no matter how the app is closed.
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [GameEntry] = []

    private let fm = FileManager.default
    static let romExtensions: Set<String> = ["gba", "agb", "bin", "rom"]

    init() {
        AppPaths.ensureDirectories()
        load()
        reconcile()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: AppPaths.libraryFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([GameEntry].self, from: data) {
            games = decoded
        }
        // A damaged index is not a problem: reconcile() rebuilds it from Documents/ROMs.
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(games) else { return }
        try? data.write(to: AppPaths.libraryFile, options: .atomic)
    }

    private func sortGames() {
        games.sort { a, b in
            switch (a.lastPlayed, b.lastPlayed) {
            case let (x?, y?):
                if x != y { return x > y }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    /// Makes the index match the ROMs folder: ROMs added from the Files app show up,
    /// entries whose file is gone disappear.
    func reconcile() {
        // If the folder cannot be read for any reason, leave the index alone.
        guard let names = try? fm.contentsOfDirectory(atPath: AppPaths.roms.path) else { return }
        let romFiles = names.filter { Self.isROMFileName($0) }
        var changed = false

        let before = games.count
        games.removeAll { !romFiles.contains($0.fileName) }
        if games.count != before { changed = true }

        for name in romFiles.sorted() where !games.contains(where: { $0.fileName == name }) {
            if let entry = makeEntry(fileName: name) {
                games.append(entry)
                changed = true
            }
        }
        sortGames()
        if changed { persist() }
    }

    static func isROMFileName(_ name: String) -> Bool {
        if name.hasPrefix(".") { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return romExtensions.contains(ext)
    }

    private func makeEntry(fileName: String) -> GameEntry? {
        let url = AppPaths.roms.appendingPathComponent(fileName)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: ROMHeader.size)) ?? Data()
        guard let header = ROMHeader.parse(data) else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        return GameEntry(id: UUID(), fileName: fileName, title: stem, code: header.code,
                         headerTitle: header.title, addedAt: Date(), lastPlayed: nil, profiles: [])
    }

    // MARK: - Import

    /// Copies a ROM into the app. Returns the entry and whether it was new.
    @discardableResult
    func importROM(from url: URL) throws -> (entry: GameEntry, isNew: Bool) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ext == "zip" { throw LibraryError.zipUnsupported }

        let attributes = try fm.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size >= 0x200, size <= 33_554_432 else { throw LibraryError.badSize }

        let handle = try FileHandle(forReadingFrom: url)
        let headData = (try? handle.read(upToCount: ROMHeader.size)) ?? Data()
        try? handle.close()
        guard let header = ROMHeader.parse(headData) else { throw LibraryError.badSize }
        let looksLikeGBA = header.hasFixedByte || ext == "gba" || ext == "agb"
        guard looksLikeGBA else { throw LibraryError.notAGBA }

        // The same ROM imported twice is not duplicated.
        for game in games {
            let existing = game.romURL
            let existingSize = (try? fm.attributesOfItem(atPath: existing.path)[.size] as? NSNumber)?.intValue ?? -1
            if existingSize == size && fm.contentsEqual(atPath: existing.path, andPath: url.path) {
                return (game, false)
            }
        }

        AppPaths.ensureDirectories()
        let base = AppPaths.sanitize(url.deletingPathExtension().lastPathComponent)
        let fileName = uniqueFileName(base: base, ext: "gba")
        let destination = AppPaths.roms.appendingPathComponent(fileName)
        let temporary = AppPaths.roms.appendingPathComponent(".import-\(UUID().uuidString).tmp")

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do {
                try self.fm.copyItem(at: readURL, to: temporary)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            try? fm.removeItem(at: temporary)
            throw LibraryError.copyFailed(error.localizedDescription)
        }
        do {
            try fm.moveItem(at: temporary, to: destination)
        } catch {
            try? fm.removeItem(at: temporary)
            throw LibraryError.copyFailed(error.localizedDescription)
        }

        let stem = (fileName as NSString).deletingPathExtension
        let entry = GameEntry(id: UUID(), fileName: fileName, title: stem, code: header.code,
                              headerTitle: header.title, addedAt: Date(), lastPlayed: nil, profiles: [])
        games.append(entry)
        sortGames()
        persist()
        return (entry, true)
    }

    private func uniqueFileName(base: String, ext: String) -> String {
        var name = "\(base).\(ext)"
        var n = 2
        while fm.fileExists(atPath: AppPaths.roms.appendingPathComponent(name).path) {
            name = "\(base) (\(n)).\(ext)"
            n += 1
        }
        return name
    }

    // MARK: - Edits

    func game(withID id: UUID) -> GameEntry? {
        return games.first { $0.id == id }
    }

    func markPlayed(_ id: UUID) {
        guard let index = games.firstIndex(where: { $0.id == id }) else { return }
        games[index].lastPlayed = Date()
        sortGames()
        persist()
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = games.firstIndex(where: { $0.id == id }) else { return }
        games[index].title = trimmed
        sortGames()
        persist()
    }

    /// Removes a game. By default the saves, states and backups stay in the app, so the
    /// progress comes back if the ROM is imported again.
    func remove(_ id: UUID, deleteSaves: Bool) {
        guard let game = games.first(where: { $0.id == id }) else { return }
        try? fm.removeItem(at: game.romURL)
        try? fm.removeItem(at: game.coverURL)
        if deleteSaves {
            for profile in [""] + game.profiles {
                let base = game.baseName(profile: profile)
                try? fm.removeItem(at: game.saveURL(profile: profile))
                try? fm.removeItem(at: AppPaths.states.appendingPathComponent(base, isDirectory: true))
                try? fm.removeItem(at: AppPaths.backups.appendingPathComponent(base, isDirectory: true))
            }
            try? fm.removeItem(at: game.cheatsURL)
        }
        games.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Save profiles (extra save files of the same game)

    /// Adds a profile and returns its (sanitized) name, or nil when it is invalid or exists.
    @discardableResult
    func addProfile(_ id: UUID, name: String) -> String? {
        let clean = AppPaths.sanitize(name)
        guard let index = games.firstIndex(where: { $0.id == id }) else { return nil }
        let lowered = clean.lowercased()
        if games[index].profiles.contains(where: { $0.lowercased() == lowered }) { return nil }
        games[index].profiles.append(clean)
        persist()
        return clean
    }

    /// Creates a save that starts with the progress of another save file of the same game
    /// (`source` is the running game's .sav, already flushed to the disk by the caller).
    /// If the new name was used by an old save file that is still on the disk, that file is
    /// backed up first. On any failure the profile is not created.
    func addProfile(_ id: UUID, name: String, copyingProgressFrom source: URL) throws -> String {
        guard let index = games.firstIndex(where: { $0.id == id }) else {
            throw LibraryError.progressCopyFailed("jogo não encontrado")
        }
        guard let data = try? Data(contentsOf: source), !data.isEmpty else {
            throw LibraryError.progressUnavailable
        }
        guard let created = addProfile(id, name: name) else {
            throw LibraryError.profileExists
        }
        let game = games[index]
        let destination = game.saveURL(profile: created)
        let base = game.baseName(profile: created)
        do {
            SaveBackups.snapshot(saveURL: destination, baseName: base, reason: "antes-de-importar-progresso")
            try data.write(to: destination, options: .atomic)
            // A resume point of an older save under this name does not belong to the new progress.
            StateStore(baseName: base).deleteAutoState()
        } catch {
            removeProfile(id, name: created, deleteFiles: false)
            throw LibraryError.progressCopyFailed(error.localizedDescription)
        }
        return created
    }

    func removeProfile(_ id: UUID, name: String, deleteFiles: Bool) {
        guard let index = games.firstIndex(where: { $0.id == id }) else { return }
        let game = games[index]
        if deleteFiles {
            let base = game.baseName(profile: name)
            try? fm.removeItem(at: game.saveURL(profile: name))
            try? fm.removeItem(at: AppPaths.states.appendingPathComponent(base, isDirectory: true))
            try? fm.removeItem(at: AppPaths.backups.appendingPathComponent(base, isDirectory: true))
        }
        games[index].profiles.removeAll { $0 == name }
        persist()
    }

    /// Cover = the last frame of the game, saved when the player leaves.
    func saveCover(_ pngData: Data, for game: GameEntry) {
        try? pngData.write(to: game.coverURL, options: .atomic)
        objectWillChange.send()
    }
}
