import Foundation

// Search, sort and favorites filter of the home screen, as plain data so it can be tested on
// Linux (scripts/test_layout_linux.sh).

/// What the list is sorted by. Each key has a natural order (the one you get first); the arrow
/// button next to it reverses that order.
enum LibrarySortKey: String, CaseIterable, Identifiable {
    case lastPlayed
    case title
    case recentlyAdded
    case size

    var id: String { return rawValue }

    var label: String {
        switch self {
        case .lastPlayed: return "Último jogado"
        case .title: return "Nome"
        case .recentlyAdded: return "Adicionado"
        case .size: return "Tamanho"
        }
    }

    var needsSize: Bool {
        return self == .size
    }

    /// True when the natural order, read as values, goes up (A to Z). The others start with the
    /// biggest value first (newest, largest).
    var naturalIsAscending: Bool {
        return self == .title
    }

    /// The direction as shown by the arrow: up = values go up (A–Z, oldest, smallest).
    func isAscending(reversed: Bool) -> Bool {
        return naturalIsAscending != reversed
    }

    /// Words for the current direction, e.g. "A–Z" or "maior primeiro".
    func directionText(reversed: Bool) -> String {
        switch self {
        case .title: return reversed ? "Z–A" : "A–Z"
        case .lastPlayed: return reversed ? "mais antigo primeiro" : "mais recente primeiro"
        case .recentlyAdded: return reversed ? "mais antigo primeiro" : "mais novo primeiro"
        case .size: return reversed ? "menor primeiro" : "maior primeiro"
        }
    }

    /// Reads the value an earlier version saved ("titleDescending"...), so the player's choice survives the update.
    static func migrate(legacy raw: String) -> (key: LibrarySortKey, reversed: Bool)? {
        switch raw {
        case "lastPlayed": return (.lastPlayed, false)
        case "titleAscending": return (.title, false)
        case "titleDescending": return (.title, true)
        case "recentlyAdded": return (.recentlyAdded, false)
        case "sizeDescending": return (.size, false)
        case "sizeAscending": return (.size, true)
        default: return nil
        }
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
    static func apply(_ rows: [LibraryRow], search: String, key: LibrarySortKey, reversed: Bool,
                      favoritesFirst: Bool, favoritesOnly: Bool) -> [UUID] {
        var list = rows.filter { matches($0, search: search) }
        if favoritesOnly {
            list = list.filter { $0.isFavorite }
        }
        list.sort { a, b in
            if favoritesFirst && !favoritesOnly && a.isFavorite != b.isFavorite {
                return a.isFavorite
            }
            return isBefore(a, b, key: key, reversed: reversed)
        }
        return list.map { $0.id }
    }

    /// Same name: keep the order stable.
    private static func titleBefore(_ a: LibraryRow, _ b: LibraryRow) -> Bool {
        let result = compareTitles(a.title, b.title)
        if result != .orderedSame { return result == .orderedAscending }
        if a.addedAt != b.addedAt { return a.addedAt < b.addedAt }
        return a.id.uuidString < b.id.uuidString
    }

    /// `reversed` flips the main criterion only; games that tie on it stay in A–Z order, and
    /// games that were never played stay at the end.
    private static func isBefore(_ a: LibraryRow, _ b: LibraryRow, key: LibrarySortKey, reversed: Bool) -> Bool {
        switch key {
        case .lastPlayed:
            switch (a.lastPlayed, b.lastPlayed) {
            case let (x?, y?):
                if x != y { return reversed ? x < y : x > y }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            return titleBefore(a, b)
        case .title:
            let result = compareTitles(a.title, b.title)
            if result != .orderedSame {
                return reversed ? result == .orderedDescending : result == .orderedAscending
            }
            return titleBefore(a, b)
        case .recentlyAdded:
            if a.addedAt != b.addedAt { return reversed ? a.addedAt < b.addedAt : a.addedAt > b.addedAt }
            return titleBefore(a, b)
        case .size:
            if a.byteSize != b.byteSize { return reversed ? a.byteSize < b.byteSize : a.byteSize > b.byteSize }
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
