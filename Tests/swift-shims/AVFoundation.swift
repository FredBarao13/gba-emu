// Minimal stand-in for AVFoundation / CoreAudio types used by AudioOutput (Linux type-check only).
import Foundation

public typealias OSStatus = Int32
public let noErr: OSStatus = 0
public typealias AVAudioFrameCount = UInt32

public struct AudioTimeStamp {}
public struct AudioBuffer {
    public var mNumberChannels: UInt32 = 0
    public var mDataByteSize: UInt32 = 0
    public var mData: UnsafeMutableRawPointer? = nil
}
public struct AudioBufferList {
    public var mNumberBuffers: UInt32 = 0
    public var mBuffers = AudioBuffer()
}
public struct UnsafeMutableAudioBufferListPointer {
    public init(_ p: UnsafeMutablePointer<AudioBufferList>) {}
    public var count: Int { return 0 }
    public subscript(index: Int) -> AudioBuffer { return AudioBuffer() }
}

public enum AVAudioCommonFormat: UInt { case otherFormat = 0, pcmFormatFloat32 = 1 }

public class AVAudioFormat {
    public var sampleRate: Double { return 48000 }
    public init?(commonFormat: AVAudioCommonFormat, sampleRate: Double, channels: UInt32, interleaved: Bool) {}
}

public class AVAudioNode {}
public class AVAudioOutputNode: AVAudioNode {
    public func outputFormat(forBus bus: Int) -> AVAudioFormat { return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)! }
}
public class AVAudioMixerNode: AVAudioNode {}

public typealias AVAudioSourceNodeRenderBlock = (UnsafeMutablePointer<ObjCBool>, UnsafePointer<AudioTimeStamp>, AVAudioFrameCount, UnsafeMutablePointer<AudioBufferList>) -> OSStatus

public class AVAudioSourceNode: AVAudioNode {
    public init(format: AVAudioFormat, renderBlock: @escaping AVAudioSourceNodeRenderBlock) {}
}

public class AVAudioEngine {
    public init() {}
    public var outputNode: AVAudioOutputNode { return AVAudioOutputNode() }
    public var mainMixerNode: AVAudioMixerNode { return AVAudioMixerNode() }
    public var isRunning: Bool { return false }
    public func attach(_ node: AVAudioNode) {}
    public func detach(_ node: AVAudioNode) {}
    public func connect(_ node1: AVAudioNode, to node2: AVAudioNode, format: AVAudioFormat?) {}
    public func start() throws {}
    public func stop() {}
}

public class AVAudioSession {
    public static func sharedInstance() -> AVAudioSession { return AVAudioSession() }
    public struct Category: Hashable {
        public static let ambient = Category()
        public static let playback = Category()
    }
    public struct Mode: Hashable {
        public static let `default` = Mode()
    }
    public struct CategoryOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }
    public struct SetActiveOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let notifyOthersOnDeactivation = SetActiveOptions(rawValue: 1)
    }
    public enum InterruptionType: UInt { case began = 1, ended = 0 }
    public static let interruptionNotification = Notification.Name("AVAudioSessionInterruptionNotification")
    public static let mediaServicesWereResetNotification = Notification.Name("AVAudioSessionMediaServicesWereResetNotification")
    public func setCategory(_ category: Category, mode: Mode, options: CategoryOptions) throws {}
    public func setActive(_ active: Bool) throws {}
    public func setActive(_ active: Bool, options: SetActiveOptions) throws {}
}

public let AVAudioSessionInterruptionTypeKey = "AVAudioSessionInterruptionTypeKey"

extension Notification.Name {
    public static let AVAudioEngineConfigurationChange = Notification.Name("AVAudioEngineConfigurationChangeNotification")
}
