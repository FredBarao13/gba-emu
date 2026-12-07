import Foundation
import Combine
import GameController

/// Everything about physical (Bluetooth / USB) controllers in one place: which ones are
/// connected, which buttons are down, the saved mapping and the "learn a button" mode.
/// Main thread only.
final class ControllerHub: ObservableObject {
    static let shared = ControllerHub()

    struct Info: Identifiable, Equatable {
        let id: ObjectIdentifier
        let name: String
        /// "Gamepad estendido", "Gamepad básico" or "Sem botões reconhecidos".
        let kind: String
        /// Number of buttons / axes iOS reports for it (to tell "connected" from "usable").
        let elements: Int
        let usable: Bool
    }

    @Published private(set) var controllers: [Info] = []
    /// Buttons held right now (all controllers together).
    @Published private(set) var held: Set<PhysicalButton> = []
    /// The last button pressed (for the diagnostic screen).
    @Published private(set) var lastPressed: PhysicalButton?
    @Published private(set) var mapping: ControllerMapping
    /// The action waiting for the next button press ("learn" mode), if any.
    @Published private(set) var learning: ControllerAction?

    /// Called with the buttons held whenever they change. Not called while learning.
    var onHeldChanged: ((Set<PhysicalButton>) -> Void)?

    var hasUsableController: Bool { return controllers.contains { $0.usable } }

    private let defaults = UserDefaults.standard
    private static let mappingKey = "controllerMapping.v1"
    private var started = false
    private var perController: [ObjectIdentifier: Set<PhysicalButton>] = [:]
    private var stickState: [ObjectIdentifier: StickDirections] = [:]
    /// How the stick is converted. The running game sets this (each game can have its own mode).
    var analogConfig: () -> AnalogConfig = { AnalogConfig.standard }
    private var observers: [NSObjectProtocol] = []

    private init() {
        mapping = ControllerMapping.decode(UserDefaults.standard.data(forKey: ControllerHub.mappingKey))
    }

    // MARK: - Start

    /// Safe to call many times.
    func start() {
        guard !started else {
            refresh()
            return
        }
        started = true
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.GCControllerDidConnect, .GCControllerDidDisconnect]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        // A controller can also become usable later (after its profile is ready).
        observers.append(center.addObserver(forName: .GCControllerDidBecomeCurrent, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refresh()
    }

    /// Re-reads the list and hooks the button handlers of every controller.
    func refresh() {
        let all = GCController.controllers()
        var infos: [Info] = []
        var alive = Set<ObjectIdentifier>()
        for (index, controller) in all.enumerated() {
            let id = ObjectIdentifier(controller)
            alive.insert(id)
            let name = controller.vendorName ?? "Controle \(index + 1)"
            let elements = controller.physicalInputProfile.allElements.count
            var kind = "Sem botões reconhecidos"
            var usable = false
            if let pad = controller.extendedGamepad {
                kind = "Gamepad completo"
                usable = true
                pad.valueChangedHandler = { [weak self] gamepad, _ in
                    self?.update(id, from: gamepad)
                }
            } else if let micro = controller.microGamepad {
                kind = "Gamepad básico (poucos botões)"
                usable = true
                micro.valueChangedHandler = { [weak self] gamepad, _ in
                    self?.update(id, from: gamepad)
                }
            }
            infos.append(Info(id: id, name: name, kind: kind, elements: elements, usable: usable))
        }
        for id in perController.keys where !alive.contains(id) {
            perController[id] = nil
        }
        for id in stickState.keys where !alive.contains(id) {
            stickState[id] = nil
        }
        controllers = infos
        recompute()
    }

    /// Stops listening (used when leaving the game; the list itself keeps updating).
    func detachHandlers() {
        onHeldChanged = nil
        analogConfig = { AnalogConfig.standard }
    }

    // MARK: - Reading buttons

    private func update(_ id: ObjectIdentifier, from pad: GCExtendedGamepad) {
        var down = Set<PhysicalButton>()
        if pad.buttonA.isPressed { down.insert(.a) }
        if pad.buttonB.isPressed { down.insert(.b) }
        if pad.buttonX.isPressed { down.insert(.x) }
        if pad.buttonY.isPressed { down.insert(.y) }
        if pad.leftShoulder.isPressed { down.insert(.l1) }
        if pad.rightShoulder.isPressed { down.insert(.r1) }
        if pad.leftTrigger.isPressed { down.insert(.l2) }
        if pad.rightTrigger.isPressed { down.insert(.r2) }
        if pad.dpad.up.isPressed { down.insert(.dpadUp) }
        if pad.dpad.down.isPressed { down.insert(.dpadDown) }
        if pad.dpad.left.isPressed { down.insert(.dpadLeft) }
        if pad.dpad.right.isPressed { down.insert(.dpadRight) }
        // The stick turns 360°; the GBA only has on/off directions. See AnalogStick.
        let stick = pad.leftThumbstick
        let directions = AnalogStick.process(x: Double(stick.xAxis.value), y: Double(stick.yAxis.value),
                                             previous: stickState[id] ?? [], config: analogConfig())
        stickState[id] = directions
        if directions.contains(.up) { down.insert(.stickUp) }
        if directions.contains(.down) { down.insert(.stickDown) }
        if directions.contains(.left) { down.insert(.stickLeft) }
        if directions.contains(.right) { down.insert(.stickRight) }
        if pad.buttonMenu.isPressed { down.insert(.start) }
        if let options = pad.buttonOptions, options.isPressed { down.insert(.select) }
        if let home = pad.buttonHome, home.isPressed { down.insert(.home) }
        if let l3 = pad.leftThumbstickButton, l3.isPressed { down.insert(.l3) }
        if let r3 = pad.rightThumbstickButton, r3.isPressed { down.insert(.r3) }
        perController[id] = down
        recompute()
    }

    private func update(_ id: ObjectIdentifier, from pad: GCMicroGamepad) {
        var down = Set<PhysicalButton>()
        if pad.buttonA.isPressed { down.insert(.a) }
        if pad.buttonX.isPressed { down.insert(.x) }
        if pad.buttonMenu.isPressed { down.insert(.start) }
        if pad.dpad.up.isPressed { down.insert(.dpadUp) }
        if pad.dpad.down.isPressed { down.insert(.dpadDown) }
        if pad.dpad.left.isPressed { down.insert(.dpadLeft) }
        if pad.dpad.right.isPressed { down.insert(.dpadRight) }
        perController[id] = down
        recompute()
    }

    private func recompute() {
        let now = perController.values.reduce(into: Set<PhysicalButton>()) { $0.formUnion($1) }
        let before = held
        guard now != before else { return }
        held = now
        let pressed = now.subtracting(before)
        if let first = PhysicalButton.allCases.first(where: { pressed.contains($0) }) {
            lastPressed = first
        }
        if let action = learning {
            // The next button pressed becomes this action's button; nothing reaches the game.
            if let first = PhysicalButton.allCases.first(where: { pressed.contains($0) }) {
                var updated = mapping
                updated.learn(first, for: action)
                setMapping(updated)
                learning = nil
            }
            return
        }
        onHeldChanged?(now)
    }

    // MARK: - Mapping

    private func setMapping(_ new: ControllerMapping) {
        mapping = new
        if let data = new.encoded() {
            defaults.set(data, forKey: ControllerHub.mappingKey)
        }
    }

    func beginLearning(_ action: ControllerAction) {
        learning = action
    }

    func cancelLearning() {
        learning = nil
    }

    func clear(_ action: ControllerAction) {
        var updated = mapping
        updated.clear(action)
        setMapping(updated)
    }

    func assign(_ button: PhysicalButton, to action: ControllerAction?) {
        var updated = mapping
        updated.assign(button, to: action)
        setMapping(updated)
    }

    func resetMapping() {
        learning = nil
        setMapping(.standard)
    }
}
