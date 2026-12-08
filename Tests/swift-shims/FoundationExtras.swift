// Apple-only Foundation APIs missing from swift-corelibs-foundation (Linux type-check only).
import Foundation

extension URL {
    func startAccessingSecurityScopedResource() -> Bool { return true }
    func stopAccessingSecurityScopedResource() {}
}

final class NSFileCoordinator {
    init() {}
    struct ReadingOptions: OptionSet {
        let rawValue: UInt
        init(rawValue: UInt) { self.rawValue = rawValue }
    }
    func coordinate(readingItemAt url: URL, options: ReadingOptions, error outError: UnsafeMutablePointer<NSError?>?, byAccessor reader: (URL) -> Void) {}
}

// Networking and Keychain stand-ins (URLSession lives in FoundationNetworking on Linux, Security is Apple-only).
struct URLRequest {
    enum CachePolicy { case useProtocolCachePolicy, reloadIgnoringLocalCacheData }
    var url: URL?
    var cachePolicy: CachePolicy = .useProtocolCachePolicy
    var timeoutInterval: TimeInterval = 60
    var httpMethod: String?
    var httpBody: Data?
    init(url: URL) { self.url = url }
    mutating func setValue(_ value: String?, forHTTPHeaderField field: String) {}
}

class URLResponse {}

final class HTTPURLResponse: URLResponse {
    var statusCode: Int { return 200 }
}

final class URLSessionConfiguration {
    static var ephemeral: URLSessionConfiguration { return URLSessionConfiguration() }
    var timeoutIntervalForRequest: TimeInterval = 60
    var waitsForConnectivity = false
}

final class URLSessionDataTask {
    func resume() {}
}

final class URLSession {
    init(configuration: URLSessionConfiguration) {}
    func dataTask(with request: URLRequest, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        return URLSessionDataTask()
    }
}

enum RAKeychain {
    @discardableResult
    static func save(user: String, token: String) -> Bool { return true }
    static func load() -> (user: String, token: String)? { return nil }
    static func clear() {}
}
