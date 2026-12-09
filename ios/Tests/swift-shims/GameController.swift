// Minimal stand-in for GameController (Linux type-check only).
import Foundation

public class GCControllerElement {}
public class GCControllerButtonInput: GCControllerElement {
    public var isPressed: Bool { return false }
    public var value: Float { return 0 }
}
public class GCControllerAxisInput: GCControllerElement {
    public var value: Float { return 0 }
}
public class GCControllerDirectionPad: GCControllerElement {
    public var up = GCControllerButtonInput()
    public var down = GCControllerButtonInput()
    public var left = GCControllerButtonInput()
    public var right = GCControllerButtonInput()
    public var xAxis = GCControllerAxisInput()
    public var yAxis = GCControllerAxisInput()
}
public class GCExtendedGamepad {
    public var buttonA = GCControllerButtonInput()
    public var buttonB = GCControllerButtonInput()
    public var buttonX = GCControllerButtonInput()
    public var buttonY = GCControllerButtonInput()
    public var leftShoulder = GCControllerButtonInput()
    public var rightShoulder = GCControllerButtonInput()
    public var leftTrigger = GCControllerButtonInput()
    public var rightTrigger = GCControllerButtonInput()
    public var dpad = GCControllerDirectionPad()
    public var leftThumbstick = GCControllerDirectionPad()
    public var buttonMenu = GCControllerButtonInput()
    public var buttonOptions: GCControllerButtonInput? = nil
    public var valueChangedHandler: ((GCExtendedGamepad, GCControllerElement) -> Void)? = nil
}
public class GCController: NSObject {
    public static func controllers() -> [GCController] { return [] }
    public var extendedGamepad: GCExtendedGamepad? { return nil }
}
extension Notification.Name {
    public static let GCControllerDidConnect = Notification.Name("GCControllerDidConnectNotification")
    public static let GCControllerDidDisconnect = Notification.Name("GCControllerDidDisconnectNotification")
}
