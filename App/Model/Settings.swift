import Foundation
import Combine

/// Key bits, identical to the GBAB_KEY_* constants of the C bridge.
enum Key {
    static let a: UInt32 = 1 << 0
    static let b: UInt32 = 1 << 1
    static let select: UInt32 = 1 << 2
    static let start: UInt32 = 1 << 3
    static let right: UInt32 = 1 << 4
    static let left: UInt32 = 1 << 5
    static let up: UInt32 = 1 << 6
    static let down: UInt32 = 1 << 7
    static let r: UInt32 = 1 << 8
    static let l: UInt32 = 1 << 9
}

enum SoftResetCombo: String, CaseIterable, Identifiable {
    case abStartSelect
    case lrStartSelect
    case startSelect
    case off

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .abStartSelect: return "A + B + Start + Select (como no console)"
        case .lrStartSelect: return "L + R + Start + Select"
        case .startSelect: return "Start + Select"
        case .off: return "Desligado"
        }
    }

    var mask: UInt32 {
        switch self {
        case .abStartSelect: return Key.a | Key.b | Key.start | Key.select
        case .lrStartSelect: return Key.l | Key.r | Key.start | Key.select
        case .startSelect: return Key.start | Key.select
        case .off: return 0
        }
    }
}

/// How the game screen is rotated. Only applies inside a game; the rest of the app always follows the device.
enum OrientationMode: String, CaseIterable, Identifiable {
    case auto
    case portrait
    case landscape

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .auto: return "Automática (segue o aparelho)"
        case .portrait: return "Sempre em retrato"
        case .landscape: return "Sempre em paisagem"
        }
    }
}

enum FastForwardMode: String, CaseIterable, Identifiable {
    case toggle
    case hold

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .toggle: return "Tocar para ligar/desligar"
        case .hold: return "Segurar para acelerar"
        }
    }
}

/// User preferences, stored in UserDefaults.
final class SettingsStore: ObservableObject {
    private let defaults = UserDefaults.standard

    // Fast forward
    @Published var ffSpeed: Double { didSet { defaults.set(ffSpeed, forKey: "ffSpeed") } }
    @Published var ffUnlimited: Bool { didSet { defaults.set(ffUnlimited, forKey: "ffUnlimited") } }
    @Published var ffMode: FastForwardMode { didSet { defaults.set(ffMode.rawValue, forKey: "ffMode") } }
    @Published var muteWhileFF: Bool { didSet { defaults.set(muteWhileFF, forKey: "muteWhileFF") } }

    // Soft reset
    @Published var softResetCombo: SoftResetCombo { didSet { defaults.set(softResetCombo.rawValue, forKey: "softResetCombo") } }
    @Published var softResetHold: Double { didSet { defaults.set(softResetHold, forKey: "softResetHold") } }
    /// When on, the combination resets the game the moment it is pressed, without holding it.
    @Published var softResetInstant: Bool { didSet { defaults.set(softResetInstant, forKey: "softResetInstant") } }

    // Screen and controls
    @Published var smoothScreen: Bool { didSet { defaults.set(smoothScreen, forKey: "smoothScreen") } }
    @Published var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }
    @Published var controlsOpacity: Double { didSet { defaults.set(controlsOpacity, forKey: "controlsOpacity") } }
    @Published var controlsScale: Double { didSet { defaults.set(controlsScale, forKey: "controlsScale") } }
    @Published var orientationMode: OrientationMode { didSet { defaults.set(orientationMode.rawValue, forKey: "orientationMode") } }
    /// Landscape only: the picture fills (almost) the whole screen, with the buttons drawn over it.
    @Published var landscapeFullscreen: Bool { didSet { defaults.set(landscapeFullscreen, forKey: "landscapeFullscreen") } }
    /// 0 = original 3:2 proportion, 1 = stretched to the full width of the screen.
    @Published var landscapeStretch: Double { didSet { defaults.set(landscapeStretch, forKey: "landscapeStretch") } }

    // Quick save / quick load (the on-screen buttons)
    @Published var quickSaveRotating: Bool { didSet { defaults.set(quickSaveRotating, forKey: "quickSaveRotating") } }
    @Published var quickSaveSlot: Int { didSet { defaults.set(quickSaveSlot, forKey: "quickSaveSlot") } }
    /// Rotating quick save uses slots 1...quickRotationSlots.
    @Published var quickRotationSlots: Int { didSet { defaults.set(quickRotationSlots, forKey: "quickRotationSlots") } }
    @Published var quickLoadMostRecent: Bool { didSet { defaults.set(quickLoadMostRecent, forKey: "quickLoadMostRecent") } }
    @Published var quickLoadSlot: Int { didSet { defaults.set(quickLoadSlot, forKey: "quickLoadSlot") } }
    @Published var quickLoadConfirm: Bool { didSet { defaults.set(quickLoadConfirm, forKey: "quickLoadConfirm") } }
    /// Ask before the on-screen Soft reset button restarts the game.
    @Published var softResetButtonConfirm: Bool { didSet { defaults.set(softResetButtonConfirm, forKey: "softResetButtonConfirm") } }

    // Behaviour
    @Published var autoResume: Bool { didSet { defaults.set(autoResume, forKey: "autoResume") } }
    @Published var respectSilentSwitch: Bool { didSet { defaults.set(respectSilentSwitch, forKey: "respectSilentSwitch") } }
    @Published var swapControllerAB: Bool { didSet { defaults.set(swapControllerAB, forKey: "swapControllerAB") } }
    /// Hide the on-screen buttons while a usable controller is connected.
    @Published var hideTouchWhenController: Bool { didSet { defaults.set(hideTouchWhenController, forKey: "hideTouchWhenController") } }
    /// RetroAchievements tracking while playing (off until the player asks for it).
    @Published var achievementsEnabled: Bool { didSet { defaults.set(achievementsEnabled, forKey: "achievementsEnabled") } }

    // Home screen
    @Published var librarySortKey: LibrarySortKey { didSet { defaults.set(librarySortKey.rawValue, forKey: "librarySortKey") } }
    /// The arrow next to the sort key: reverses its natural order.
    @Published var librarySortReversed: Bool { didSet { defaults.set(librarySortReversed, forKey: "librarySortReversed") } }
    @Published var libraryFavoritesFirst: Bool { didSet { defaults.set(libraryFavoritesFirst, forKey: "libraryFavoritesFirst") } }
    @Published var libraryFavoritesOnly: Bool { didSet { defaults.set(libraryFavoritesOnly, forKey: "libraryFavoritesOnly") } }
    /// Games marked with a star, by ROM file name without extension (so it survives a re-import).
    @Published private(set) var favoriteGames: Set<String> { didSet { defaults.set(Array(favoriteGames).sorted(), forKey: "favoriteGames") } }

    // Analog stick
    @Published var analogMode: AnalogMode { didSet { defaults.set(analogMode.rawValue, forKey: "analogMode") } }
    @Published var analogDeadzone: Double { didSet { defaults.set(analogDeadzone, forKey: "analogDeadzone") } }
    /// A different mode for one game, by ROM file name without extension.
    @Published private(set) var analogGameModes: [String: AnalogMode] {
        didSet { defaults.set(analogGameModes.mapValues { $0.rawValue }, forKey: "analogGameModes") }
    }

    /// The mode a game uses: its own if set, else the general one.
    func analogMode(forGame stem: String) -> AnalogMode {
        return analogGameModes[stem] ?? analogMode
    }

    /// nil = use the general mode.
    func setAnalogMode(_ mode: AnalogMode?, forGame stem: String) {
        if let mode = mode {
            analogGameModes[stem] = mode
        } else {
            analogGameModes[stem] = nil
        }
    }

    func analogConfig(forGame stem: String) -> AnalogConfig {
        return AnalogConfig(mode: analogMode(forGame: stem), deadzone: analogDeadzone)
    }

    func isFavorite(_ stem: String) -> Bool {
        return favoriteGames.contains(stem)
    }

    func setFavorite(_ stem: String, _ value: Bool) {
        if value {
            favoriteGames.insert(stem)
        } else {
            favoriteGames.remove(stem)
        }
    }

    static let speedPresets: [Double] = [1.5, 2, 3, 4, 6, 8, 12, 16]

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "ffSpeed": 4.0,
            "ffUnlimited": false,
            "ffMode": FastForwardMode.toggle.rawValue,
            "muteWhileFF": true,
            "softResetCombo": SoftResetCombo.abStartSelect.rawValue,
            "softResetHold": 1.0,
            "softResetInstant": false,
            "smoothScreen": true,
            "haptics": true,
            "controlsOpacity": 0.6,
            "controlsScale": 1.0,
            "orientationMode": OrientationMode.auto.rawValue,
            "landscapeFullscreen": false,
            "landscapeStretch": 0.0,
            "quickSaveRotating": false,
            "quickSaveSlot": 1,
            "quickRotationSlots": 3,
            "quickLoadMostRecent": false,
            "quickLoadSlot": 1,
            "quickLoadConfirm": true,
            "softResetButtonConfirm": true,
            "autoResume": true,
            "respectSilentSwitch": false,
            "swapControllerAB": false,
            "hideTouchWhenController": true,
            "achievementsEnabled": false,
            "librarySortKey": LibrarySortKey.lastPlayed.rawValue,
            "librarySortReversed": false,
            "analogMode": AnalogMode.fourWay.rawValue,
            "analogDeadzone": AnalogStick.defaultDeadzone,
            "libraryFavoritesFirst": true,
            "libraryFavoritesOnly": false,
        ])
        ffSpeed = min(32, max(1.1, d.double(forKey: "ffSpeed")))
        ffUnlimited = d.bool(forKey: "ffUnlimited")
        ffMode = FastForwardMode(rawValue: d.string(forKey: "ffMode") ?? "") ?? .toggle
        muteWhileFF = d.bool(forKey: "muteWhileFF")
        softResetCombo = SoftResetCombo(rawValue: d.string(forKey: "softResetCombo") ?? "") ?? .abStartSelect
        softResetHold = min(5, max(0.3, d.double(forKey: "softResetHold")))
        softResetInstant = d.bool(forKey: "softResetInstant")
        smoothScreen = d.bool(forKey: "smoothScreen")
        haptics = d.bool(forKey: "haptics")
        controlsOpacity = min(1, max(0.2, d.double(forKey: "controlsOpacity")))
        controlsScale = min(1.4, max(0.7, d.double(forKey: "controlsScale")))
        orientationMode = OrientationMode(rawValue: d.string(forKey: "orientationMode") ?? "") ?? .auto
        landscapeFullscreen = d.bool(forKey: "landscapeFullscreen")
        landscapeStretch = min(1, max(0, d.double(forKey: "landscapeStretch")))
        quickSaveRotating = d.bool(forKey: "quickSaveRotating")
        quickSaveSlot = QuickSlots.clamp(d.integer(forKey: "quickSaveSlot"))
        quickRotationSlots = min(QuickSlots.slotCount, max(2, d.integer(forKey: "quickRotationSlots")))
        quickLoadMostRecent = d.bool(forKey: "quickLoadMostRecent")
        quickLoadSlot = QuickSlots.clamp(d.integer(forKey: "quickLoadSlot"))
        quickLoadConfirm = d.bool(forKey: "quickLoadConfirm")
        softResetButtonConfirm = d.bool(forKey: "softResetButtonConfirm")
        autoResume = d.bool(forKey: "autoResume")
        respectSilentSwitch = d.bool(forKey: "respectSilentSwitch")
        swapControllerAB = d.bool(forKey: "swapControllerAB")
        hideTouchWhenController = d.bool(forKey: "hideTouchWhenController")
        achievementsEnabled = d.bool(forKey: "achievementsEnabled")
        if let key = LibrarySortKey(rawValue: d.string(forKey: "librarySortKey") ?? "") {
            librarySortKey = key
            librarySortReversed = d.bool(forKey: "librarySortReversed")
        } else if let old = LibrarySortKey.migrate(legacy: d.string(forKey: "librarySort") ?? "") {
            // The choice saved by the previous version.
            librarySortKey = old.key
            librarySortReversed = old.reversed
        } else {
            librarySortKey = .lastPlayed
            librarySortReversed = false
        }
        analogMode = AnalogMode(rawValue: d.string(forKey: "analogMode") ?? "") ?? .fourWay
        analogDeadzone = min(AnalogStick.maxDeadzone, max(AnalogStick.minDeadzone, d.double(forKey: "analogDeadzone")))
        var overrides: [String: AnalogMode] = [:]
        for (stem, raw) in (d.dictionary(forKey: "analogGameModes") as? [String: String]) ?? [:] {
            if let mode = AnalogMode(rawValue: raw) { overrides[stem] = mode }
        }
        analogGameModes = overrides
        libraryFavoritesFirst = d.bool(forKey: "libraryFavoritesFirst")
        libraryFavoritesOnly = d.bool(forKey: "libraryFavoritesOnly")
        favoriteGames = Set(d.stringArray(forKey: "favoriteGames") ?? [])
    }

    /// How long the soft-reset combination must stay down, in milliseconds (0 = reset at once).
    var softResetHoldMilliseconds: Int {
        return softResetInstant ? 0 : Int((softResetHold * 1000).rounded())
    }

    /// 0 = unlimited (what the bridge expects), otherwise the multiplier.
    var effectiveFFSpeed: Float {
        return ffUnlimited ? 0 : Float(ffSpeed)
    }

    var ffLabel: String {
        if ffUnlimited { return "máx" }
        let text = ffSpeed == ffSpeed.rounded() ? String(Int(ffSpeed)) : String(format: "%.1f", ffSpeed)
        return text + "x"
    }
}
