import Foundation

/// Which save-state slot the quick buttons use. Plain Foundation so it can be tested on Linux.
enum QuickSlots {
    /// Same as StateStore.slotCount.
    static let slotCount = 10

    static func clamp(_ slot: Int) -> Int {
        return min(max(slot, 1), slotCount)
    }

    /// Slot for "save quickly".
    /// - Fixed: always the slot chosen in Settings.
    /// - Rotating: the first empty slot among 1...poolSize; when all are used, the oldest one.
    ///   Slots above poolSize are never touched, so states kept there stay safe.
    /// `existing` maps each used slot to the date it was written.
    static func saveSlot(rotating: Bool, fixedSlot: Int, poolSize: Int, existing: [Int: Date]) -> Int {
        guard rotating else { return clamp(fixedSlot) }
        let pool = min(max(poolSize, 2), slotCount)
        for slot in 1...pool where existing[slot] == nil {
            return slot
        }
        var oldest = 1
        for slot in 1...pool {
            let candidate = existing[slot] ?? Date.distantPast
            let best = existing[oldest] ?? Date.distantPast
            if candidate < best { oldest = slot }
        }
        return oldest
    }

    /// Slot for "load quickly": the one chosen in Settings, or the most recently written of all
    /// slots. nil when that slot is empty (or no slot is used at all).
    static func loadSlot(mostRecent: Bool, fixedSlot: Int, existing: [Int: Date]) -> Int? {
        if mostRecent {
            var best: Int?
            for slot in 1...slotCount {
                guard let date = existing[slot] else { continue }
                if let current = best, let currentDate = existing[current], date <= currentDate { continue }
                best = slot
            }
            return best
        }
        let slot = clamp(fixedSlot)
        return existing[slot] != nil ? slot : nil
    }
}
