import Foundation

// Search, sort and favorites filter of the home screen, as plain data so it can be tested on
// Linux (scripts/test_layout_linux.sh).

enum LibrarySort: String, CaseIterable, Identifiable {
    case lastPlayed
    case titleAscending
    case titleDescending
    case recentlyAdded
    case sizeDescending
    case sizeAscending

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .lastPlayed: return "Último jogado"
        case .titleAscending: return "Nome (A–Z)"
        case .titleDescending: return "Nome (Z–A)"
        case .recentlyAdded: return "Adicionado recentemente"
        case .sizeDescending: return "Tamanho (maior primeiro)"
        case .sizeAscending: return "Tamanho (menor primeiro)"
        }
    }

    var needsSize: Bool {
        return self == .sizeDescending || self == .sizeAscending
    }
}

/// What the home screen needs to know about one game to search and sort it.
struct LibraryRow: Equatable {
    var id: UUID
    var title: String
    /// Other names the search also matches (known game name, file name, cartridge code).
    var extraSearchText: [String]
    var lastPlayed: Date?
    var addedAt: Date
    var byteSize: Int64
    var isFavorite: Bool
}

enum LibraryQuery {
    /// Lower case, no accents: "Pokémon" matches "pokemon".
    static func normalize(_ text: String) -> String {
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every word typed must appear in the title or in one of the extra names.
    static func matches(_ row: LibraryRow, search: String) -> Bool {
        let words = normalize(search).split(whereSeparator: { $0 == " " }).map(String.init)
        if words.isEmpty { return true }
        let haystack = ([row.title] + row.extraSearchText).map(normalize).joined(separator: "\n")
        return words.allSatisfy { haystack.contains($0) }
    }

    private static func compareTitles(_ a: String, _ b: String) -> ComparisonResult {
        return a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
    }

    /// The ids in the order they should be shown.
    static func apply(_ rows: [LibraryRow], search: String, sort: LibrarySort,
                      favoritesFirst: Bool, favoritesOnly: Bool) -> [UUID] {
        var list = rows.filter { matches($0, search: search) }
        if favoritesOnly {
            list = list.filter { $0.isFavorite }
        }
        list.sort { a, b in
            if favoritesFirst && !favoritesOnly && a.isFavorite != b.isFavorite {
                return a.isFavorite
            }
            return isBefore(a, b, sort: sort)
        }
        return list.map { $0.id }
    }

    private static func titleBefore(_ a: LibraryRow, _ b: LibraryRow) -> Bool {
        let result = compareTitles(a.title, b.title)
        if result != .orderedSame { return result == .orderedAscending }
        // Same name: keep the order stable.
        if a.addedAt != b.addedAt { return a.addedAt < b.addedAt }
        return a.id.uuidString < b.id.uuidString
    }

    private static func isBefore(_ a: LibraryRow, _ b: LibraryRow, sort: LibrarySort) -> Bool {
        switch sort {
        case .lastPlayed:
            switch (a.lastPlayed, b.lastPlayed) {
            case let (x?, y?):
                if x != y { return x > y }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            return titleBefore(a, b)
        case .titleAscending:
            return titleBefore(a, b)
        case .titleDescending:
            let result = compareTitles(a.title, b.title)
            if result != .orderedSame { return result == .orderedDescending }
            return titleBefore(a, b)
        case .recentlyAdded:
            if a.addedAt != b.addedAt { return a.addedAt > b.addedAt }
            return titleBefore(a, b)
        case .sizeDescending:
            if a.byteSize != b.byteSize { return a.byteSize > b.byteSize }
            return titleBefore(a, b)
        case .sizeAscending:
            if a.byteSize != b.byteSize { return a.byteSize < b.byteSize }
            return titleBefore(a, b)
        }
    }
}

// MARK: - Cover cropping

/// Math of the "pick a picture for the cover" screen: the picture is shown under a fixed 3:2
/// window and can be dragged and zoomed, but never leaves an empty gap inside the window.
enum CoverCrop {
    /// Size of the saved cover.
    static let outputWidth: Double = 720
    static let outputHeight: Double = 480
    static let maxZoom: Double = 5

    /// Size of the crop window for a given width.
    static func windowSize(width: Double) -> (width: Double, height: Double) {
        return (width, width * 2.0 / 3.0)
    }

    /// Points per picture pixel at zoom 1: the picture just covers the window.
    static func baseScale(imageWidth: Double, imageHeight: Double, windowWidth: Double, windowHeight: Double) -> Double {
        guard imageWidth > 0, imageHeight > 0 else { return 1 }
        return max(windowWidth / imageWidth, windowHeight / imageHeight)
    }

    static func clampZoom(_ zoom: Double) -> Double {
        return min(maxZoom, max(1, zoom))
    }

    /// Keeps the picture covering the window. `offset` is how far the picture's center is from
    /// the window's center.
    static func clampOffset(_ offset: (x: Double, y: Double), imageWidth: Double, imageHeight: Double,
                            windowWidth: Double, windowHeight: Double, zoom: Double) -> (x: Double, y: Double) {
        let scale = baseScale(imageWidth: imageWidth, imageHeight: imageHeight, windowWidth: windowWidth, windowHeight: windowHeight) * clampZoom(zoom)
        let maxX = max(0, (imageWidth * scale - windowWidth) / 2)
        let maxY = max(0, (imageHeight * scale - windowHeight) / 2)
        return (min(maxX, max(-maxX, offset.x)), min(maxY, max(-maxY, offset.y)))
    }

    /// Where to draw the picture inside the output image (origin and size, in output pixels).
    static func drawRect(imageWidth: Double, imageHeight: Double, windowWidth: Double, windowHeight: Double,
                         zoom: Double, offset: (x: Double, y: Double)) -> (x: Double, y: Double, width: Double, height: Double) {
        let zoom = clampZoom(zoom)
        let clamped = clampOffset(offset, imageWidth: imageWidth, imageHeight: imageHeight,
                                  windowWidth: windowWidth, windowHeight: windowHeight, zoom: zoom)
        let scale = baseScale(imageWidth: imageWidth, imageHeight: imageHeight, windowWidth: windowWidth, windowHeight: windowHeight) * zoom
        let factor = outputWidth / windowWidth
        let width = imageWidth * scale * factor
        let height = imageHeight * scale * factor
        let x = (outputWidth - width) / 2 + clamped.x * factor
        let y = (outputHeight - height) / 2 + clamped.y * factor
        return (x, y, width, height)
    }
}
