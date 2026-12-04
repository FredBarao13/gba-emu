import Foundation
import Combine

/// The layouts for SwiftUI: a thin ObservableObject around `LayoutRepository` (which does the
/// file work and is tested on Linux). One shared instance serves the whole app.
final class LayoutStore: ObservableObject {
    static let shared = LayoutStore()

    private let repository: LayoutRepository

    /// The user's layouts (the original one is always available on top of these).
    @Published private(set) var presets: [LayoutPreset]
    @Published private(set) var defaultID: UUID?
    @Published private(set) var perGame: [String: UUID]

    init(directory: URL = AppPaths.layouts) {
        repository = LayoutRepository(directory: directory)
        presets = repository.presets
        defaultID = repository.choices.defaultID
        perGame = repository.choices.perGame
    }

    private func refresh() {
        presets = repository.presets
        defaultID = repository.choices.defaultID
        perGame = repository.choices.perGame
    }

    var allPresets: [LayoutPreset] { return repository.allPresets }

    func preset(withID id: UUID) -> LayoutPreset? { return repository.preset(withID: id) }

    /// The layout a game is using and where that choice comes from.
    func active(forGame game: String?) -> (preset: LayoutPreset, scope: LayoutScope) {
        return repository.active(forGame: game)
    }

    func uniqueName(_ wanted: String) -> String { return repository.uniqueName(wanted) }

    @discardableResult
    func create(name: String, from source: LayoutPreset) -> LayoutPreset? {
        let created = repository.create(name: name, from: source)
        refresh()
        return created
    }

    @discardableResult
    func save(_ preset: LayoutPreset) -> Bool {
        let ok = repository.save(preset)
        refresh()
        return ok
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        let ok = repository.rename(id, to: name)
        refresh()
        return ok
    }

    @discardableResult
    func duplicate(_ id: UUID) -> LayoutPreset? {
        let copy = repository.duplicate(id)
        refresh()
        return copy
    }

    func delete(_ id: UUID) {
        repository.delete(id)
        refresh()
    }

    func setDefault(_ id: UUID?) {
        repository.setDefault(id)
        refresh()
    }

    func setLayout(_ id: UUID?, forGame game: String) {
        repository.setLayout(id, forGame: game)
        refresh()
    }

    func useOriginalEverywhere() {
        repository.useOriginalEverywhere()
        refresh()
    }
}
