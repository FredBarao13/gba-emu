import Foundation

/// Reads the fixed header of a GBA cartridge (first 192 bytes).
struct ROMHeader {
    var title: String      // 12 ASCII characters at 0xA0
    var code: String       // 4 ASCII characters at 0xAC (e.g. "BPRE")
    var hasFixedByte: Bool // 0x96 at 0xB2, present in practically every GBA ROM

    static let size = 0xC0

    static func parse(_ data: Data) -> ROMHeader? {
        guard data.count >= size else { return nil }
        func ascii(_ start: Int, _ length: Int) -> String {
            let from = data.startIndex + start
            let bytes = data.subdata(in: from..<(from + length)).filter { $0 >= 0x20 && $0 < 0x7F }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
        let fixed = data[data.startIndex + 0xB2] == 0x96
        return ROMHeader(title: ascii(0xA0, 12), code: ascii(0xAC, 4), hasFixedByte: fixed)
    }

    /// "Pokémon FireRed (EUA)" for the games people usually play, nil otherwise.
    var knownName: String? {
        guard code.count == 4 else { return nil }
        let base = String(code.prefix(3))
        let names: [String: String] = [
            "BPR": "Pokémon FireRed",
            "BPG": "Pokémon LeafGreen",
            "BPE": "Pokémon Emerald",
            "AXV": "Pokémon Ruby",
            "AXP": "Pokémon Sapphire",
        ]
        guard let name = names[base] else { return nil }
        let regions: [Character: String] = [
            "E": "EUA", "J": "Japão", "P": "Europa", "D": "Alemanha",
            "F": "França", "I": "Itália", "S": "Espanha", "K": "Coreia",
        ]
        if let last = code.last, let region = regions[last] {
            return "\(name) (\(region))"
        }
        return name
    }
}
