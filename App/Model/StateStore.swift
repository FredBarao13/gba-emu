import Foundation
import UIKit
import CryptoKit

struct StateSlotInfo: Identifiable {
    var id: Int { return slot }
    let slot: Int          // 1...10
    let exists: Bool
    let date: Date?
    let thumbnail: UIImage?
}

/// File locations of the 10 save-state slots (plus the automatic resume point) of one
/// save file. A state also contains that moment's game save, so loading one restores both.
struct StateStore {
    static let slotCount = 10
    let baseName: String

    private var fm: FileManager { return FileManager.default }

    var directory: URL {
        return AppPaths.states.appendingPathComponent(baseName, isDirectory: true)
    }

    func stateURL(slot: Int) -> URL { return directory.appendingPathComponent("slot\(slot).ss") }
    func thumbnailURL(slot: Int) -> URL { return directory.appendingPathComponent("slot\(slot).png") }
    var autoURL: URL { return directory.appendingPathComponent("auto.ss") }

    func ensureDirectory() {
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func info(slot: Int) -> StateSlotInfo {
        let url = stateURL(slot: slot)
        guard fm.fileExists(atPath: url.path) else {
            return StateSlotInfo(slot: slot, exists: false, date: nil, thumbnail: nil)
        }
        let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        var thumbnail: UIImage?
        if let data = try? Data(contentsOf: thumbnailURL(slot: slot)) {
            thumbnail = UIImage(data: data)
        }
        return StateSlotInfo(slot: slot, exists: true, date: date, thumbnail: thumbnail)
    }

    /// The slots in use and when each was written. Cheap: it does not load thumbnails.
    func existingSlotDates() -> [Int: Date] {
        var result: [Int: Date] = [:]
        for slot in 1...StateStore.slotCount {
            let url = stateURL(slot: slot)
            guard fm.fileExists(atPath: url.path) else { continue }
            let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            result[slot] = date ?? Date.distantPast
        }
        return result
    }

    func allInfo() -> [StateSlotInfo] {
        return (1...StateStore.slotCount).map { info(slot: $0) }
    }

    func writeThumbnail(_ pngData: Data, slot: Int) {
        try? pngData.write(to: thumbnailURL(slot: slot), options: .atomic)
    }

    func delete(slot: Int) {
        try? fm.removeItem(at: stateURL(slot: slot))
        try? fm.removeItem(at: thumbnailURL(slot: slot))
    }

    var hasAutoState: Bool { return fm.fileExists(atPath: autoURL.path) }

    // MARK: - Resume point (auto.ss)
    //
    // The resume point contains a copy of the game's battery save. Loading it would
    // roll the save back, so it is only used when the .sav on disk is exactly the one
    // that was current when the resume point was written (auto.sig = SHA-256 of it).
    // If the player saved in-game afterwards, the .sav differs and the game simply
    // starts from that save, like a real console.

    var autoSignatureURL: URL { return directory.appendingPathComponent("auto.sig") }

    static func signature(of saveURL: URL) -> String {
        let data = (try? Data(contentsOf: saveURL)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func writeAutoSignature(_ signature: String) {
        try? signature.data(using: .utf8)?.write(to: autoSignatureURL, options: .atomic)
    }

    /// True when a resume point exists and is safe to load on top of this save file.
    func autoStateIsUsable(saveURL: URL) -> Bool {
        guard hasAutoState,
              let stored = try? String(contentsOf: autoSignatureURL, encoding: .utf8) else { return false }
        return stored.trimmingCharacters(in: .whitespacesAndNewlines) == StateStore.signature(of: saveURL)
    }

    func deleteAutoState() {
        try? fm.removeItem(at: autoURL)
        try? fm.removeItem(at: autoSignatureURL)
    }
}
