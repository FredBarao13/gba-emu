import SwiftUI
import UIKit

/// The on-screen controls, drawn and read from a layout (see ControlsLayout.swift).
struct ControlsView: UIViewRepresentable {
    let session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let landscape: Bool
    let items: [ControlItem]
    /// Called when a button that does something once (Menu, quick save...) is tapped.
    let onAction: (ControlKind) -> Void

    func makeUIView(context: Context) -> ControlsUIView {
        let view = ControlsUIView()
        configure(view)
        return view
    }

    func updateUIView(_ view: ControlsUIView, context: Context) {
        configure(view)
    }

    private func configure(_ view: ControlsUIView) {
        view.landscape = landscape
        view.items = items
        view.opacityLevel = CGFloat(settings.controlsOpacity)
        view.globalScale = CGFloat(settings.controlsScale)
        view.hapticsEnabled = settings.haptics
        view.ffLabel = settings.ffLabel
        view.ffActive = session.ffActive
        view.playerSwitchVisible = session.linkMode == .selfLink
        view.playerSwitchLabel = session.viewingPartner ? "J2" : "J1"
        let target = session
        view.onKeysChanged = { [weak target] keys in
            target?.setTouchKeys(keys)
        }
        view.onFastForward = { [weak target] down in
            target?.fastForwardPress(down)
        }
        view.onAction = onAction
    }
}

/// Multitouch control surface. Every finger is tracked on its own, so several buttons can be
/// held at once (A+B, D-pad + A, the four-button soft-reset chord...). A finger that slides
/// from one button to another releases the first and presses the second.
///
/// The same view is the layout editor (`editing = true`): touches then select and drag buttons
/// instead of pressing them.
final class ControlsUIView: UIView {
    // Play
    var onKeysChanged: ((UInt32) -> Void)?
    var onFastForward: ((Bool) -> Void)?
    var onAction: ((ControlKind) -> Void)?
    var hapticsEnabled = true

    // Editor
    var onSelect: ((ControlKind?) -> Void)?
    var onItemsChange: (([ControlItem]) -> Void)?

    var editing = false {
        didSet { if oldValue != editing { releaseEverything(); setNeedsDisplay() } }
    }

    var selectedKind: ControlKind? {
        didSet { if oldValue != selectedKind { setNeedsDisplay() } }
    }

    var items: [ControlItem] = [] {
        didSet {
            if oldValue != items {
                recomputeShapes()
                setNeedsDisplay()
            }
        }
    }

    var landscape = false {
        didSet { if oldValue != landscape { recomputeShapes(); setNeedsDisplay() } }
    }
    var opacityLevel: CGFloat = 0.6 {
        didSet { setNeedsDisplay() }
    }
    /// The global size from Settings. Each button also has its own size.
    var globalScale: CGFloat = 1.0 {
        didSet { if oldValue != globalScale { recomputeShapes(); setNeedsDisplay() } }
    }

    // What the extra buttons show
    var ffLabel = "" { didSet { if oldValue != ffLabel { setNeedsDisplay() } } }
    var ffActive = false { didSet { if oldValue != ffActive { setNeedsDisplay() } } }
    var playerSwitchVisible = false { didSet { if oldValue != playerSwitchVisible { setNeedsDisplay() } } }
    var playerSwitchLabel = "J1" { didSet { if oldValue != playerSwitchLabel { setNeedsDisplay() } } }

    private var shapes: [(kind: ControlKind, shape: ControlShape)] = []

    // Play state
    private var activeTouches = Set<UITouch>()          // fingers steering the GBA buttons
    private var actionTouches: [UITouch: ControlKind] = [:]   // fingers that started on an action button
    private var pressed: UInt32 = 0
    private var turboHeld = Set<ControlKind>()
    private var turboOn = true
    private var turboTimer: Timer?
    private var lastEmitted: UInt32 = 0
    private var actionDown = Set<ControlKind>()
    private let feedback = UIImpactFeedbackGenerator(style: .light)

    // Editor state
    private var dragTouch: UITouch?
    private var dragOffset = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        contentMode = .redraw
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        recomputeShapes()
        setNeedsDisplay()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    /// The area the buttons live in. In portrait the view already sits inside the safe area, so
    /// the insets only matter in landscape (the notch), where the view covers the whole screen.
    var environment: ControlsEnvironment {
        var insets = ControlsInsets()
        if landscape {
            let safe = safeAreaInsets
            insets = ControlsInsets(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right)
        }
        return ControlsEnvironment(size: bounds.size, insets: insets, landscape: landscape, globalScale: globalScale)
    }

    private func recomputeShapes() {
        guard bounds.width > 0, bounds.height > 0 else {
            shapes = []
            return
        }
        shapes = ControlsGeometry.shapes(of: items, env: environment)
    }

    private func isShown(_ kind: ControlKind) -> Bool {
        // The J1/J2 button only exists while two games are linked on this device; the editor
        // always shows it so it can be placed.
        if kind == .playerSwitch { return editing || playerSwitchVisible }
        return true
    }

    // MARK: - Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editTouchesBegan(touches)
            return
        }
        for touch in touches {
            let point = touch.location(in: self)
            if let kind = actionKind(at: point) {
                actionTouches[touch] = kind
                actionDown.insert(kind)
                if hapticsEnabled { feedback.impactOccurred() }
                if kind == .fastForward { onFastForward?(true) }
            } else {
                activeTouches.insert(touch)
            }
        }
        feedback.prepare()
        updatePressed()
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editTouchesMoved(touches)
            return
        }
        for touch in touches {
            guard let kind = actionTouches[touch] else { continue }
            if !contains(kind, at: touch.location(in: self), slack: 12) {
                finishAction(touch, fire: false)
            }
        }
        updatePressed()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editTouchesEnded(touches)
            return
        }
        for touch in touches {
            if let kind = actionTouches[touch] {
                let inside = contains(kind, at: touch.location(in: self), slack: 12)
                finishAction(touch, fire: inside)
            } else {
                activeTouches.remove(touch)
            }
        }
        updatePressed()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editTouchesEnded(touches)
            return
        }
        for touch in touches {
            if actionTouches[touch] != nil {
                finishAction(touch, fire: false)
            } else {
                activeTouches.remove(touch)
            }
        }
        updatePressed()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            // Never leave a key (or fast forward) stuck when the view goes away.
            releaseEverything()
        }
    }

    private func releaseEverything() {
        for (_, kind) in actionTouches where kind == .fastForward {
            onFastForward?(false)
        }
        actionTouches.removeAll()
        actionDown.removeAll()
        activeTouches.removeAll()
        dragTouch = nil
        updatePressed()
    }

    /// An action button's finger has left or lifted. `fire` = it lifted while still on the button.
    private func finishAction(_ touch: UITouch, fire: Bool) {
        guard let kind = actionTouches.removeValue(forKey: touch) else { return }
        actionDown = Set(actionTouches.values)
        if kind == .fastForward {
            onFastForward?(false)
        } else if fire {
            onAction?(kind)
        }
        setNeedsDisplay()
    }

    private func updatePressed() {
        var keys: UInt32 = 0
        var turbo = Set<ControlKind>()
        for touch in activeTouches {
            let result = hit(at: touch.location(in: self))
            keys |= result.keys
            turbo.formUnion(result.turbo)
        }
        guard keys != pressed || turbo != turboHeld else { return }
        let newlyPressed = keys & ~pressed
        let turboStarted = !turbo.subtracting(turboHeld).isEmpty
        pressed = keys
        turboHeld = turbo
        if turbo.isEmpty {
            stopTurbo()
        } else if turboTimer == nil {
            startTurbo()
        } else if turboStarted {
            turboOn = true
        }
        if (newlyPressed != 0 || turboStarted) && hapticsEnabled {
            feedback.impactOccurred()
        }
        emit()
        setNeedsDisplay()
    }

    /// Sends the keys to the game: the held keys plus, while a turbo button is held, its key
    /// switching on and off.
    private func emit() {
        var out = pressed
        if turboOn {
            for kind in turboHeld { out |= kind.turboKey }
        }
        guard out != lastEmitted else { return }
        lastEmitted = out
        onKeysChanged?(out)
    }

    private func startTurbo() {
        turboOn = true
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.turboOn.toggle()
            self.emit()
        }
        RunLoop.main.add(timer, forMode: .common)
        turboTimer = timer
    }

    private func stopTurbo() {
        turboTimer?.invalidate()
        turboTimer = nil
        turboOn = true
    }

    deinit {
        turboTimer?.invalidate()
    }

    // MARK: - Hit testing

    private func shape(of kind: ControlKind) -> ControlShape? {
        return shapes.first(where: { $0.kind == kind })?.shape
    }

    private func contains(_ kind: ControlKind, at point: CGPoint, slack: CGFloat) -> Bool {
        guard let shape = shape(of: kind) else { return false }
        switch shape {
        case .circle(let center, let radius):
            return hypot(point.x - center.x, point.y - center.y) <= radius + slack
        case .rect(let rect, _):
            return rect.insetBy(dx: -slack, dy: -slack).contains(point)
        }
    }

    /// The button that does something once (or the fast-forward button) under a finger that just
    /// landed. The topmost one wins.
    private func actionKind(at point: CGPoint) -> ControlKind? {
        for entry in shapes.reversed() {
            let kind = entry.kind
            guard kind.isTapAction || kind == .fastForward, isShown(kind) else { continue }
            if contains(kind, at: point, slack: 4) { return kind }
        }
        return nil
    }

    /// Which GBA keys (and turbo buttons) a finger at `point` holds down.
    private func hit(at point: CGPoint) -> (keys: UInt32, turbo: Set<ControlKind>) {
        var keys: UInt32 = 0
        var turbo = Set<ControlKind>()
        for entry in shapes {
            let kind = entry.kind
            switch entry.shape {
            case .circle(let center, let radius):
                let dx = point.x - center.x
                let dy = point.y - center.y
                let distance = (dx * dx + dy * dy).squareRoot()
                if kind == .dpad {
                    // The direction comes from the angle, so diagonals press two keys. The area is
                    // a little larger than what is drawn, with a small dead zone in the middle.
                    if distance <= radius * 1.3 && distance >= radius * 0.12 {
                        let nx = dx / distance
                        let ny = dy / distance
                        let threshold: CGFloat = 0.3827   // cos(67.5 degrees)
                        if nx > threshold { keys |= Key.right }
                        if nx < -threshold { keys |= Key.left }
                        if ny > threshold { keys |= Key.down }
                        if ny < -threshold { keys |= Key.up }
                    }
                } else if distance <= radius * 1.3 {
                    // Generous hit areas that overlap a little, so a thumb between A and B presses both.
                    if let key = kind.gbaKey { keys |= key }
                    if kind.isTurbo { turbo.insert(kind) }
                }
            case .rect(let rect, _):
                guard let key = kind.gbaKey else { continue }
                if rect.insetBy(dx: -8, dy: -8).contains(point) { keys |= key }
            }
        }
        return (keys, turbo)
    }

    // MARK: - Editing: touches

    private func topKind(at point: CGPoint, slack: CGFloat) -> ControlKind? {
        for entry in shapes.reversed() {
            let inside: Bool
            switch entry.shape {
            case .circle(let center, let radius):
                inside = hypot(point.x - center.x, point.y - center.y) <= radius + slack
            case .rect(let rect, _):
                inside = rect.insetBy(dx: -slack, dy: -slack).contains(point)
            }
            if inside { return entry.kind }
        }
        return nil
    }

    private func select(_ kind: ControlKind?) {
        selectedKind = kind
        onSelect?(kind)
    }

    private func editTouchesBegan(_ touches: Set<UITouch>) {
        guard dragTouch == nil, let touch = touches.first else { return }
        let point = touch.location(in: self)
        if let kind = topKind(at: point, slack: 10), let shape = shape(of: kind) {
            select(kind)
            dragTouch = touch
            dragOffset = CGPoint(x: shape.center.x - point.x, y: shape.center.y - point.y)
        } else {
            select(nil)
        }
    }

    private func editTouchesMoved(_ touches: Set<UITouch>) {
        guard let touch = dragTouch, touches.contains(touch), let kind = selectedKind else { return }
        let point = touch.location(in: self)
        let target = CGPoint(x: point.x + dragOffset.x, y: point.y + dragOffset.y)
        let updated = ControlsEditing.moved(kind, to: target, in: items, env: environment)
        if updated != items {
            items = updated
            onItemsChange?(updated)
        }
    }

    private func editTouchesEnded(_ touches: Set<UITouch>) {
        if let touch = dragTouch, touches.contains(touch) {
            dragTouch = nil
        }
    }

    // MARK: - Editing: operations used by the editor screen

    /// Adds a button where there is room. false when there is none.
    @discardableResult
    func addItem(_ kind: ControlKind) -> Bool {
        guard let updated = ControlsEditing.adding(kind, to: items, env: environment) else { return false }
        items = updated
        onItemsChange?(updated)
        select(kind)
        return true
    }

    func removeItem(_ kind: ControlKind) {
        let updated = ControlsEditing.removing(kind, from: items)
        guard updated != items else { return }
        items = updated
        onItemsChange?(updated)
        if selectedKind == kind { select(nil) }
    }

    /// Sets the size of one button; growing stops where it would touch another button.
    /// Returns the size it ended up with.
    @discardableResult
    func setScale(_ kind: ControlKind, to scale: Double) -> Double {
        let updated = ControlsEditing.rescaled(kind, to: scale, in: items, env: environment)
        if updated != items {
            items = updated
            onItemsChange?(updated)
        }
        return items.first(where: { $0.kind == kind })?.scale ?? scale
    }

    // MARK: - Drawing

    private var shownOpacity: CGFloat { return editing ? max(opacityLevel, 0.75) : opacityLevel }
    private func idleFill() -> UIColor { return UIColor(white: 1, alpha: 0.22 * shownOpacity / 0.6) }
    private func pressedFill() -> UIColor { return UIColor(white: 1, alpha: min(0.85, 0.55 * shownOpacity / 0.6)) }
    private func outline() -> UIColor { return UIColor(white: 1, alpha: min(1, 0.75 * shownOpacity / 0.6)) }
    private func labelColor() -> UIColor { return UIColor(white: 1, alpha: min(1, 0.9 * shownOpacity / 0.6)) }
    private func accentFill() -> UIColor { return UIColor(red: 1.0, green: 0.62, blue: 0.1, alpha: min(0.95, 0.85 * shownOpacity / 0.6)) }
    private func linkFill() -> UIColor { return UIColor(red: 0.2, green: 0.45, blue: 1.0, alpha: min(0.9, 0.55 * shownOpacity / 0.6)) }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setLineWidth(1.5)
        for entry in shapes {
            let kind = entry.kind
            guard isShown(kind) else { continue }
            // In the editor a button that would not show during the game (J1/J2 without a link)
            // is drawn faded.
            let faded = editing && kind == .playerSwitch && !playerSwitchVisible
            if faded { context.setAlpha(0.55) }
            draw(kind, shape: entry.shape, context: context)
            if faded { context.setAlpha(1) }
        }
        if editing, let selected = selectedKind, let shape = shape(of: selected) {
            drawSelection(shape)
        }
    }

    private func draw(_ kind: ControlKind, shape: ControlShape, context: CGContext) {
        switch shape {
        case .circle(let center, let radius):
            if kind == .dpad {
                drawDPad(context, center: center, radius: radius)
            } else if kind.isTurbo {
                drawCircleButton(center: center, radius: radius, label: kind.label,
                                 down: turboHeld.contains(kind), caption: "TURBO")
            } else {
                drawCircleButton(center: center, radius: radius, label: kind.label,
                                 down: (kind.gbaKey ?? 0) & pressed != 0, caption: nil)
            }
        case .rect(let rect, let corner):
            drawPill(rect: rect, label: label(for: kind), fill: fill(for: kind), corner: corner)
        }
    }

    private func label(for kind: ControlKind) -> String {
        switch kind {
        case .fastForward: return ffLabel.isEmpty ? "FF" : "FF \(ffLabel)"
        case .playerSwitch: return playerSwitchLabel
        default: return kind.label
        }
    }

    private func fill(for kind: ControlKind) -> UIColor {
        if kind == .fastForward && ffActive { return accentFill() }
        if kind == .playerSwitch { return linkFill() }
        let isDown = (kind.gbaKey ?? 0) & pressed != 0 || actionDown.contains(kind)
        return isDown ? pressedFill() : idleFill()
    }

    private func drawSelection(_ shape: ControlShape) {
        let color = UIColor(red: 1.0, green: 0.85, blue: 0.1, alpha: 1)
        color.setStroke()
        let path: UIBezierPath
        switch shape {
        case .circle(let center, let radius):
            let r = radius + 5
            path = UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        case .rect(let rect, let corner):
            path = UIBezierPath(roundedRect: rect.insetBy(dx: -5, dy: -5), cornerRadius: corner + 5)
        }
        path.lineWidth = 3
        path.setLineDash([7, 5], count: 2, phase: 0)
        path.stroke()
    }

    private func drawDPad(_ context: CGContext, center c: CGPoint, radius r: CGFloat) {
        let arm = r * 0.34

        let horizontal = CGRect(x: c.x - r, y: c.y - arm, width: r * 2, height: arm * 2)
        let vertical = CGRect(x: c.x - arm, y: c.y - r, width: arm * 2, height: r * 2)
        let cross = UIBezierPath(roundedRect: horizontal, cornerRadius: arm * 0.6)
        cross.append(UIBezierPath(roundedRect: vertical, cornerRadius: arm * 0.6))

        idleFill().setFill()
        cross.fill()
        pressedFill().setFill()
        if pressed & Key.right != 0 { UIBezierPath(roundedRect: CGRect(x: c.x, y: c.y - arm, width: r, height: arm * 2), cornerRadius: arm * 0.6).fill() }
        if pressed & Key.left != 0 { UIBezierPath(roundedRect: CGRect(x: c.x - r, y: c.y - arm, width: r, height: arm * 2), cornerRadius: arm * 0.6).fill() }
        if pressed & Key.up != 0 { UIBezierPath(roundedRect: CGRect(x: c.x - arm, y: c.y - r, width: arm * 2, height: r), cornerRadius: arm * 0.6).fill() }
        if pressed & Key.down != 0 { UIBezierPath(roundedRect: CGRect(x: c.x - arm, y: c.y, width: arm * 2, height: r), cornerRadius: arm * 0.6).fill() }

        outline().setStroke()
        cross.lineWidth = 1.5
        cross.stroke()

        // Small arrows
        let tip = r * 0.62
        let size = arm * 0.55
        labelColor().setFill()
        drawArrow(at: CGPoint(x: c.x, y: c.y - tip), direction: CGPoint(x: 0, y: -1), size: size)
        drawArrow(at: CGPoint(x: c.x, y: c.y + tip), direction: CGPoint(x: 0, y: 1), size: size)
        drawArrow(at: CGPoint(x: c.x - tip, y: c.y), direction: CGPoint(x: -1, y: 0), size: size)
        drawArrow(at: CGPoint(x: c.x + tip, y: c.y), direction: CGPoint(x: 1, y: 0), size: size)
    }

    private func drawArrow(at p: CGPoint, direction d: CGPoint, size: CGFloat) {
        let perp = CGPoint(x: -d.y, y: d.x)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: p.x + d.x * size, y: p.y + d.y * size))
        path.addLine(to: CGPoint(x: p.x - d.x * size * 0.6 + perp.x * size, y: p.y - d.y * size * 0.6 + perp.y * size))
        path.addLine(to: CGPoint(x: p.x - d.x * size * 0.6 - perp.x * size, y: p.y - d.y * size * 0.6 - perp.y * size))
        path.close()
        path.fill()
    }

    private func drawCircleButton(center: CGPoint, radius: CGFloat, label: String, down: Bool, caption: String?) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let path = UIBezierPath(ovalIn: rect)
        (down ? pressedFill() : idleFill()).setFill()
        path.fill()
        outline().setStroke()
        path.lineWidth = 1.5
        path.stroke()
        if let caption = caption {
            // Turbo buttons: the letter a little above the middle, "TURBO" under it.
            let upper = rect.offsetBy(dx: 0, dy: -radius * 0.18)
            drawLabel(label, in: upper, fontSize: radius * 0.8, weight: .bold)
            let lower = rect.offsetBy(dx: 0, dy: radius * 0.52)
            drawLabel(caption, in: lower, fontSize: max(7, radius * 0.3), weight: .semibold)
        } else {
            drawLabel(label, in: rect, fontSize: radius * 0.8, weight: .bold)
        }
    }

    private func drawPill(rect: CGRect, label: String, fill: UIColor, corner: CGFloat) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: corner)
        fill.setFill()
        path.fill()
        outline().setStroke()
        path.lineWidth = 1.5
        path.stroke()
        let size = label.count > 1 ? min(13, rect.height * 0.38) : min(20, rect.height * 0.5)
        drawLabel(label, in: rect, fontSize: size, weight: .semibold)
    }

    /// Writes centered text, shrinking it if it does not fit the width.
    private func drawLabel(_ text: String, in rect: CGRect, fontSize: CGFloat, weight: UIFont.Weight) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        var size = fontSize
        func attributes(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
            return [
                .font: UIFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: labelColor(),
                .paragraphStyle: style,
            ]
        }
        let available = max(10, rect.width - 8)
        let width = (text as NSString).size(withAttributes: attributes(size)).width
        if width > available {
            size = max(6, size * available / width)
        }
        let attrs = attributes(size)
        let height = (text as NSString).size(withAttributes: attrs).height
        let target = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        (text as NSString).draw(in: target, withAttributes: attrs)
    }
}
