import SwiftUI
import UIKit

/// Decides which screen orientations the app accepts right now.
///
/// Outside a game the app follows the iPhone freely. Inside a game the setting
/// "Orientação do jogo" can lock it to portrait or to landscape. The lock is dropped as soon
/// as the game is closed.
final class OrientationController {
    static let shared = OrientationController()

    /// What the app delegate tells iOS it supports: the layout editor's choice, if it is open,
    /// otherwise the rule of the game (or free rotation outside a game).
    var currentMask: UIInterfaceOrientationMask {
        return editorMask ?? baseMask
    }

    private var baseMask: UIInterfaceOrientationMask
    private var editorMask: UIInterfaceOrientationMask?
    private let freeMask: UIInterfaceOrientationMask

    private init() {
        let free: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
        freeMask = free
        baseMask = free
    }

    private func mask(for mode: OrientationMode) -> UIInterfaceOrientationMask {
        switch mode {
        case .auto: return freeMask
        case .portrait: return .portrait
        case .landscape: return .landscape
        }
    }

    /// Called when a game is open (and again whenever the setting changes).
    func enterGame(mode: OrientationMode) {
        baseMask = mask(for: mode)
        apply()
    }

    /// Called when the game is closed: back to free rotation.
    func leaveGame() {
        baseMask = freeMask
        apply()
    }

    /// The button editor can force portrait or landscape so both can be edited, whatever the
    /// game's own rule is. nil gives control back.
    func setEditorOverride(_ mask: UIInterfaceOrientationMask?) {
        editorMask = mask
        apply()
    }

    private func apply() {
        let newMask = currentMask
        // iOS reads the supported orientations lazily, so it must be told to ask again.
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            let root = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? windowScene.windows.first?.rootViewController
            root?.setNeedsUpdateOfSupportedInterfaceOrientations()
            var top = root
            while let presented = top?.presentedViewController {
                top = presented
            }
            if let top = top, top !== root {
                top.setNeedsUpdateOfSupportedInterfaceOrientations()
            }

            // Rotate right away only when the current orientation is not allowed any more.
            // When it is, the screen stays as it is until the iPhone is turned.
            if !newMask.contains(Self.mask(of: windowScene.interfaceOrientation)) {
                windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: newMask)) { _ in
                    // If iOS refuses (for example during a transition) nothing breaks: the
                    // next rotation of the iPhone applies the new rule.
                }
            }
        }
        // When the lock is lifted, follow the way the iPhone is being held.
        UIViewController.attemptRotationToDeviceOrientation()
    }

    private static func mask(of orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .portrait
        }
    }
}

/// Lets the app answer iOS's question "which orientations do you support right now?".
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        return OrientationController.shared.currentMask
    }
}
