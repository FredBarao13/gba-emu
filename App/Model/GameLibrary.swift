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

    /// A picture chosen by the player; it wins over the automatic cover (last frame of the game).
    var customCoverURL: URL { return AppPaths.covers.appendingPathComponent(stem + ".custom.jpg") }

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
    /// Goes up whenever a cover picture changes, so the home screen redraws the pictures.
    @Published private(set) var coverRevision = 0

    private let fm = FileManager.default
    static let romExtensions: Set<String> = ["gba", "agb", "bin", "rom"]

    init() {
        AppPaths.ensureDirectories()
        load()
        reconcile()
        SaveOps.purgeExpired(.app)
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
        try? fm.removeItem(at: game.customCoverURL)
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

    // MARK: - Replace, promote, delete (see SaveOps for the file work)

    /// Replaces the save `profile` ("" = main) with the progress stored in `source` (another
    /// save's .sav, or the running game's .sav after the caller flushed it). The old content is
    /// backed up first; the save states of `profile` are kept, its resume point is dropped.
    func replaceSave(_ id: UUID, profile: String, from source: URL) throws {
        guard let game = game(withID: id) else { throw SaveOpsError.notFound }
        let base = game.baseName(profile: profile)
        try SaveOps.copyProgress(.app, source: source, destBase: base) { destination in
            SaveBackups.snapshot(saveURL: destination, baseName: base, reason: "antes-de-substituir")
        }
        objectWillChange.send()
    }

    /// Makes the extra save `profile` the main save; the old main save becomes an extra save
    /// called `oldMainName` (an automatic name when it is empty). Returns that name.
    @discardableResult
    func promote(_ id: UUID, profile: String, oldMainName: String) throws -> String {
        guard let index = games.firstIndex(where: { $0.id == id }), !profile.isEmpty,
              games[index].profiles.contains(profile) else { throw SaveOpsError.notFound }
        let game = games[index]
        let others = game.profiles.filter { $0 != profile }
        func taken(_ name: String) -> Bool {
            return others.contains { $0.lowercased() == name.lowercased() }
        }
        var newName: String
        let trimmed = oldMainName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            newName = SaveOps.uniqueName(wanted: "", fallback: "Save anterior") { candidate in
                if candidate.lowercased() == profile.lowercased() { return false }
                return !taken(candidate) && !SaveOps.unitExists(.app, game.baseName(profile: candidate))
            }
        } else {
            newName = AppPaths.sanitize(trimmed)
            if taken(newName) { throw SaveOpsError.nameExists }
            // The file system ignores upper/lower case: same name as the promoted save = same files.
            if newName.lowercased() == profile.lowercased() { newName = profile }
        }
        let newBase = game.baseName(profile: newName)
        if newName != profile && SaveOps.unitExists(.app, newBase) {
            // Leftover files of an old save with this name: keep them in the trash.
            try SaveOps.moveToTrash(.app, base: newBase, gameStem: game.stem, gameTitle: game.title,
                                    profile: newName, reason: "arquivos-antigos")
        }
        try SaveOps.promote(.app, mainBase: game.baseName(profile: ""), secondaryBase: game.baseName(profile: profile), newBase: newBase)
        if let position = games[index].profiles.firstIndex(of: profile) {
            games[index].profiles[position] = newName
        }
        persist()
        return newName
    }

    /// Deletes one save ("" = main). Its files go to the trash for 30 days.
    func deleteSave(_ id: UUID, profile: String) throws {
        guard let game = game(withID: id) else { throw SaveOpsError.notFound }
        try SaveOps.moveToTrash(.app, base: game.baseName(profile: profile), gameStem: game.stem,
                                gameTitle: game.title, profile: profile, reason: "apagado")
        if !profile.isEmpty {
            removeProfile(id, name: profile, deleteFiles: false)
        }
        objectWillChange.send()
    }

    /// Deletes every save of the game (the game starts from zero). All of it goes to the trash
    /// for 30 days. Returns how many saves had something to delete.
    @discardableResult
    func deleteAllSaves(_ id: UUID) throws -> Int {
        guard let game = game(withID: id) else { throw SaveOpsError.notFound }
        var count = 0
        for profile in [""] + game.profiles {
            let moved = try SaveOps.moveToTrash(.app, base: game.baseName(profile: profile), gameStem: game.stem,
                                                gameTitle: game.title, profile: profile, reason: "apagar-tudo")
            if moved != nil { count += 1 }
            if !profile.isEmpty {
                removeProfile(id, name: profile, deleteFiles: false)
            }
        }
        objectWillChange.send()
        return count
    }

    /// Brings a deleted save back as an extra save (its old name, or "Principal apagado" for the
    /// old main save; a number is added if the name is taken). Returns the name used.
    @discardableResult
    func restoreFromTrash(_ id: UUID, entry: TrashEntry) throws -> String {
        guard let game = game(withID: id) else { throw SaveOpsError.notFound }
        let name = SaveOps.uniqueName(wanted: entry.profile, fallback: "Principal apagado") { candidate in
            let lowered = candidate.lowercased()
            if game.profiles.contains(where: { $0.lowercased() == lowered }) { return false }
            return !SaveOps.unitExists(.app, game.baseName(profile: candidate))
        }
        guard let created = addProfile(id, name: name) else { throw SaveOpsError.nameExists }
        do {
            try SaveOps.restore(.app, entryID: entry.id, toBase: game.baseName(profile: created))
        } catch {
            removeProfile(id, name: created, deleteFiles: false)
            throw error
        }
        return created
    }

    /// Cover = the last frame of the game, saved when the player leaves.
    func saveCover(_ pngData: Data, for game: GameEntry) {
        try? pngData.write(to: game.coverURL, options: .atomic)
        coverRevision += 1
    }

    /// A cover picked from the photo library (already cropped to 3:2, JPEG).
    func setCustomCover(_ jpegData: Data, for game: GameEntry) throws {
        do {
            try jpegData.write(to: game.customCoverURL, options: .atomic)
        } catch {
            throw LibraryError.copyFailed(error.localizedDescription)
        }
        coverRevision += 1
    }

    /// Back to the automatic cover (last frame of the game).
    func removeCustomCover(for game: GameEntry) {
        try? fm.removeItem(at: game.customCoverURL)
        coverRevision += 1
    }

    func hasCustomCover(_ game: GameEntry) -> Bool {
        return fm.fileExists(atPath: game.customCoverURL.path)
    }
}
