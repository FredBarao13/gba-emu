import Foundation

// Bluetooth controller mapping as plain data (no GameController import, so it can be tested
// on Linux): which physical button does which GBA button or extra action.

/// A button on the physical controller, named by its position (as iOS names them): `a` is the
/// bottom face button, `b` the right one, `x` the left one, `y` the top one. A Switch-style pad
/// prints different letters, but the position is the same.
enum PhysicalButton: String, Codable, CaseIterable, Identifiable {
    case a, b, x, y
    case l1, r1, l2, r2
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case stickUp, stickDown, stickLeft, stickRight
    case start, select, home
    case l3, r3

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .a: return "Botão de baixo"
        case .b: return "Botão da direita"
        case .x: return "Botão da esquerda"
        case .y: return "Botão de cima"
        case .l1: return "L1 (ombro esquerdo)"
        case .r1: return "R1 (ombro direito)"
        case .l2: return "L2 (gatilho esquerdo)"
        case .r2: return "R2 (gatilho direito)"
        case .dpadUp: return "Direcional ↑"
        case .dpadDown: return "Direcional ↓"
        case .dpadLeft: return "Direcional ←"
        case .dpadRight: return "Direcional →"
        case .stickUp: return "Analógico ↑"
        case .stickDown: return "Analógico ↓"
        case .stickLeft: return "Analógico ←"
        case .stickRight: return "Analógico →"
        case .start: return "Start / Menu do controle (+)"
        case .select: return "Select / Opções do controle (−)"
        case .home: return "Home"
        case .l3: return "Clique do analógico esquerdo"
        case .r3: return "Clique do analógico direito"
        }
    }
}

/// What a physical button can do in the game.
enum ControllerAction: String, Codable, CaseIterable, Identifiable {
    case a, b, l, r, start, select
    case up, down, left, right
    case turboA, turboB
    case fastForward, quickSave, quickLoad, softReset, menu

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .l: return "L"
        case .r: return "R"
        case .start: return "Start"
        case .select: return "Select"
        case .up: return "Direcional ↑"
        case .down: return "Direcional ↓"
        case .left: return "Direcional ←"
        case .right: return "Direcional →"
        case .turboA: return "Turbo A"
        case .turboB: return "Turbo B"
        case .fastForward: return "Avanço rápido"
        case .quickSave: return "Salvar rápido"
        case .quickLoad: return "Carregar rápido"
        case .softReset: return "Soft reset"
        case .menu: return "Menu do jogo"
        }
    }

    /// The GBA key this action presses (nil for the extras).
    var gbaKey: UInt32? {
        switch self {
        case .a: return Key.a
        case .b: return Key.b
        case .l: return Key.l
        case .r: return Key.r
        case .start: return Key.start
        case .select: return Key.select
        case .up: return Key.up
        case .down: return Key.down
        case .left: return Key.left
        case .right: return Key.right
        default: return nil
        }
    }

    /// Turbo actions keep pressing and releasing this key while held.
    var turboKey: UInt32? {
        switch self {
        case .turboA: return Key.a
        case .turboB: return Key.b
        default: return nil
        }
    }

    /// Actions that do something once when the button goes down (instead of while held).
    var isOneShot: Bool {
        switch self {
        case .quickSave, .quickLoad, .softReset, .menu: return true
        default: return false
        }
    }
}

/// The full table. A physical button does at most one thing; an action may have several buttons.
struct ControllerMapping: Codable, Equatable {
    private(set) var table: [PhysicalButton: ControllerAction]

    init(table: [PhysicalButton: ControllerAction]) {
        self.table = table
    }

    /// The mapping used until the player changes it: the right button is A, the bottom one B,
    /// shoulders are L and R, the top button toggles fast forward, Home opens the menu.
    static let standard = ControllerMapping(table: [
        .b: .a,
        .a: .b,
        .l1: .l,
        .r1: .r,
        .start: .start,
        .select: .select,
        .x: .select,
        .y: .fastForward,
        .r2: .fastForward,
        .dpadUp: .up,
        .dpadDown: .down,
        .dpadLeft: .left,
        .dpadRight: .right,
        .stickUp: .up,
        .stickDown: .down,
        .stickLeft: .left,
        .stickRight: .right,
        .home: .menu
    ])

    func action(for button: PhysicalButton) -> ControllerAction? {
        return table[button]
    }

    /// Buttons that currently do `action`, in a stable order.
    func buttons(for action: ControllerAction) -> [PhysicalButton] {
        return PhysicalButton.allCases.filter { table[$0] == action }
    }

    /// Makes `button` do `action` (nil = nothing). Other buttons keep what they do.
    mutating func assign(_ button: PhysicalButton, to action: ControllerAction?) {
        if let action = action {
            table[button] = action
        } else {
            table[button] = nil
        }
    }

    /// "Learn" result: `button` becomes the only button for `action`, and whatever `button`
    /// did before is gone (a button never does two things).
    mutating func learn(_ button: PhysicalButton, for action: ControllerAction) {
        for other in buttons(for: action) {
            table[other] = nil
        }
        table[button] = action
    }

    mutating func clear(_ action: ControllerAction) {
        for other in buttons(for: action) {
            table[other] = nil
        }
    }

    /// What a set of held buttons asks for.
    struct Result: Equatable {
        var keys: UInt32 = 0
        var turbo: UInt32 = 0
        var actions: Set<ControllerAction> = []
    }

    func resolve(_ held: Set<PhysicalButton>) -> Result {
        var result = Result()
        for button in held {
            guard let action = table[button] else { continue }
            result.actions.insert(action)
            if let key = action.gbaKey {
                result.keys |= key
            }
            if let key = action.turboKey {
                result.turbo |= key
            }
        }
        return result
    }

    // MARK: Saving (a plain list, so the file does not depend on dictionary key encoding)

    private struct Entry: Codable {
        var button: String
        var action: String
    }

    private enum CodingKeys: String, CodingKey {
        case entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let entries = try container.decode([Entry].self, forKey: .entries)
        var table: [PhysicalButton: ControllerAction] = [:]
        for entry in entries {
            // Unknown names (from a newer version) are skipped instead of failing everything.
            if let button = PhysicalButton(rawValue: entry.button), let action = ControllerAction(rawValue: entry.action) {
                table[button] = action
            }
        }
        self.table = table
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let entries = PhysicalButton.allCases.compactMap { button -> Entry? in
            guard let action = table[button] else { return nil }
            return Entry(button: button.rawValue, action: action.rawValue)
        }
        try container.encode(entries, forKey: .entries)
    }

    static func decode(_ data: Data?) -> ControllerMapping {
        guard let data = data, let mapping = try? JSONDecoder().decode(ControllerMapping.self, from: data) else {
            return .standard
        }
        return mapping
    }

    func encoded() -> Data? {
        return try? JSONEncoder().encode(self)
    }
}
