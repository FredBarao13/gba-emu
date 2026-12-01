// Minimal stand-in for Apple's Combine, only for type-checking the app on Linux.
import Foundation

public protocol Publisher {
    associatedtype Output
    associatedtype Failure: Error
}

public final class AnyCancellable {
    public init() {}
    public func cancel() {}
}

public final class ObservableObjectPublisher: Publisher {
    public typealias Output = Void
    public typealias Failure = Never
    public init() {}
    public func send() {}
    public func sink(receiveValue: @escaping (Void) -> Void) -> AnyCancellable { return AnyCancellable() }
}

public protocol ObservableObject: AnyObject {
    var objectWillChange: ObservableObjectPublisher { get }
}

extension ObservableObject {
    public var objectWillChange: ObservableObjectPublisher { return ObservableObjectPublisher() }
}

@propertyWrapper
public struct Published<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
