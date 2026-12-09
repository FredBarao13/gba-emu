// Stand-in for the `Key` bits that Settings.swift defines in the app (Settings.swift needs
// Combine, which does not exist on Linux). Same values as the GBAB_KEY_* constants.
enum Key {
    static let a: UInt32 = 1 << 0
    static let b: UInt32 = 1 << 1
    static let select: UInt32 = 1 << 2
    static let start: UInt32 = 1 << 3
    static let right: UInt32 = 1 << 4
    static let left: UInt32 = 1 << 5
    static let up: UInt32 = 1 << 6
    static let down: UInt32 = 1 << 7
    static let r: UInt32 = 1 << 8
    static let l: UInt32 = 1 << 9
}
