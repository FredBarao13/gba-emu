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
