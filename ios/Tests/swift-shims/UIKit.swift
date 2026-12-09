// Minimal stand-in for the parts of UIKit / CoreGraphics the non-UI code uses (Linux type-check only).
@_exported import Foundation

public final class CGColorSpace {}
public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { return CGColorSpace() }
public typealias CFData = Data

public final class CGDataProvider {
    public init?(data: CFData) {}
}

public struct CGBitmapInfo: OptionSet {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}

public enum CGImageAlphaInfo: UInt32 {
    case none = 0, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst, alphaOnly
}

public enum CGColorRenderingIntent: Int32 {
    case defaultIntent = 0
}

public final class CGImage {
    public init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int,
                 space: CGColorSpace, bitmapInfo: CGBitmapInfo, provider: CGDataProvider,
                 decode: UnsafePointer<CGFloat>?, shouldInterpolate: Bool, intent: CGColorRenderingIntent) {}
}

public final class UIImage {
    public init(cgImage: CGImage) {}
    public init?(data: Data) {}
    public init?(contentsOfFile path: String) {}
    public func pngData() -> Data? { return nil }
}

public final class UIDevice {
    public static let current = UIDevice()
    public var name: String { return "iPhone" }
}

public final class UIApplication {
    public static let shared = UIApplication()
    public var isIdleTimerDisabled = false
}
