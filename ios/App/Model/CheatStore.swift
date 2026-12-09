import Foundation

/// Code formats understood by the core. The raw values match GBAB_CHEAT_* in gbab.h.
enum CheatType: Int, Codable, CaseIterable, Identifiable {
    case auto = 0
    case gameShark = 1
    case actionReplay = 2
    case codeBreaker = 3
    case raw = 4

    var id: Int { return rawValue }

    var label: String {
        switch self {
        case .auto: return "Detectar automaticamente"
        case .gameShark: return "GameShark / Action Replay v1-v2"
        case .actionReplay: return "Action Replay MAX (v3)"
        case .codeBreaker: return "CodeBreaker"
        case .raw: return "Endereço:Valor (VBA)"
        }
    }
}

struct CheatItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var code: String          // one or more lines
    var type: CheatType
    var enabled: Bool
}

/// Cheats are saved per game (not per save file) in Documents/Cheats/<game>.json.
enum CheatStore {
    static func load(for game: GameEntry) -> [CheatItem] {
        guard let data = try? Data(contentsOf: game.cheatsURL) else { return [] }
        return (try? JSONDecoder().decode([CheatItem].self, from: data)) ?? []
    }

    static func save(_ cheats: [CheatItem], for game: GameEntry) {
        try? FileManager.default.createDirectory(at: AppPaths.cheats, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(cheats) else { return }
        try? data.write(to: game.cheatsURL, options: .atomic)
    }
}
