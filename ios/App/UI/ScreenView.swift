import SwiftUI
import UIKit

/// Shows the game's picture. A display link copies the newest frame from the core and puts
/// it into the layer; nothing is drawn when the core has not produced a new frame (paused).
struct ScreenView: UIViewRepresentable {
    let session: EmulatorSession
    let smooth: Bool
    /// true = the picture is stretched to the exact size of the view (fullscreen with stretch);
    /// false = the picture keeps its 3:2 shape inside the view.
    var stretch: Bool = false

    func makeUIView(context: Context) -> GameScreenUIView {
        let view = GameScreenUIView()
        view.source = session
        view.smooth = smooth
        view.stretch = stretch
        return view
    }

    func updateUIView(_ view: GameScreenUIView, context: Context) {
        view.source = session
        view.smooth = smooth
        view.stretch = stretch
    }

    static func dismantleUIView(_ view: GameScreenUIView, coordinator: ()) {
        view.stopDisplayLink()
    }
}

private final class DisplayLinkProxy: NSObject {
    weak var owner: GameScreenUIView?

    init(owner: GameScreenUIView) {
        self.owner = owner
    }

    @objc func fire() {
        owner?.tick()
    }
}

final class GameScreenUIView: UIView {
    weak var source: EmulatorSession?

    var smooth = true {
        didSet { applyFilter() }
    }

    var stretch = false {
        didSet { layer.contentsGravity = stretch ? .resize : .resizeAspect }
    }

    private var displayLink: CADisplayLink?
    private var pixels = [UInt32](repeating: 0, count: GBAEngine.width * GBAEngine.height)
    private var lastFrame: UInt32 = 0
    private var lastEngine: ObjectIdentifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        backgroundColor = .black
        isOpaque = true
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspect
        layer.isOpaque = true
        applyFilter()
    }

    private func applyFilter() {
        layer.magnificationFilter = smooth ? .linear : .nearest
        layer.minificationFilter = .linear
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLink()
        } else {
            stopDisplayLink()
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(owner: self), selector: #selector(DisplayLinkProxy.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func tick() {
        guard let session = source else { return }
        let engineID = ObjectIdentifier(session.activeSlot.engine)
        let frame = session.copyFrame(into: &pixels)
        if frame == lastFrame && engineID == lastEngine {
            return
        }
        lastFrame = frame
        lastEngine = engineID
        if let image = FrameImage.cgImage(from: pixels) {
            layer.contents = image
        }
    }
}
