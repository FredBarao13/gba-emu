import SwiftUI
import UIKit

/// The on-screen GBA controls: D-pad, A, B, L, R, Start and Select.
struct ControlsView: UIViewRepresentable {
    let session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let landscape: Bool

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
        view.opacityLevel = CGFloat(settings.controlsOpacity)
        view.sizeScale = CGFloat(settings.controlsScale)
        view.hapticsEnabled = settings.haptics
        let target = session
        view.onKeysChanged = { [weak target] keys in
            target?.setTouchKeys(keys)
        }
    }
}

/// Multitouch control surface. Every finger is tracked on its own, so several buttons can be
/// held at once (A+B, D-pad + A, the four-button soft-reset chord...). A finger that slides
/// from one button to another releases the first and presses the second.
final class ControlsUIView: UIView {
    var onKeysChanged: ((UInt32) -> Void)?
    var hapticsEnabled = true

    var landscape = false {
        didSet { if oldValue != landscape { setNeedsLayout() } }
    }
    var opacityLevel: CGFloat = 0.6 {
        didSet { setNeedsDisplay() }
    }
    var sizeScale: CGFloat = 1.0 {
        didSet { if oldValue != sizeScale { setNeedsLayout() } }
    }

    private struct Geometry {
        var dpadCenter = CGPoint.zero
        var dpadRadius: CGFloat = 0
        var aCenter = CGPoint.zero
        var bCenter = CGPoint.zero
        var faceRadius: CGFloat = 0
        var lRect = CGRect.zero
        var rRect = CGRect.zero
        var startRect = CGRect.zero
        var selectRect = CGRect.zero
    }

    private var geometry = Geometry()
    private var activeTouches = Set<UITouch>()
    private var pressed: UInt32 = 0
    private let feedback = UIImpactFeedbackGenerator(style: .light)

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
        geometry = computeGeometry()
        setNeedsDisplay()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    private func computeGeometry() -> Geometry {
        var g = Geometry()
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return g }
        let s = max(0.6, min(1.5, sizeScale))

        if !landscape {
            // Controls fill the area under the screen.
            let base = min(w, h * 0.95)
            g.faceRadius = base * 0.085 * s
            g.dpadRadius = base * 0.185 * s
            g.dpadCenter = CGPoint(x: w * 0.27, y: h * 0.47)
            g.aCenter = CGPoint(x: w * 0.85, y: h * 0.41)
            g.bCenter = CGPoint(x: w * 0.70, y: h * 0.52)
            let shoulderW = w * 0.30 * min(s, 1.2)
            let shoulderH = max(40, h * 0.10 * s)
            g.lRect = CGRect(x: w * 0.04, y: h * 0.02, width: shoulderW, height: shoulderH)
            g.rRect = CGRect(x: w * 0.96 - shoulderW, y: h * 0.02, width: shoulderW, height: shoulderH)
            // Start and Select side by side, in the middle.
            let pillW = w * 0.22 * min(s, 1.2)
            let pillH = max(34, h * 0.075 * s)
            let pillY = h * 0.88 - pillH / 2
            g.selectRect = CGRect(x: w * 0.5 - pillW - w * 0.015, y: pillY, width: pillW, height: pillH)
            g.startRect = CGRect(x: w * 0.5 + w * 0.015, y: pillY, width: pillW, height: pillH)
        } else {
            // Controls float over both sides of the screen; keep clear of the notch.
            let left = max(safeAreaInsets.left, 12)
            let right = max(safeAreaInsets.right, 12)
            g.faceRadius = h * 0.10 * s
            g.dpadRadius = h * 0.20 * s
            g.dpadCenter = CGPoint(x: left + g.dpadRadius + w * 0.02, y: h * 0.60)
            let edge = w - right - w * 0.03
            g.aCenter = CGPoint(x: edge - g.faceRadius, y: h * 0.50)
            g.bCenter = CGPoint(x: g.aCenter.x - g.faceRadius * 1.5, y: g.aCenter.y + g.faceRadius * 1.15)
            let shoulderW = w * 0.15 * min(s, 1.2)
            let shoulderH = max(44, h * 0.13 * s)
            g.lRect = CGRect(x: left + w * 0.02, y: h * 0.03, width: shoulderW, height: shoulderH)
            g.rRect = CGRect(x: w - right - w * 0.02 - shoulderW, y: h * 0.03, width: shoulderW, height: shoulderH)
            let pillW = w * 0.11 * min(s, 1.2)
            let pillH = max(34, h * 0.09 * s)
            let pillY = h * 0.90 - pillH / 2
            g.selectRect = CGRect(x: left + w * 0.03, y: pillY, width: pillW, height: pillH)
            g.startRect = CGRect(x: w - right - w * 0.03 - pillW, y: pillY, width: pillW, height: pillH)
        }
        return g
    }

    // MARK: - Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches.insert(touch)
        }
        feedback.prepare()
        updatePressed()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        updatePressed()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches.remove(touch)
        }
        updatePressed()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activeTouches.remove(touch)
        }
        updatePressed()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil && (!activeTouches.isEmpty || pressed != 0) {
            // Never leave a key stuck when the view goes away.
            activeTouches.removeAll()
            updatePressed()
        }
    }

    private func updatePressed() {
        var keys: UInt32 = 0
        for touch in activeTouches {
            keys |= keysDown(at: touch.location(in: self))
        }
        guard keys != pressed else { return }
        let newlyPressed = keys & ~pressed
        pressed = keys
        if newlyPressed != 0 && hapticsEnabled {
            feedback.impactOccurred()
        }
        onKeysChanged?(keys)
        setNeedsDisplay()
    }

    /// Which keys a finger at `point` holds down.
    private func keysDown(at point: CGPoint) -> UInt32 {
        var keys: UInt32 = 0
        let g = geometry

        // D-pad: the direction comes from the angle, so diagonals press two keys. The area is a
        // little larger than what is drawn, and there is a small dead zone in the middle.
        let dx = point.x - g.dpadCenter.x
        let dy = point.y - g.dpadCenter.y
        let distance = (dx * dx + dy * dy).squareRoot()
        if g.dpadRadius > 0 && distance <= g.dpadRadius * 1.3 && distance >= g.dpadRadius * 0.12 {
            let nx = dx / distance
            let ny = dy / distance
            let threshold: CGFloat = 0.3827   // cos(67.5 degrees)
            if nx > threshold { keys |= Key.right }
            if nx < -threshold { keys |= Key.left }
            if ny > threshold { keys |= Key.down }
            if ny < -threshold { keys |= Key.up }
        }

        // A and B: circles with generous hit areas that overlap a little, so a thumb between them
        // presses both.
        let faceHit = g.faceRadius * 1.3
        if g.faceRadius > 0 {
            if hypot(point.x - g.aCenter.x, point.y - g.aCenter.y) <= faceHit { keys |= Key.a }
            if hypot(point.x - g.bCenter.x, point.y - g.bCenter.y) <= faceHit { keys |= Key.b }
        }

        let slack: CGFloat = 8
        if g.lRect.insetBy(dx: -slack, dy: -slack).contains(point) { keys |= Key.l }
        if g.rRect.insetBy(dx: -slack, dy: -slack).contains(point) { keys |= Key.r }
        if g.startRect.insetBy(dx: -slack, dy: -slack).contains(point) { keys |= Key.start }
        if g.selectRect.insetBy(dx: -slack, dy: -slack).contains(point) { keys |= Key.select }
        return keys
    }

    // MARK: - Drawing

    private func idleFill() -> UIColor { return UIColor(white: 1, alpha: 0.22 * opacityLevel / 0.6) }
    private func pressedFill() -> UIColor { return UIColor(white: 1, alpha: min(0.85, 0.55 * opacityLevel / 0.6)) }
    private func outline() -> UIColor { return UIColor(white: 1, alpha: min(1, 0.75 * opacityLevel / 0.6)) }
    private func labelColor() -> UIColor { return UIColor(white: 1, alpha: min(1, 0.9 * opacityLevel / 0.6)) }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let g = geometry
        guard g.faceRadius > 0 else { return }
        context.setLineWidth(1.5)

        drawDPad(context, g)
        drawCircleButton(context, center: g.aCenter, radius: g.faceRadius, label: "A", down: pressed & Key.a != 0)
        drawCircleButton(context, center: g.bCenter, radius: g.faceRadius, label: "B", down: pressed & Key.b != 0)
        drawPill(context, rect: g.lRect, label: "L", down: pressed & Key.l != 0, corner: 14)
        drawPill(context, rect: g.rRect, label: "R", down: pressed & Key.r != 0, corner: 14)
        drawPill(context, rect: g.selectRect, label: "SELECT", down: pressed & Key.select != 0, corner: g.selectRect.height / 2)
        drawPill(context, rect: g.startRect, label: "START", down: pressed & Key.start != 0, corner: g.startRect.height / 2)
    }

    private func drawDPad(_ context: CGContext, _ g: Geometry) {
        let c = g.dpadCenter
        let r = g.dpadRadius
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

    private func drawCircleButton(_ context: CGContext, center: CGPoint, radius: CGFloat, label: String, down: Bool) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let path = UIBezierPath(ovalIn: rect)
        (down ? pressedFill() : idleFill()).setFill()
        path.fill()
        outline().setStroke()
        path.lineWidth = 1.5
        path.stroke()
        drawLabel(label, in: rect, fontSize: radius * 0.8, weight: .bold)
    }

    private func drawPill(_ context: CGContext, rect: CGRect, label: String, down: Bool, corner: CGFloat) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: corner)
        (down ? pressedFill() : idleFill()).setFill()
        path.fill()
        outline().setStroke()
        path.lineWidth = 1.5
        path.stroke()
        let size = label.count > 1 ? min(13, rect.height * 0.38) : min(20, rect.height * 0.5)
        drawLabel(label, in: rect, fontSize: size, weight: .semibold)
    }

    private func drawLabel(_ text: String, in rect: CGRect, fontSize: CGFloat, weight: UIFont.Weight) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: weight),
            .foregroundColor: labelColor(),
            .paragraphStyle: style,
        ]
        let height = (text as NSString).size(withAttributes: attributes).height
        let target = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        (text as NSString).draw(in: target, withAttributes: attributes)
    }
}
