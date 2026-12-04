import Foundation

// The on-screen buttons as data: which buttons exist, where they are and how big each one is.
// Everything here is plain Swift (no UIKit) so it can be tested on Linux. The drawing and the
// touch handling live in ControlsView.swift, the editor in LayoutEditorView.swift.

// MARK: - Kinds of buttons

/// How a button is drawn and how big it is by default.
enum ControlShapeKind {
    case dpad       // cross inside a circle
    case face       // round (A, B)
    case turbo      // round, a bit smaller than A / B
    case shoulder   // wide rounded rectangle (L, R)
    case pill       // capsule (Start, Select and the extra buttons)
}

enum ControlKind: String, Codable, CaseIterable, Identifiable {
    // The GBA's own buttons
    case dpad, a, b, l, r, start, select
    // Extra buttons
    case turboA, turboB
    case fastForward, quickSave, quickLoad, softReset, menu, playerSwitch

    var id: String { return rawValue }

    /// Name shown in the editor.
    var title: String {
        switch self {
        case .dpad: return "Direcional"
        case .a: return "Botão A"
        case .b: return "Botão B"
        case .l: return "Botão L"
        case .r: return "Botão R"
        case .start: return "Start"
        case .select: return "Select"
        case .turboA: return "Turbo A"
        case .turboB: return "Turbo B"
        case .fastForward: return "Avanço rápido"
        case .quickSave: return "Salvar rápido"
        case .quickLoad: return "Carregar rápido"
        case .softReset: return "Soft reset"
        case .menu: return "Menu"
        case .playerSwitch: return "J1/J2 (link)"
        }
    }

    /// Short text written on the button.
    var label: String {
        switch self {
        case .dpad: return ""
        case .a: return "A"
        case .b: return "B"
        case .l: return "L"
        case .r: return "R"
        case .start: return "START"
        case .select: return "SELECT"
        case .turboA: return "A"
        case .turboB: return "B"
        case .fastForward: return "FF"
        case .quickSave: return "SALVAR"
        case .quickLoad: return "CARREGAR"
        case .softReset: return "RESET"
        case .menu: return "MENU"
        case .playerSwitch: return "J1"
        }
    }

    var shapeKind: ControlShapeKind {
        switch self {
        case .dpad: return .dpad
        case .a, .b: return .face
        case .turboA, .turboB: return .turbo
        case .l, .r: return .shoulder
        case .start, .select, .fastForward, .quickSave, .quickLoad, .softReset, .menu, .playerSwitch: return .pill
        }
    }

    /// The GBA key this button presses (nil for the extras).
    var gbaKey: UInt32? {
        switch self {
        case .a: return Key.a
        case .b: return Key.b
        case .l: return Key.l
        case .r: return Key.r
        case .start: return Key.start
        case .select: return Key.select
        default: return nil
        }
    }

    /// Buttons that do something once when tapped (the finger must start and end on them).
    var isTapAction: Bool {
        switch self {
        case .quickSave, .quickLoad, .softReset, .menu, .playerSwitch: return true
        default: return false
        }
    }

    var isTurbo: Bool { return self == .turboA || self == .turboB }

    /// The key a turbo button keeps pressing and releasing.
    var turboKey: UInt32 {
        switch self {
        case .turboA: return Key.a
        case .turboB: return Key.b
        default: return 0
        }
    }

    /// Short explanation shown in the editor.
    var explanation: String {
        switch self {
        case .turboA: return "Segure para apertar A várias vezes por segundo."
        case .turboB: return "Segure para apertar B várias vezes por segundo."
        case .fastForward: return "Mesmo comportamento do botão do topo (ligar/desligar ou segurar, conforme os Ajustes)."
        case .quickSave: return "Salva o estado do jogo no slot definido em Ajustes."
        case .quickLoad: return "Carrega o estado salvo (pede confirmação, a menos que você desligue em Ajustes)."
        case .softReset: return "Reinicia o jogo (pede confirmação, a menos que você desligue em Ajustes)."
        case .menu: return "Abre o menu do jogo."
        case .playerSwitch: return "Só aparece durante o link com você mesmo: alterna entre o jogo 1 e o jogo 2. Sem este botão, a barra do topo (que tem um igual) aparece durante o link."
        default: return ""
        }
    }
}

// MARK: - One button of a layout

struct ControlItem: Codable, Equatable, Identifiable {
    static let minScale = 0.5
    static let maxScale = 2.0

    var kind: ControlKind
    /// Center of the button as a fraction (0...1) of the control area.
    var x: Double
    var y: Double
    /// Size of this button alone (1 = default). The global size in Settings multiplies it.
    var scale: Double

    var id: ControlKind { return kind }

    init(_ kind: ControlKind, x: Double, y: Double, scale: Double = 1) {
        self.kind = kind
        self.x = x
        self.y = y
        self.scale = scale
    }

    private enum CodingKeys: String, CodingKey {
        case kind, x, y, scale
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(ControlKind.self, forKey: .kind)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(scale, forKey: .scale)
    }

    /// Drops what cannot be used (non-numbers, repeated buttons) and pulls the rest into range.
    static func sanitize(_ items: [ControlItem]) -> [ControlItem] {
        var seen = Set<ControlKind>()
        var result: [ControlItem] = []
        for var item in items {
            guard item.x.isFinite, item.y.isFinite else { continue }
            guard !seen.contains(item.kind) else { continue }
            seen.insert(item.kind)
            item.x = min(max(item.x, 0), 1)
            item.y = min(max(item.y, 0), 1)
            item.scale = item.scale.isFinite ? min(max(item.scale, minScale), maxScale) : 1
            result.append(item)
        }
        return result
    }
}

// MARK: - A named layout (portrait and landscape together)

struct LayoutPreset: Codable, Identifiable, Equatable {
    /// The original layout that always exists and cannot be deleted or changed.
    static let builtInID = UUID(uuidString: "00000000-0000-0000-0000-00000000B001")!
    static let builtInName = "Original"

    var id: UUID
    var name: String
    /// The bar with Menu / fast forward above the picture. It can only be hidden while the layout
    /// has its own Menu button, so the menu is always reachable.
    var showTopBar: Bool
    var portrait: [ControlItem]
    var landscape: [ControlItem]

    var isBuiltIn: Bool { return id == LayoutPreset.builtInID }

    init(id: UUID = UUID(), name: String, showTopBar: Bool = true, portrait: [ControlItem], landscape: [ControlItem]) {
        self.id = id
        self.name = name
        self.showTopBar = showTopBar
        self.portrait = portrait
        self.landscape = landscape
    }

    static var builtIn: LayoutPreset {
        return LayoutPreset(id: builtInID, name: builtInName, showTopBar: true,
                            portrait: ControlsDefaults.portrait, landscape: ControlsDefaults.landscape)
    }

    func items(landscape isLandscape: Bool) -> [ControlItem] {
        return isLandscape ? landscape : portrait
    }

    mutating func setItems(_ items: [ControlItem], landscape isLandscape: Bool) {
        if isLandscape { landscape = items } else { portrait = items }
    }

    /// True when the top bar is on screen. A layout that hides the bar but has no Menu button
    /// would lock the player out of the menu, so the bar is shown anyway.
    func topBarVisible(landscape isLandscape: Bool) -> Bool {
        if showTopBar { return true }
        return !items(landscape: isLandscape).contains { $0.kind == .menu }
    }

    /// A copy that is always safe to use, whatever was in the file.
    func sanitized() -> LayoutPreset {
        var copy = self
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.name = trimmed.isEmpty ? "Layout" : String(trimmed.prefix(60))
        copy.portrait = ControlItem.sanitize(portrait)
        copy.landscape = ControlItem.sanitize(landscape)
        if !copy.showTopBar {
            if !copy.portrait.contains(where: { $0.kind == .menu }) {
                copy.portrait.append(ControlsDefaults.fallbackMenu(landscape: false))
            }
            if !copy.landscape.contains(where: { $0.kind == .menu }) {
                copy.landscape.append(ControlsDefaults.fallbackMenu(landscape: true))
            }
        }
        return copy
    }

    // The file is read leniently: a button that this version does not know (from a newer
    // version of the app) is skipped instead of making the whole layout unreadable.

    private enum CodingKeys: String, CodingKey {
        case id, name, showTopBar, portrait, landscape
    }

    private struct LossyItem: Decodable {
        let value: ControlItem?
        init(from decoder: Decoder) throws {
            value = try? ControlItem(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Layout"
        showTopBar = try c.decodeIfPresent(Bool.self, forKey: .showTopBar) ?? true
        let p = try c.decodeIfPresent([LossyItem].self, forKey: .portrait) ?? []
        let l = try c.decodeIfPresent([LossyItem].self, forKey: .landscape) ?? []
        portrait = p.compactMap { $0.value }
        landscape = l.compactMap { $0.value }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(showTopBar, forKey: .showTopBar)
        try c.encode(portrait, forKey: .portrait)
        try c.encode(landscape, forKey: .landscape)
    }
}

// MARK: - The original layout

enum ControlsDefaults {
    // Positions are fractions of the control area: under the picture in portrait, the whole
    // screen in landscape. They reproduce the layout the app has always had.

    static let portrait: [ControlItem] = [
        ControlItem(.dpad, x: 0.27, y: 0.47),
        ControlItem(.a, x: 0.85, y: 0.41),
        ControlItem(.b, x: 0.70, y: 0.52),
        ControlItem(.l, x: 0.19, y: 0.07),
        ControlItem(.r, x: 0.81, y: 0.07),
        ControlItem(.select, x: 0.375, y: 0.88),
        ControlItem(.start, x: 0.625, y: 0.88),
    ]

    static let landscape: [ControlItem] = [
        ControlItem(.dpad, x: 0.16, y: 0.60),
        ControlItem(.a, x: 0.868, y: 0.50),
        ControlItem(.b, x: 0.778, y: 0.65),
        ControlItem(.l, x: 0.150, y: 0.095),
        ControlItem(.r, x: 0.850, y: 0.095),
        ControlItem(.select, x: 0.14, y: 0.90),
        ControlItem(.start, x: 0.86, y: 0.90),
    ]

    /// Where a Menu button goes when a layout without one hides the top bar. The editor picks a
    /// free spot; this is only the safety net for files edited by hand.
    static func fallbackMenu(landscape: Bool) -> ControlItem {
        return ControlItem(.menu, x: 0.5, y: landscape ? 0.08 : 0.07)
    }
}

// MARK: - Geometry

struct ControlsInsets: Equatable {
    var top: CGFloat = 0
    var left: CGFloat = 0
    var bottom: CGFloat = 0
    var right: CGFloat = 0
}

/// What the buttons are laid out in: the size of the control area, the notch, the orientation
/// and the global size from Settings.
struct ControlsEnvironment: Equatable {
    var size: CGSize
    var insets: ControlsInsets = ControlsInsets()
    var landscape: Bool
    var globalScale: CGFloat = 1
}

enum ControlShape: Equatable {
    case circle(center: CGPoint, radius: CGFloat)
    case rect(CGRect, corner: CGFloat)

    var center: CGPoint {
        switch self {
        case .circle(let center, _): return center
        case .rect(let rect, _): return CGPoint(x: rect.midX, y: rect.midY)
        }
    }

    var bounds: CGRect {
        switch self {
        case .circle(let center, let radius):
            return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case .rect(let rect, _):
            return rect
        }
    }
}

enum ControlsGeometry {
    /// Clear space kept between two buttons in the editor.
    static let editorGap: CGFloat = 4

    struct Metrics {
        var faceRadius: CGFloat
        var dpadRadius: CGFloat
        var shoulder: CGSize
        var pill: CGSize
    }

    /// Default sizes (button scale 1, global size 1). Same numbers the app always used.
    static func metrics(_ env: ControlsEnvironment) -> Metrics {
        let w = env.size.width
        let h = env.size.height
        if env.landscape {
            return Metrics(faceRadius: h * 0.10,
                           dpadRadius: h * 0.20,
                           shoulder: CGSize(width: w * 0.15, height: max(44, h * 0.13)),
                           pill: CGSize(width: w * 0.11, height: max(34, h * 0.09)))
        }
        let base = min(w, h * 0.95)
        return Metrics(faceRadius: base * 0.085,
                       dpadRadius: base * 0.185,
                       shoulder: CGSize(width: w * 0.30, height: max(40, h * 0.10)),
                       pill: CGSize(width: w * 0.22, height: max(34, h * 0.075)))
    }

    /// The part of the area where buttons may be: away from the notch and the edges.
    static func visibleRect(_ env: ControlsEnvironment) -> CGRect {
        let margin: CGFloat = 4
        let top = margin
        var left = margin, right = margin, bottom = margin
        if env.landscape {
            left = max(env.insets.left, 12)
            right = max(env.insets.right, 12)
        } else {
            left = max(env.insets.left, margin)
            right = max(env.insets.right, margin)
            bottom = max(env.insets.bottom, margin)
        }
        let width = max(0, env.size.width - left - right)
        let height = max(0, env.size.height - top - bottom)
        return CGRect(x: left, y: top, width: width, height: height)
    }

    /// The shape of a button centered at `center`, without any clamping.
    static func makeShape(_ kind: ControlKind, center: CGPoint, scale: CGFloat, env: ControlsEnvironment) -> ControlShape {
        let m = metrics(env)
        let global = min(2, max(0.5, env.globalScale))
        let k = max(0.1, scale) * global
        switch kind.shapeKind {
        case .dpad:
            return .circle(center: center, radius: m.dpadRadius * k)
        case .face:
            return .circle(center: center, radius: m.faceRadius * k)
        case .turbo:
            return .circle(center: center, radius: m.faceRadius * 0.85 * k)
        case .shoulder:
            let size = CGSize(width: max(40, m.shoulder.width * k), height: max(30, m.shoulder.height * k))
            return .rect(rect(center: center, size: size), corner: 14)
        case .pill:
            let size = CGSize(width: max(44, m.pill.width * k), height: max(30, m.pill.height * k))
            return .rect(rect(center: center, size: size), corner: size.height / 2)
        }
    }

    private static func rect(center: CGPoint, size: CGSize) -> CGRect {
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    /// Moves a center so the whole button stays inside the visible area.
    static func clampCenter(_ kind: ControlKind, center: CGPoint, scale: CGFloat, env: ControlsEnvironment) -> CGPoint {
        let visible = visibleRect(env)
        let box = makeShape(kind, center: .zero, scale: scale, env: env).bounds
        let halfW = box.width / 2
        let halfH = box.height / 2
        let loX = visible.minX + halfW, hiX = visible.maxX - halfW
        let loY = visible.minY + halfH, hiY = visible.maxY - halfH
        let x = loX <= hiX ? min(max(center.x, loX), hiX) : visible.midX
        let y = loY <= hiY ? min(max(center.y, loY), hiY) : visible.midY
        return CGPoint(x: x, y: y)
    }

    /// Where a button really is on screen (position from the layout, pulled inside the area).
    static func shape(of item: ControlItem, env: ControlsEnvironment) -> ControlShape {
        let raw = CGPoint(x: CGFloat(item.x) * env.size.width, y: CGFloat(item.y) * env.size.height)
        let scale = CGFloat(item.scale)
        let center = clampCenter(item.kind, center: raw, scale: scale, env: env)
        return makeShape(item.kind, center: center, scale: scale, env: env)
    }

    static func shapes(of items: [ControlItem], env: ControlsEnvironment) -> [(kind: ControlKind, shape: ControlShape)] {
        return items.map { (kind: $0.kind, shape: shape(of: $0, env: env)) }
    }

    static func distance(from p: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// True when the two buttons touch or come closer than `gap`.
    static func overlaps(_ a: ControlShape, _ b: ControlShape, gap: CGFloat) -> Bool {
        switch (a, b) {
        case let (.circle(c1, r1), .circle(c2, r2)):
            return hypot(c1.x - c2.x, c1.y - c2.y) < r1 + r2 + gap
        case let (.rect(r1, _), .rect(r2, _)):
            return r1.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(r2.insetBy(dx: -gap / 2, dy: -gap / 2))
        case let (.circle(c, r), .rect(rect, _)):
            return distance(from: c, to: rect) < r + gap
        case let (.rect(rect, _), .circle(c, r)):
            return distance(from: c, to: rect) < r + gap
        }
    }
}

// MARK: - Editing

/// The operations of the layout editor. Each one returns the new list of buttons; when a change
/// is not allowed (it would leave the screen or overlap another button) the list comes back
/// unchanged, so the editor can never produce a broken layout.
enum ControlsEditing {

    /// True when a button of this kind, centered at `center`, fits inside the area without
    /// touching any of the other buttons.
    ///
    /// `previousCenter` is only given when an existing button is being dragged. If it already
    /// touched a neighbour before the drag (for example after the global size was raised), it may
    /// move as long as it does not get closer to that neighbour, so it can always be dragged out.
    static func canPlace(_ kind: ControlKind, center: CGPoint, scale: Double,
                         among items: [ControlItem], env: ControlsEnvironment,
                         previousCenter: CGPoint? = nil) -> Bool {
        let s = CGFloat(scale)
        let clamped = ControlsGeometry.clampCenter(kind, center: center, scale: s, env: env)
        // It must fit where it is, not only after being pushed into the area.
        if hypot(clamped.x - center.x, clamped.y - center.y) > 0.5 { return false }
        let candidate = ControlsGeometry.makeShape(kind, center: clamped, scale: s, env: env)
        let visible = ControlsGeometry.visibleRect(env).insetBy(dx: -0.5, dy: -0.5)
        guard visible.contains(candidate.bounds) else { return false }
        for other in items where other.kind != kind {
            let shape = ControlsGeometry.shape(of: other, env: env)
            guard ControlsGeometry.overlaps(candidate, shape, gap: ControlsGeometry.editorGap) else { continue }
            if let previous = previousCenter {
                let before = ControlsGeometry.makeShape(kind, center: previous, scale: s, env: env)
                let wasTouching = ControlsGeometry.overlaps(before, shape, gap: ControlsGeometry.editorGap)
                let oldDistance = hypot(previous.x - shape.center.x, previous.y - shape.center.y)
                let newDistance = hypot(clamped.x - shape.center.x, clamped.y - shape.center.y)
                if wasTouching && newDistance >= oldDistance - 0.01 { continue }
            }
            return false
        }
        return true
    }

    private static func currentCenter(of kind: ControlKind, in items: [ControlItem], env: ControlsEnvironment) -> CGPoint? {
        guard let item = items.first(where: { $0.kind == kind }) else { return nil }
        return ControlsGeometry.shape(of: item, env: env).center
    }

    private static func replacing(_ kind: ControlKind, center: CGPoint, scale: Double?,
                                  in items: [ControlItem], env: ControlsEnvironment) -> [ControlItem] {
        guard env.size.width > 0, env.size.height > 0 else { return items }
        return items.map { item in
            guard item.kind == kind else { return item }
            var changed = item
            changed.x = Double(center.x / env.size.width)
            changed.y = Double(center.y / env.size.height)
            if let scale = scale { changed.scale = scale }
            return changed
        }
    }

    /// Drags a button toward `target`. Near the edge of the area or next to another button it
    /// slides along instead of stopping, and it never jumps over a gap it cannot fit in.
    static func moved(_ kind: ControlKind, to target: CGPoint,
                      in items: [ControlItem], env: ControlsEnvironment) -> [ControlItem] {
        guard let item = items.first(where: { $0.kind == kind }),
              let current = currentCenter(of: kind, in: items, env: env) else { return items }
        let scale = CGFloat(item.scale)
        let wanted = ControlsGeometry.clampCenter(kind, center: target, scale: scale, env: env)
        let attempts = [wanted,
                        CGPoint(x: wanted.x, y: current.y),
                        CGPoint(x: current.x, y: wanted.y)]
        for attempt in attempts {
            if canPlace(kind, center: attempt, scale: item.scale, among: items, env: env, previousCenter: current) {
                return replacing(kind, center: attempt, scale: nil, in: items, env: env)
            }
        }
        return items
    }

    /// Changes the size of one button. Growing stops at the biggest size that still fits.
    static func rescaled(_ kind: ControlKind, to requested: Double,
                         in items: [ControlItem], env: ControlsEnvironment) -> [ControlItem] {
        guard let item = items.first(where: { $0.kind == kind }),
              let current = currentCenter(of: kind, in: items, env: env) else { return items }
        let target = min(max(requested.isFinite ? requested : 1, ControlItem.minScale), ControlItem.maxScale)
        if target <= item.scale {
            // Shrinking can only free space.
            let center = ControlsGeometry.clampCenter(kind, center: current, scale: CGFloat(target), env: env)
            return replacing(kind, center: center, scale: target, in: items, env: env)
        }
        // Growing: the button may be pushed inwards at the edge, but not into another button.
        func fits(_ scale: Double) -> CGPoint? {
            let center = ControlsGeometry.clampCenter(kind, center: current, scale: CGFloat(scale), env: env)
            return canPlace(kind, center: center, scale: scale, among: items, env: env) ? center : nil
        }
        if let center = fits(target) {
            return replacing(kind, center: center, scale: target, in: items, env: env)
        }
        // The button as it is now may already be squeezed (for example after the global size
        // was raised); then it simply stays as it is.
        guard fits(item.scale) != nil else { return items }
        var low = item.scale
        var high = target
        for _ in 0..<14 {
            let mid = (low + high) / 2
            if fits(mid) != nil { low = mid } else { high = mid }
        }
        guard let center = fits(low) else { return items }
        return replacing(kind, center: center, scale: low, in: items, env: env)
    }

    static func removing(_ kind: ControlKind, from items: [ControlItem]) -> [ControlItem] {
        return items.filter { $0.kind != kind }
    }

    /// Where a new button of this kind would like to go (fractions of the area).
    private static func anchor(for kind: ControlKind, in items: [ControlItem], env: ControlsEnvironment) -> CGPoint {
        func fraction(of other: ControlKind) -> CGPoint? {
            guard let item = items.first(where: { $0.kind == other }) else { return nil }
            return CGPoint(x: item.x, y: item.y)
        }
        let f: CGPoint
        switch kind {
        case .menu, .fastForward, .playerSwitch:
            f = CGPoint(x: 0.5, y: env.landscape ? 0.08 : 0.07)
        case .quickSave:
            f = CGPoint(x: 0.5, y: 0.75)
        case .quickLoad:
            f = CGPoint(x: 0.5, y: 0.65)
        case .softReset:
            f = CGPoint(x: 0.5, y: 0.82)
        case .turboA:
            let a = fraction(of: .a) ?? CGPoint(x: 0.85, y: 0.5)
            f = CGPoint(x: a.x, y: a.y - 0.2)
        case .turboB:
            let b = fraction(of: .b) ?? CGPoint(x: 0.7, y: 0.5)
            f = CGPoint(x: b.x, y: b.y + 0.2)
        default:
            f = CGPoint(x: 0.5, y: 0.5)
        }
        return CGPoint(x: f.x * env.size.width, y: f.y * env.size.height)
    }

    /// Adds a button in the free spot closest to where it usually goes. nil when there is no room
    /// (remove or shrink another button first) or the button is already there.
    static func adding(_ kind: ControlKind, to items: [ControlItem], env: ControlsEnvironment) -> [ControlItem]? {
        guard !items.contains(where: { $0.kind == kind }) else { return nil }
        guard env.size.width > 0, env.size.height > 0 else { return nil }
        let wanted = anchor(for: kind, in: items, env: env)
        var best: CGPoint?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        let step: CGFloat = 0.02
        var fy: CGFloat = 0.02
        while fy <= 0.98 {
            var fx: CGFloat = 0.02
            while fx <= 0.98 {
                let point = CGPoint(x: fx * env.size.width, y: fy * env.size.height)
                let d = hypot(point.x - wanted.x, point.y - wanted.y)
                if d < bestDistance, canPlace(kind, center: point, scale: 1, among: items, env: env) {
                    best = point
                    bestDistance = d
                }
                fx += step
            }
            fy += step
        }
        guard let spot = best else { return nil }
        var result = items
        result.append(ControlItem(kind, x: Double(spot.x / env.size.width), y: Double(spot.y / env.size.height)))
        return result
    }

    /// The kinds that can still be added to this list.
    static func missingKinds(in items: [ControlItem]) -> [ControlKind] {
        let present = Set(items.map { $0.kind })
        return ControlKind.allCases.filter { !present.contains($0) }
    }
}
