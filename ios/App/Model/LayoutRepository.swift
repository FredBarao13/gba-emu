import Foundation

/// Where one layout applies.
enum LayoutScope: Equatable {
    case game          // chosen for this game only
    case everyGame     // the layout used by every game that has none of its own
    case original      // nothing chosen: the original layout
}

/// Saves the layouts as files (one JSON file per layout) plus one small file with the choices
/// (which layout is the default, which games have their own). No UserDefaults: the files are in
/// the app's Documents folder, so they are easy to back up and survive updates.
///
///   Documents/Layouts/<id>.json     one layout
///   Documents/Layouts/choices.json  default layout and the layout of each game
///
/// Plain Foundation, so it can be tested on Linux. `LayoutStore` wraps it for SwiftUI.
final class LayoutRepository {
    struct Choices: Codable, Equatable {
        var defaultID: UUID?
        /// Game (ROM file name without extension) -> layout.
        var perGame: [String: UUID] = [:]
    }

    let directory: URL
    private(set) var presets: [LayoutPreset] = []
    private(set) var choices = Choices()
    private let fm = FileManager.default

    init(directory: URL) {
        self.directory = directory
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    private var choicesURL: URL { return directory.appendingPathComponent("choices.json") }

    private func fileURL(_ id: UUID) -> URL {
        return directory.appendingPathComponent("\(id.uuidString).json")
    }

    // MARK: - Reading

    /// Reads everything. A file that cannot be read is skipped and left where it is (it is never
    /// deleted), so a damaged file can never take the other layouts down with it.
    private func load() {
        var loaded: [LayoutPreset] = []
        let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension.lowercased() == "json" && url.lastPathComponent != "choices.json" {
            guard let data = try? Data(contentsOf: url),
                  let preset = try? JSONDecoder().decode(LayoutPreset.self, from: data) else { continue }
            // The original layout is built in; a copy on disk with its id is ignored.
            guard preset.id != LayoutPreset.builtInID else { continue }
            if loaded.contains(where: { $0.id == preset.id }) { continue }
            loaded.append(preset.sanitized())
        }
        loaded.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        presets = loaded
        if let data = try? Data(contentsOf: choicesURL),
           let stored = try? JSONDecoder().decode(Choices.self, from: data) {
            choices = stored
        }
        cleanChoices()
    }

    /// Choices that point to a layout that no longer exists are dropped.
    private func cleanChoices() {
        let ids = Set(presets.map { $0.id })
        var changed = false
        if let id = choices.defaultID, !ids.contains(id) {
            choices.defaultID = nil
            changed = true
        }
        for (game, id) in choices.perGame where id != LayoutPreset.builtInID && !ids.contains(id) {
            choices.perGame[game] = nil
            changed = true
        }
        if changed { writeChoices() }
    }

    // MARK: - Lookup

    func preset(withID id: UUID) -> LayoutPreset? {
        if id == LayoutPreset.builtInID { return LayoutPreset.builtIn }
        return presets.first { $0.id == id }
    }

    /// Every layout, the original first.
    var allPresets: [LayoutPreset] {
        return [LayoutPreset.builtIn] + presets
    }

    /// The layout a game uses: its own, else the default, else the original.
    func active(forGame game: String?) -> (preset: LayoutPreset, scope: LayoutScope) {
        if let game = game, let id = choices.perGame[game] {
            if id == LayoutPreset.builtInID {
                return (LayoutPreset.builtIn, .game)
            }
            if let preset = presets.first(where: { $0.id == id }) {
                return (preset, .game)
            }
        }
        if let id = choices.defaultID, let preset = presets.first(where: { $0.id == id }) {
            return (preset, .everyGame)
        }
        return (LayoutPreset.builtIn, .original)
    }

    // MARK: - Writing

    @discardableResult
    private func write(_ preset: LayoutPreset) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(preset) else { return false }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(preset.id), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func writeChoices() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(choices) else { return }
        try? data.write(to: choicesURL, options: .atomic)
    }

    private func sortPresets() {
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// A name that no other layout uses ("Meu layout", "Meu layout 2"...).
    func uniqueName(_ wanted: String, excluding id: UUID? = nil) -> String {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Layout" : String(trimmed.prefix(60))
        let taken = Set((presets.map { ($0.id, $0.name) } + [(LayoutPreset.builtInID, LayoutPreset.builtInName)])
            .filter { $0.0 != id }
            .map { $0.1.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// Creates a new layout from the buttons of `source` (a new id, the name made unique).
    @discardableResult
    func create(name: String, from source: LayoutPreset) -> LayoutPreset? {
        var preset = source.sanitized()
        preset.id = UUID()
        preset.name = uniqueName(name)
        guard write(preset) else { return nil }
        presets.append(preset)
        sortPresets()
        return preset
    }

    /// Saves changes to an existing layout of the user. The original cannot be changed.
    @discardableResult
    func save(_ preset: LayoutPreset) -> Bool {
        guard preset.id != LayoutPreset.builtInID,
              let index = presets.firstIndex(where: { $0.id == preset.id }) else { return false }
        var clean = preset.sanitized()
        clean.name = uniqueName(clean.name, excluding: clean.id)
        guard write(clean) else { return false }
        presets[index] = clean
        sortPresets()
        return true
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        guard var preset = presets.first(where: { $0.id == id }) else { return false }
        preset.name = name
        return save(preset)
    }

    @discardableResult
    func duplicate(_ id: UUID) -> LayoutPreset? {
        guard let source = preset(withID: id) else { return nil }
        return create(name: source.name + " (cópia)", from: source)
    }

    /// Deletes a layout. Games and the default that used it go back to the original.
    func delete(_ id: UUID) {
        guard id != LayoutPreset.builtInID, presets.contains(where: { $0.id == id }) else { return }
        try? fm.removeItem(at: fileURL(id))
        presets.removeAll { $0.id == id }
        cleanChoices()
    }

    /// nil = the original layout.
    func setDefault(_ id: UUID?) {
        if let id = id, id != LayoutPreset.builtInID, presets.contains(where: { $0.id == id }) {
            choices.defaultID = id
        } else {
            choices.defaultID = nil
        }
        writeChoices()
    }

    /// nil = the game goes back to the default. The original layout can be chosen for one game
    /// too (even when the default is a layout of the user).
    func setLayout(_ id: UUID?, forGame game: String) {
        if let id = id, id == LayoutPreset.builtInID || presets.contains(where: { $0.id == id }) {
            choices.perGame[game] = id
        } else {
            choices.perGame[game] = nil
        }
        writeChoices()
    }

    /// Back to the original layout everywhere (the layouts themselves are kept).
    func useOriginalEverywhere() {
        choices = Choices()
        writeChoices()
    }
}
