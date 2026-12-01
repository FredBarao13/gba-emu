import Foundation
import UIKit

/// Result codes of the C bridge (GBAB_* in gbab.h).
struct BridgeError: LocalizedError {
    let code: Int32
    let context: String

    var errorDescription: String? {
        let detail: String
        switch code {
        case -1: detail = "argumento inválido"
        case -2: detail = "não foi possível carregar a ROM"
        case -3: detail = "operação indisponível neste momento"
        case -4: detail = "erro de leitura/gravação"
        case -5: detail = "código de cheat inválido"
        case -6: detail = "falha na conexão"
        case -7: detail = "um dos jogos já está em modo de link"
        default: detail = "erro \(code)"
        }
        return context.isEmpty ? detail : "\(context): \(detail)"
    }

    static let busy: Int32 = -7
    static let state: Int32 = -3
}

enum LinkStatus: Int32 {
    case none = 0
    case local = 1
    case netWaiting = 2
    case netConnected = 3
    case netLost = 4
}

/// One emulated console (one mGBA core + its thread). A thin Swift wrapper over the
/// C bridge; every call is thread-safe on the C side.
final class GBAEngine {
    static let width = 240
    static let height = 160

    private var handle: OpaquePointer?
    private var shutDown = false

    /// Called from the core thread; must not block. Set before `linkNetAttach`.
    var netSend: ((Data) -> Void)?

    init?() {
        guard let created = gbab_create() else { return nil }
        handle = created
    }

    deinit {
        shutdown()
    }

    /// The raw pointer for the audio callback. Nil after `shutdown`.
    var rawHandle: OpaquePointer? { return handle }

    func shutdown() {
        guard !shutDown, let h = handle else { return }
        shutDown = true
        handle = nil
        gbab_destroy(h)
    }

    // MARK: - Lifecycle

    func load(rom: URL, save: URL, bios: URL?) throws {
        guard let h = handle else { throw BridgeError(code: -3, context: "Carregar ROM") }
        let result: Int32
        if let bios = bios {
            result = gbab_load_rom(h, rom.path, save.path, bios.path)
        } else {
            result = gbab_load_rom(h, rom.path, save.path, nil)
        }
        if result != 0 { throw BridgeError(code: result, context: "Carregar ROM") }
    }

    func start() throws {
        guard let h = handle else { throw BridgeError(code: -3, context: "Iniciar") }
        let result = gbab_start(h)
        if result != 0 { throw BridgeError(code: result, context: "Iniciar") }
    }

    func setPaused(_ paused: Bool) {
        guard let h = handle else { return }
        gbab_set_paused(h, paused ? 1 : 0)
    }

    var isPaused: Bool {
        guard let h = handle else { return true }
        return gbab_is_paused(h) != 0
    }

    func reset() {
        guard let h = handle else { return }
        gbab_reset(h)
    }

    var resetCount: UInt32 {
        guard let h = handle else { return 0 }
        return gbab_reset_count(h)
    }

    /// Forces the battery save to the storage now.
    @discardableResult
    func flushSave() -> Bool {
        guard let h = handle else { return false }
        return gbab_flush_save(h) == 0
    }

    var gameTitle: String {
        guard let h = handle else { return "" }
        let capacity = 64
        var buffer = [CChar](repeating: 0, count: capacity)
        gbab_game_title(h, &buffer, capacity)
        return String(cString: buffer)
    }

    // MARK: - Video / audio

    /// Copies the newest frame (240x160, R,G,B,X) into `buffer`; returns a counter that
    /// changes with every new frame.
    func copyFrame(into buffer: inout [UInt32]) -> UInt32 {
        guard let h = handle, buffer.count >= GBAEngine.width * GBAEngine.height else { return 0 }
        return buffer.withUnsafeMutableBufferPointer { pointer in
            return gbab_copy_frame(h, pointer.baseAddress)
        }
    }

    /// When false this core is not paced by the audio callback (the "other" player of a
    /// local link).
    func setAudioActive(_ active: Bool) {
        guard let h = handle else { return }
        gbab_set_audio_active(h, active ? 1 : 0)
    }

    // MARK: - Input / speed

    func setKeys(_ keys: UInt32) {
        guard let h = handle else { return }
        gbab_set_keys(h, keys)
    }

    /// chord = key mask that soft-resets when held (0 = off), holdMs = hold time.
    func setSoftReset(chord: UInt32, holdMs: Int) {
        guard let h = handle else { return }
        gbab_set_soft_reset(h, chord, Int32(holdMs))
    }

    /// 1.0 = normal, > 1 = fast forward, 0 = unlimited.
    func setSpeed(_ multiplier: Float) {
        guard let h = handle else { return }
        gbab_set_speed(h, multiplier)
    }

    func setMuteWhenFastForward(_ mute: Bool) {
        guard let h = handle else { return }
        gbab_set_mute_when_ff(h, mute ? 1 : 0)
    }

    // MARK: - Save states

    func saveState(to url: URL) throws {
        guard let h = handle else { throw BridgeError(code: -3, context: "Salvar estado") }
        let result = gbab_state_save(h, url.path)
        if result != 0 { throw BridgeError(code: result, context: "Salvar estado") }
    }

    func loadState(from url: URL) throws {
        guard let h = handle else { throw BridgeError(code: -3, context: "Carregar estado") }
        let result = gbab_state_load(h, url.path)
        if result != 0 { throw BridgeError(code: result, context: "Carregar estado") }
    }

    // MARK: - Cheats

    /// Returns the cheat id used by the core.
    func addCheat(name: String, code: String, type: CheatType, enabled: Bool) throws -> Int32 {
        guard let h = handle else { throw BridgeError(code: -3, context: "Cheat") }
        let id = gbab_cheat_add(h, name, code, Int32(type.rawValue), enabled ? 1 : 0)
        if id < 0 { throw BridgeError(code: id, context: "Cheat \"\(name)\"") }
        return id
    }

    func setCheat(id: Int32, enabled: Bool) {
        guard let h = handle else { return }
        _ = gbab_cheat_set_enabled(h, id, enabled ? 1 : 0)
    }

    func removeCheat(id: Int32) {
        guard let h = handle else { return }
        _ = gbab_cheat_remove(h, id)
    }

    func clearCheats() {
        guard let h = handle else { return }
        gbab_cheat_clear(h)
    }

    // MARK: - Link: two games in this app

    static func linkLocal(_ a: GBAEngine, _ b: GBAEngine) -> Int32 {
        guard let ha = a.handle, let hb = b.handle else { return -3 }
        return gbab_link_local(ha, hb)
    }

    static func unlinkLocal(_ a: GBAEngine, _ b: GBAEngine?) {
        guard let ha = a.handle else { return }
        gbab_unlink_local(ha, b?.handle)
    }

    // MARK: - Link: another device

    private static let sendTrampoline: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int) -> Void = { context, bytes, length in
        guard let context = context, let bytes = bytes, length > 0 else { return }
        let engine = Unmanaged<GBAEngine>.fromOpaque(context).takeUnretainedValue()
        engine.netSend?(Data(bytes: bytes, count: length))
    }

    /// role: 0 = host (player 1 / master), 1 = guest (player 2 / slave).
    func linkNetAttach(role: Int) throws {
        guard let h = handle else { throw BridgeError(code: -3, context: "Link") }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = gbab_link_net_attach(h, Int32(role), GBAEngine.sendTrampoline, context)
        if result != 0 { throw BridgeError(code: result, context: "Link") }
    }

    func linkNetHello() {
        guard let h = handle else { return }
        gbab_link_net_hello(h)
    }

    func linkNetReceive(_ data: Data) {
        guard let h = handle, !data.isEmpty else { return }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            gbab_link_net_receive(h, base, data.count)
        }
    }

    func linkNetDetach() {
        guard let h = handle else { return }
        gbab_link_net_detach(h)
        netSend = nil
    }

    var linkStatus: LinkStatus {
        guard let h = handle else { return .none }
        return LinkStatus(rawValue: gbab_link_status(h)) ?? .none
    }
}

/// Builds images from the 240x160 R,G,B,X frames of the core.
enum FrameImage {
    static let colorSpace = CGColorSpaceCreateDeviceRGB()

    static func cgImage(from pixels: [UInt32]) -> CGImage? {
        let count = GBAEngine.width * GBAEngine.height
        guard pixels.count >= count else { return nil }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(width: GBAEngine.width, height: GBAEngine.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: GBAEngine.width * 4, space: colorSpace, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    static func pngData(from pixels: [UInt32]) -> Data? {
        guard let image = cgImage(from: pixels) else { return nil }
        return UIImage(cgImage: image).pngData()
    }
}
