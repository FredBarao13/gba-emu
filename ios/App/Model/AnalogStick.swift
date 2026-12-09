import Foundation

// Turns a thumbstick position (which turns 360°) into GBA direction buttons (which are only
// on or off). Plain math, tested on Linux (scripts/test_layout_linux.sh).

/// How the stick is converted.
enum AnalogMode: String, CaseIterable, Identifiable {
    /// Only one direction at a time, like most Game Boy games expect (Pokémon, Zelda...). The
    /// direction follows the axis the stick leans on most, and only changes when the stick
    /// clearly leans on the other one, so turning is smooth and never "stutters" on diagonals.
    case fourWay
    /// Diagonals are real diagonals (two buttons): for games where you can walk in every direction.
    case eightWay

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .fourWay: return "4 direções (fluido)"
        case .eightWay: return "8 direções (com diagonais)"
        }
    }

    var detail: String {
        switch self {
        case .fourWay: return "Para jogos em que se anda só para cima, baixo, esquerda e direita, como Pokémon."
        case .eightWay: return "Para jogos em que se anda em todas as direções, como corridas, tiro e jogos semi-3D."
        }
    }
}

struct StickDirections: OptionSet, Equatable {
    let rawValue: Int
    static let up = StickDirections(rawValue: 1)
    static let down = StickDirections(rawValue: 2)
    static let left = StickDirections(rawValue: 4)
    static let right = StickDirections(rawValue: 8)

    var isHorizontal: Bool { return contains(.left) || contains(.right) }
    var isVertical: Bool { return contains(.up) || contains(.down) }
}

struct AnalogConfig: Equatable {
    var mode: AnalogMode
    /// How far the stick must be pushed (0...1) before it counts.
    var deadzone: Double

    static let standard = AnalogConfig(mode: .fourWay, deadzone: AnalogStick.defaultDeadzone)
}

enum AnalogStick {
    static let defaultDeadzone = 0.35
    static let minDeadzone = 0.15
    static let maxDeadzone = 0.7

    /// Releasing needs less push than pressing, so a stick resting near the limit does not flicker.
    private static let releaseFactor = 0.7
    /// 4 directions: the other axis must lead by this much before the direction changes.
    private static let switchMargin = 0.2
    /// 8 directions: a second axis counts when it carries this share of the push (about 25° off
    /// the axis), and stays on until it falls under the lower value (about 19°).
    private static let diagonalOn = 0.42
    private static let diagonalOff = 0.32

    /// `x` right and `y` up are positive. `previous` is what this function returned last time.
    static func process(x: Double, y: Double, previous: StickDirections, config: AnalogConfig) -> StickDirections {
        let deadzone = min(maxDeadzone, max(minDeadzone, config.deadzone))
        let magnitude = (x * x + y * y).squareRoot()
        let threshold = previous.isEmpty ? deadzone : deadzone * releaseFactor
        guard magnitude >= threshold, magnitude > 0 else { return [] }
        let ax = abs(x)
        let ay = abs(y)

        switch config.mode {
        case .fourWay:
            let horizontal: Bool
            if previous.isHorizontal {
                horizontal = !(ay > ax * (1 + switchMargin))
            } else if previous.isVertical {
                horizontal = ax > ay * (1 + switchMargin)
            } else {
                horizontal = ax >= ay
            }
            if horizontal {
                return x >= 0 ? .right : .left
            }
            return y >= 0 ? .up : .down

        case .eightWay:
            let cx = ax / magnitude
            let cy = ay / magnitude
            let horizontalOn = cx >= (previous.isHorizontal ? diagonalOff : diagonalOn)
            let verticalOn = cy >= (previous.isVertical ? diagonalOff : diagonalOn)
            var result: StickDirections = []
            if horizontalOn { result.insert(x >= 0 ? .right : .left) }
            if verticalOn { result.insert(y >= 0 ? .up : .down) }
            if result.isEmpty {
                // Cannot really happen (one share is always at least 0.7), but never return nothing
                // while the stick is pushed.
                result.insert(ax >= ay ? (x >= 0 ? .right : .left) : (y >= 0 ? .up : .down))
            }
            return result
        }
    }
}
