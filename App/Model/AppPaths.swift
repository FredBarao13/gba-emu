import Foundation

/// Where everything lives. All user data is inside the app's Documents folder
/// (visible in the Files app because UIFileSharingEnabled is on), so ROMs, saves
/// and states survive the app being closed, killed or updated.
///
///   Documents/ROMs/<name>.gba            imported games
///   Documents/Saves/<name>.sav           battery saves (what the game saves in-game)
///   Documents/States/<name>/slotN.ss     save states (N = 1...10), auto.ss = resume point
///   Documents/Backups/<name>/*.sav       automatic copies of the saves
///   Documents/Apagados/<id>/             saves deleted in the last 30 days (can be restored)
///   Documents/Cheats/<game>.json         cheat lists
///   Documents/Layouts/<id>.json          on-screen button layouts (+ choices.json)
///   Documents/BIOS/gba_bios.bin          optional real BIOS
///   Application Support/GBAEmu/          library index
enum AppPaths {
    static let fm = FileManager.default

    static var documents: URL {
        return fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appSupport: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("GBAEmu", isDirectory: true)
    }

    static var roms: URL { return documents.appendingPathComponent("ROMs", isDirectory: true) }
    static var saves: URL { return documents.appendingPathComponent("Saves", isDirectory: true) }
    static var states: URL { return documents.appendingPathComponent("States", isDirectory: true) }
    static var backups: URL { return documents.appendingPathComponent("Backups", isDirectory: true) }
    static var trash: URL { return documents.appendingPathComponent("Apagados", isDirectory: true) }
    static var cheats: URL { return documents.appendingPathComponent("Cheats", isDirectory: true) }
    static var layouts: URL { return documents.appendingPathComponent("Layouts", isDirectory: true) }
    static var covers: URL { return appSupport.appendingPathComponent("Covers", isDirectory: true) }
    static var bios: URL { return documents.appendingPathComponent("BIOS", isDirectory: true) }
    static var libraryFile: URL { return appSupport.appendingPathComponent("library.json") }

    static func ensureDirectories() {
        for dir in [roms, saves, states, backups, trash, cheats, layouts, covers, bios, appSupport] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Optional real BIOS dropped by the user (Files app > GBAEmu > BIOS).
    static var biosFile: URL? {
        let url = bios.appendingPathComponent("gba_bios.bin")
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    /// Removes characters that are not safe in file names.
    static func sanitize(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|\u{0}")
        let cleaned = name.components(separatedBy: bad).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Jogo" : trimmed
    }
}
