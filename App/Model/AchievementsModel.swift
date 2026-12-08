import Foundation

// RetroAchievements as plain data (no C bridge, no UIKit), so it can be tested on Linux:
// the achievement list, the game summary, the pop-up queue and the texts shown to the player.

/// Result codes of the C layer (GBAB_RA_* in gbab_ra.h).
enum RAResult: Int {
    case ok = 0
    case credentials = 1
    case unknownGame = 2
    case aborted = 3
    case other = 4

    init(code: Int) {
        self = RAResult(rawValue: code) ?? .other
    }
}

enum AchievementKind: Int {
    case standard = 0
    case missable = 1
    case progression = 2
    case win = 3

    init(code: Int) {
        self = AchievementKind(rawValue: code) ?? .standard
    }

    /// A short tag for the list (nil for the common ones).
    var label: String? {
        switch self {
        case .standard: return nil
        case .missable: return "Perdível"
        case .progression: return "Progressão"
        case .win: return "Vitória"
        }
    }
}

/// The groups the C layer returns (bucket types of the achievement list).
enum AchievementGroup: Int {
    case other = 0
    case locked = 1
    case unlocked = 2
    case unsupported = 3
    case unofficial = 4

    init(code: Int) {
        self = AchievementGroup(rawValue: code) ?? .other
    }

    var title: String {
        switch self {
        case .locked: return "Para desbloquear"
        case .unlocked: return "Desbloqueadas"
        case .unsupported: return "Sem suporte nesta versão"
        case .unofficial: return "Não oficiais"
        case .other: return "Outras"
        }
    }

    /// Locked first (what is left to do), then the ones already earned.
    var order: Int {
        switch self {
        case .locked: return 0
        case .unlocked: return 1
        case .unsupported: return 2
        case .unofficial: return 3
        case .other: return 4
        }
    }
}

struct AchievementItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let detail: String
    let points: Int
    let badgeURL: URL?
    let lockedBadgeURL: URL?
    /// Progress text such as "3/10" (empty when the achievement has no counter).
    let progress: String
    /// 0...100
    let percent: Double
    /// Share of the players who unlocked it, 0...100 (0 = unknown).
    let rarity: Double
    let unlockDate: Date?
    let unlocked: Bool
    let kind: AchievementKind

    /// The picture to show: colored once earned, gray before.
    var shownBadgeURL: URL? {
        return unlocked ? badgeURL : lockedBadgeURL
    }

    var hasProgress: Bool {
        return !unlocked && !progress.isEmpty
    }

    var rarityText: String? {
        guard rarity > 0 else { return nil }
        let text = rarity >= 10 ? String(Int(rarity.rounded())) : String(format: "%.1f", rarity)
        return "\(text)% dos jogadores"
    }

    var pointsText: String {
        return RAText.points(points)
    }
}

struct AchievementSection: Identifiable, Equatable {
    let group: AchievementGroup
    let items: [AchievementItem]

    var id: Int { return group.rawValue }
    var title: String { return group.title }
    var totalPoints: Int { return items.reduce(0) { $0 + $1.points } }
}

enum AchievementSections {
    /// Groups the entries (in the order the server lists them), drops empty groups and orders
    /// the groups for display. Earned achievements come most recent first.
    static func build(_ entries: [(group: AchievementGroup, item: AchievementItem)]) -> [AchievementSection] {
        var byGroup: [AchievementGroup: [AchievementItem]] = [:]
        for entry in entries {
            byGroup[entry.group, default: []].append(entry.item)
        }
        var sections: [AchievementSection] = []
        for (group, items) in byGroup where !items.isEmpty {
            var ordered = items
            if group == .unlocked {
                ordered = items.enumerated().sorted { lhs, rhs in
                    let a = lhs.element.unlockDate ?? Date.distantPast
                    let b = rhs.element.unlockDate ?? Date.distantPast
                    if a != b { return a > b }
                    return lhs.offset < rhs.offset
                }.map { $0.element }
            }
            sections.append(AchievementSection(group: group, items: ordered))
        }
        return sections.sorted { $0.group.order < $1.group.order }
    }
}

struct GameSummary: Equatable {
    let gameId: Int
    let title: String
    let badgeURL: URL?
    let total: Int
    let unlocked: Int
    let unsupported: Int
    let pointsTotal: Int
    let pointsUnlocked: Int

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(unlocked) / Double(total)))
    }

    var isComplete: Bool {
        return total > 0 && unlocked >= total
    }

    var progressText: String {
        if total == 0 { return "Este jogo ainda não tem conquistas" }
        return "\(unlocked) de \(total) conquistas"
    }

    var pointsText: String {
        return "\(pointsUnlocked) de \(RAText.points(pointsTotal))"
    }
}

/// A pop-up over the game.
struct AchievementToast: Identifiable, Equatable {
    enum Style {
        case unlocked      // an achievement was earned
        case completed     // all the achievements of the game (or of a set)
        case info          // anything else (game loaded, offline, errors)
    }

    let id: Int
    let style: Style
    let title: String
    let subtitle: String
    let points: Int
    let badgeURL: URL?
}

/// Pop-ups wait their turn: one on screen at a time.
struct ToastQueue {
    /// More than this waiting and the oldest waiting ones are dropped.
    static let maxWaiting = 10

    private(set) var current: AchievementToast?
    private(set) var waiting: [AchievementToast] = []

    /// Returns true when the toast went straight to the screen.
    @discardableResult
    mutating func push(_ toast: AchievementToast) -> Bool {
        if current == nil {
            current = toast
            return true
        }
        waiting.append(toast)
        if waiting.count > ToastQueue.maxWaiting {
            waiting.removeFirst(waiting.count - ToastQueue.maxWaiting)
        }
        return false
    }

    /// The one on screen is done; returns the next one (now on screen), if any.
    @discardableResult
    mutating func finish() -> AchievementToast? {
        if waiting.isEmpty {
            current = nil
        } else {
            current = waiting.removeFirst()
        }
        return current
    }

    mutating func clear() {
        current = nil
        waiting.removeAll()
    }

    /// Seconds on screen: shorter when others are waiting, longer for the big moments.
    func duration(of toast: AchievementToast) -> TimeInterval {
        let base: TimeInterval
        switch toast.style {
        case .unlocked: base = 5
        case .completed: base = 6.5
        case .info: base = 3.5
        }
        return waiting.isEmpty ? base : min(base, 3)
    }
}

/// The texts the player reads.
enum RAText {
    static func points(_ value: Int) -> String {
        return value == 1 ? "1 ponto" : "\(value) pontos"
    }

    static func signInError(_ result: RAResult, message: String?, usedPassword: Bool) -> String {
        switch result {
        case .ok:
            return ""
        case .credentials:
            return usedPassword
                ? "Usuário ou senha incorretos. Confira em retroachievements.org."
                : "A sessão do RetroAchievements expirou. Entre de novo."
        case .aborted:
            return "O login foi cancelado."
        case .unknownGame, .other:
            return "Não foi possível falar com o RetroAchievements" + detail(message) + "."
        }
    }

    static func loadError(_ result: RAResult, message: String?) -> String {
        switch result {
        case .ok:
            return ""
        case .unknownGame:
            return "Este jogo não está no RetroAchievements. ROMs modificadas (hacks, traduções) costumam ter outro código e não são reconhecidas."
        case .credentials:
            return "Entre de novo na sua conta (Ajustes > Conquistas)."
        case .aborted:
            return "O carregamento das conquistas foi cancelado."
        case .other:
            return "Não foi possível carregar as conquistas" + detail(message) + "."
        }
    }

    static func serverError(_ message: String?) -> String {
        let text = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "O RetroAchievements recusou um envio." : "RetroAchievements: \(text)"
    }

    /// " (message)" when there is a message worth showing.
    private static func detail(_ message: String?) -> String {
        let text = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "" : " (\(text))"
    }
}
