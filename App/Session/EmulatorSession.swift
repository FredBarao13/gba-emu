import Foundation
import UIKit
import Combine

/// How the running game is connected to another one.
enum SessionLink: Equatable {
    case none
    case selfLink   // two games running inside this app
    case net        // another device (Bluetooth / Wi-Fi)
}

/// A game + save file + the core that runs them.
struct PlayerSlot {
    let engine: GBAEngine
    let game: GameEntry
    let profile: String

    var baseName: String { return game.baseName(profile: profile) }
    var saveURL: URL { return game.saveURL(profile: profile) }
    var displayName: String {
        return profile.isEmpty ? game.title : "\(game.title) · \(profile)"
    }
}

enum PendingConfirmation: Equatable {
    case quickLoad(slot: Int)
    case softReset
}

enum SessionError: LocalizedError {
    case engineUnavailable
    case sameSave
    case alreadyLinked
    case notAvailableWhileLinked

    var errorDescription: String? {
        switch self {
        case .engineUnavailable:
            return "Não foi possível iniciar o emulador."
        case .sameSave:
            return "Os dois jogadores não podem usar o mesmo save. Escolha outro jogo ou crie outro save para o jogador 2."
        case .alreadyLinked:
            return "Já existe um link ativo. Desconecte primeiro."
        case .notAvailableWhileLinked:
            return "Esta função não está disponível durante um link."
        }
    }
}

/// Everything that happens while a game is open: the emulator core(s), audio, input,
/// fast forward, cheats, save states, link, and keeping the progress safe on disk.
///
/// All methods must be called on the main thread (SwiftUI, timers, controller and
/// transport callbacks already are).
final class EmulatorSession: ObservableObject, Identifiable {
    let id = UUID()
    let library: GameLibrary
    let settings: SettingsStore
    let audio = AudioOutput()
    let transport = LinkTransport()

    /// The game that was opened from the home screen (player 1).
    let primary: PlayerSlot

    /// Player 2 while two games of this app are linked together.
    @Published private(set) var partner: PlayerSlot?
    @Published private(set) var viewingPartner = false
    @Published private(set) var linkMode: SessionLink = .none
    @Published private(set) var netStatus: LinkStatus = .none
    @Published private(set) var ffActive = false
    @Published private(set) var userPaused = false
    @Published private(set) var cheats: [CheatItem] = []
    @Published private(set) var cheatErrors: [UUID: String] = [:]
    @Published private(set) var toast: String?
    @Published private(set) var resumedAutomatically = false
    /// Set when a controller button asked for the game menu; the screen opens it and clears this.
    @Published var menuRequested = false
    /// A question waiting for the player's answer (shown as an alert over the game).
    @Published private(set) var pendingConfirmation: PendingConfirmation?

    /// Alert shown by the screen.
    @Published var errorMessage: String?

    // MARK: - Private state

    private var closed = false
    private var menuOpen = false
    private var phaseActive = true
    private var backgrounded = false
    private var audioInterrupted = false

    private var touchKeys: UInt32 = 0
    private var controllerKeys: UInt32 = 0
    private var controllerTurbo: UInt32 = 0
    private var turboPhase = false
    private var turboTimer: Timer?
    private var controllerActions: Set<ControllerAction> = []

    private var cheatIDs: [UUID: Int32] = [:]
    private var netRole: LinkTransport.Role = .host

    private var heartbeat: Timer?
    private var tick = 0
    private var lastResetCount: UInt32 = 0
    private var lastPersist = Date.distantPast
    private var toastWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var settingsObserver: AnyCancellable?
    /// RetroAchievements tracking is on for this session's game (see updateAchievements).
    private var achievementsOn = false

    // Last values sent to the core, so that moving an unrelated slider does not interrupt it.
    private var appliedSpeed: Float = -1
    private var appliedSpeedEngine: ObjectIdentifier?
    private var appliedChord: UInt32 = .max
    private var appliedHoldMs = -1
    private var appliedMute: Bool?
    private var appliedSilentSwitch: Bool
    private var appliedFFMode: FastForwardMode

    private static let flushEveryTicks = 80        // 20 s
    private static let autoStateEveryTicks = 480   // 120 s

    // MARK: - Start

    /// `resume`: continue from the automatic resume point when it is safe (see StateStore).
    init(game: GameEntry, profile: String, library: GameLibrary, settings: SettingsStore, resume: Bool) throws {
        AppPaths.ensureDirectories()
        guard let engine = GBAEngine() else { throw SessionError.engineUnavailable }
        self.library = library
        self.settings = settings
        self.primary = PlayerSlot(engine: engine, game: game, profile: profile)
        self.appliedSilentSwitch = settings.respectSilentSwitch
        self.appliedFFMode = settings.ffMode
        self.cheats = CheatStore.load(for: game)

        do {
            // Decided before the core touches the file (see StateStore.autoStateIsUsable).
            let store = StateStore(baseName: primary.baseName)
            let canResume = resume && settings.autoResume && store.autoStateIsUsable(saveURL: primary.saveURL)

            try configure(primary)
            try engine.start()

            audio.respectSilentSwitch = settings.respectSilentSwitch
            audio.setHandle(engine.rawHandle)
            audio.onInterruption = { [weak self] began in
                self?.audioInterruptionChanged(began)
            }
            audio.start()

            applyStoredCheats()

            if canResume {
                do {
                    try engine.loadState(from: store.autoURL)
                    resumedAutomatically = true
                } catch {
                    store.deleteAutoState()
                }
            }
        } catch {
            engine.shutdown()
            throw error
        }

        library.markPlayed(game.id)
        lastResetCount = engine.resetCount
        UIApplication.shared.isIdleTimerDisabled = true
        startHeartbeat()
        setupControllers()
        observeSettings()
        updateAchievements()
        if resumedAutomatically {
            showToast("Continuando de onde você parou")
        }
    }

    deinit {
        close()
    }

    /// Backup of the save, load the ROM, configure the core. Used for both players.
    private func configure(_ slot: PlayerSlot) throws {
        SaveBackups.snapshot(saveURL: slot.saveURL, baseName: slot.baseName, reason: "ao-abrir")
        try slot.engine.load(rom: slot.game.romURL, save: slot.saveURL, bios: AppPaths.biosFile)
        slot.engine.setSoftReset(chord: settings.softResetCombo.mask, holdMs: holdMilliseconds)
        slot.engine.setMuteWhenFastForward(settings.muteWhileFF)
    }

    private var holdMilliseconds: Int {
        return settings.softResetHoldMilliseconds
    }

    // MARK: - The player on screen

    var activeSlot: PlayerSlot {
        if viewingPartner, let other = partner {
            return other
        }
        return primary
    }

    /// For the screen's display link.
    func copyFrame(into buffer: inout [UInt32]) -> UInt32 {
        return activeSlot.engine.copyFrame(into: &buffer)
    }

    // MARK: - Pause

    var isEffectivelyPaused: Bool {
        return userPaused || menuOpen || !phaseActive || audioInterrupted
    }

    func togglePause() {
        guard linkMode != .net else {
            showToast("Não é possível pausar durante o link com outro aparelho")
            return
        }
        userPaused.toggle()
        updatePause()
    }

    /// The menu and the other panels pause the game while they are open.
    func setMenuOpen(_ open: Bool) {
        menuOpen = open
        updatePause()
    }

    private func updatePause() {
        guard !closed else { return }
        var pause = isEffectivelyPaused
        // Pausing one side of a link between two devices would drop the link.
        if linkMode == .net && !backgrounded {
            pause = false
        }
        primary.engine.setPaused(pause)
        partner?.engine.setPaused(pause)
    }

    private func audioInterruptionChanged(_ began: Bool) {
        audioInterrupted = began
        updatePause()
    }

    // MARK: - App lifecycle

    /// The app is no longer in the foreground (notification, app switcher, home...). Everything
    /// the player did is written to disk right here, synchronously, so nothing depends on the
    /// app being allowed to run afterwards.
    func appLeftForeground(background: Bool) {
        guard !closed else { return }
        phaseActive = false
        if background {
            backgrounded = true
        }
        updatePause()
        if Date().timeIntervalSince(lastPersist) > 1 {
            persistProgress()
        }
    }

    func appBecameActive() {
        guard !closed else { return }
        phaseActive = true
        backgrounded = false
        audio.ensureRunning()
        updatePause()
    }

    /// Flushes the battery saves to storage and writes the resume point.
    func persistProgress() {
        guard !closed else { return }
        lastPersist = Date()
        primary.engine.flushSave()
        partner?.engine.flushSave()
        if linkMode == .none {
            _ = writeAutoState()
        }
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.heartbeatTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    private func heartbeatTick() {
        guard !closed else { return }
        tick += 1

        // Soft reset done by the button chord (inside the core's own watcher thread).
        let resets = primary.engine.resetCount + (partner?.engine.resetCount ?? 0)
        if resets != lastResetCount {
            if resets > lastResetCount {
                showToast("Soft reset")
            }
            lastResetCount = resets
        }

        if linkMode == .net {
            let status = primary.engine.linkStatus
            if status != netStatus {
                netStatus = status
                if status == .netConnected {
                    showToast("Link ativo: entre na sala do Cabo Link")
                }
            }
            if status == .netLost {
                stopNetLink()
                showToast("O link com o outro aparelho terminou")
            }
        }

        if tick % EmulatorSession.flushEveryTicks == 0 {
            primary.engine.flushSave()
            partner?.engine.flushSave()
        }
        if tick % EmulatorSession.autoStateEveryTicks == 0 && !ffActive && !isEffectivelyPaused {
            _ = writeAutoState()
        }
    }

    // MARK: - Toast

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.toast = nil
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    // MARK: - Input

    /// Keys held on the on-screen controls.
    func setTouchKeys(_ keys: UInt32) {
        touchKeys = keys
        applyKeys()
    }

    private func applyKeys() {
        var keys = touchKeys | controllerKeys
        if controllerTurbo != 0 && turboPhase {
            keys |= controllerTurbo
        }
        // A real D-pad cannot press opposite directions at once.
        if keys & (Key.left | Key.right) == (Key.left | Key.right) {
            keys &= ~(Key.left | Key.right)
        }
        if keys & (Key.up | Key.down) == (Key.up | Key.down) {
            keys &= ~(Key.up | Key.down)
        }
        activeSlot.engine.setKeys(keys)
    }

    // MARK: - Copy the current progress to another save

    /// Whether the running game's progress can be copied over another save right now.
    var canCopyProgress: Bool {
        return linkMode == .none && !closed
    }

    /// Writes the running game's current progress over another save of the same game
    /// ("" = main save). The old content of that save is backed up first.
    func copyProgress(toProfile profile: String) throws {
        guard canCopyProgress else {
            throw SaveOpsError.failed("desconecte o link antes")
        }
        guard profile != primary.profile else {
            throw SaveOpsError.sameSave
        }
        // The battery save lives in memory until it is flushed to the .sav file.
        primary.engine.flushSave()
        try library.replaceSave(primary.game.id, profile: profile, from: primary.saveURL)
        showToast("Progresso copiado")
    }

    // MARK: - Soft reset

    /// Same as the button chord: RAM is cleared, the battery save is kept.
    func softReset() {
        guard !closed else { return }
        activeSlot.engine.reset()
        lastResetCount = primary.engine.resetCount + (partner?.engine.resetCount ?? 0)
        showToast("Soft reset")
    }

    // MARK: - Fast forward

    var fastForwardAllowed: Bool {
        return linkMode != .net
    }

    /// Press / release of the on-screen button or the controller button.
    func fastForwardPress(_ pressed: Bool) {
        guard fastForwardAllowed else {
            if pressed {
                showToast("Avanço rápido indisponível durante o link com outro aparelho")
            }
            return
        }
        switch settings.ffMode {
        case .toggle:
            if pressed {
                setFastForward(!ffActive)
            }
        case .hold:
            setFastForward(pressed)
        }
    }

    func setFastForward(_ on: Bool) {
        let target = on && fastForwardAllowed
        guard ffActive != target else { return }
        ffActive = target
        applySpeed()
    }

    private func applySpeed() {
        guard !closed else { return }
        let target: Float = (ffActive && fastForwardAllowed) ? settings.effectiveFFSpeed : 1.0
        let engine = activeSlot.engine
        let identity = ObjectIdentifier(engine)
        if target == appliedSpeed && appliedSpeedEngine == identity {
            return
        }
        appliedSpeed = target
        appliedSpeedEngine = identity
        engine.setSpeed(target)
    }

    // MARK: - Settings changes while playing

    private func observeSettings() {
        settingsObserver = settings.objectWillChange.sink { [weak self] _ in
            // objectWillChange fires before the new value is stored.
            DispatchQueue.main.async { [weak self] in
                self?.settingsChanged()
            }
        }
    }

    /// Starts or stops the RetroAchievements tracking of this game to match the setting.
    private func updateAchievements() {
        guard !closed else { return }
        let wanted = settings.achievementsEnabled
        guard wanted != achievementsOn else { return }
        achievementsOn = wanted
        if wanted {
            AchievementsManager.shared.beginGame(engine: primary.engine, rom: primary.game.romURL)
        } else {
            AchievementsManager.shared.endGame(for: primary.engine)
        }
    }

    private func settingsChanged() {
        guard !closed else { return }
        updateAchievements()
        if settings.ffMode != appliedFFMode {
            appliedFFMode = settings.ffMode
            if ffActive {
                ffActive = false
            }
        }
        let chord = settings.softResetCombo.mask
        let hold = holdMilliseconds
        if chord != appliedChord || hold != appliedHoldMs {
            appliedChord = chord
            appliedHoldMs = hold
            primary.engine.setSoftReset(chord: chord, holdMs: hold)
            partner?.engine.setSoftReset(chord: chord, holdMs: hold)
        }
        if appliedMute != settings.muteWhileFF {
            appliedMute = settings.muteWhileFF
            primary.engine.setMuteWhenFastForward(settings.muteWhileFF)
            partner?.engine.setMuteWhenFastForward(settings.muteWhileFF)
        }
        if appliedSilentSwitch != settings.respectSilentSwitch {
            appliedSilentSwitch = settings.respectSilentSwitch
            audio.respectSilentSwitch = settings.respectSilentSwitch
            audio.refreshSession()
        }
        // A different FF speed while FF is on, or FF turned off by the mode change.
        applySpeed()
    }

    // MARK: - Cheats

    private func applyStoredCheats() {
        for item in cheats {
            _ = applyToCore(item)
        }
    }

    /// Adds the cheat to the core. Returns the core's id or nil (the error is recorded).
    private func applyToCore(_ item: CheatItem) -> Int32? {
        do {
            let coreID = try primary.engine.addCheat(name: item.name, code: item.code, type: item.type, enabled: item.enabled)
            cheatIDs[item.id] = coreID
            cheatErrors[item.id] = nil
            return coreID
        } catch {
            cheatErrors[item.id] = "Código inválido para o formato escolhido."
            return nil
        }
    }

    private func persistCheats() {
        CheatStore.save(cheats, for: primary.game)
    }

    /// Returns an error message, or nil when the cheat was added.
    func addCheat(name: String, code: String, type: CheatType) -> String? {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else { return "Digite o código." }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = CheatItem(name: cleanName.isEmpty ? "Cheat" : cleanName, code: cleanCode, type: type, enabled: true)
        guard applyToCore(item) != nil else {
            cheatErrors[item.id] = nil
            return "Código inválido. Confira o formato (por exemplo 82003184 0001) e o tipo escolhido."
        }
        cheats.append(item)
        persistCheats()
        return nil
    }

    /// Replaces an existing cheat. The old one stays untouched if the new code is invalid.
    func updateCheat(_ item: CheatItem) -> String? {
        let cleanCode = item.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else { return "Digite o código." }
        guard let index = cheats.firstIndex(where: { $0.id == item.id }) else { return "Cheat não encontrado." }
        var updated = item
        updated.code = cleanCode
        if updated.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.name = "Cheat"
        }
        let oldCoreID = cheatIDs[item.id]
        guard applyToCore(updated) != nil else {
            // applyToCore replaced nothing on failure, but flagged an error for the old entry.
            cheatErrors[item.id] = nil
            return "Código inválido. Confira o formato e o tipo escolhido."
        }
        if let old = oldCoreID {
            primary.engine.removeCheat(id: old)
        }
        cheats[index] = updated
        persistCheats()
        return nil
    }

    func deleteCheat(_ id: UUID) {
        if let coreID = cheatIDs[id] {
            primary.engine.removeCheat(id: coreID)
        }
        cheatIDs[id] = nil
        cheatErrors[id] = nil
        cheats.removeAll { $0.id == id }
        persistCheats()
    }

    func setCheat(_ id: UUID, enabled: Bool) {
        guard let index = cheats.firstIndex(where: { $0.id == id }) else { return }
        cheats[index].enabled = enabled
        if let coreID = cheatIDs[id] {
            primary.engine.setCheat(id: coreID, enabled: enabled)
        } else if applyToCore(cheats[index]) == nil {
            cheats[index].enabled = false
        }
        persistCheats()
    }

    // MARK: - Save states

    var stateStore: StateStore {
        return StateStore(baseName: primary.baseName)
    }

    /// Saves the current moment in slot 1...10.
    @discardableResult
    func saveState(slot: Int) -> Bool {
        guard !closed else { return false }
        guard linkMode == .none else {
            errorMessage = SessionError.notAvailableWhileLinked.localizedDescription
            return false
        }
        guard (1...StateStore.slotCount).contains(slot) else { return false }
        let store = stateStore
        store.ensureDirectory()
        let temporary = store.directory.appendingPathComponent("slot\(slot).tmp")
        try? FileManager.default.removeItem(at: temporary)
        do {
            try primary.engine.saveState(to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            errorMessage = error.localizedDescription
            return false
        }
        guard installFile(temporary, at: store.stateURL(slot: slot)) else {
            errorMessage = "Não foi possível gravar o estado no slot \(slot)."
            return false
        }
        if let png = currentFramePNG() {
            store.writeThumbnail(png, slot: slot)
        }
        showToast("Estado salvo no slot \(slot)")
        return true
    }

    /// Loads slot 1...10. A state also holds the game's own save at that moment, so the
    /// save is restored too; the current one is backed up first.
    @discardableResult
    func loadState(slot: Int) -> Bool {
        guard !closed else { return false }
        guard linkMode == .none else {
            errorMessage = SessionError.notAvailableWhileLinked.localizedDescription
            return false
        }
        let url = stateStore.stateURL(slot: slot)
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "O slot \(slot) está vazio."
            return false
        }
        primary.engine.flushSave()
        SaveBackups.snapshot(saveURL: primary.saveURL, baseName: primary.baseName, reason: "antes-do-estado-\(slot)")
        do {
            try primary.engine.loadState(from: url)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        // Keep the resume point consistent with the save that was just restored.
        _ = writeAutoState()
        showToast("Estado \(slot) carregado")
        return true
    }

    func deleteState(slot: Int) {
        stateStore.delete(slot: slot)
    }

    // MARK: - Quick save / quick load / confirmations (on-screen buttons)

    /// Saves in the slot chosen in Settings (fixed, or rotating through the first slots).
    func quickSave() {
        guard !closed else { return }
        guard linkMode == .none else {
            showToast("Save rápido indisponível durante o link")
            return
        }
        let slot = QuickSlots.saveSlot(rotating: settings.quickSaveRotating,
                                       fixedSlot: settings.quickSaveSlot,
                                       poolSize: settings.quickRotationSlots,
                                       existing: stateStore.existingSlotDates())
        saveState(slot: slot)
    }

    /// Loads the slot chosen in Settings (fixed, or the most recent one), asking first unless
    /// the player turned the question off.
    func requestQuickLoad() {
        guard !closed else { return }
        guard linkMode == .none else {
            showToast("Carregar rápido indisponível durante o link")
            return
        }
        let existing = stateStore.existingSlotDates()
        guard let slot = QuickSlots.loadSlot(mostRecent: settings.quickLoadMostRecent,
                                             fixedSlot: settings.quickLoadSlot,
                                             existing: existing) else {
            if settings.quickLoadMostRecent {
                showToast("Nenhum estado salvo para carregar")
            } else {
                showToast("O slot \(QuickSlots.clamp(settings.quickLoadSlot)) está vazio")
            }
            return
        }
        if settings.quickLoadConfirm {
            askConfirmation(.quickLoad(slot: slot))
        } else {
            loadState(slot: slot)
        }
    }

    /// The on-screen Soft reset button (the button chord does not ask).
    func requestSoftReset() {
        guard !closed else { return }
        if settings.softResetButtonConfirm {
            askConfirmation(.softReset)
        } else {
            softReset()
        }
    }

    private func askConfirmation(_ confirmation: PendingConfirmation) {
        pendingConfirmation = confirmation
        // The game waits while the question is on screen.
        setMenuOpen(true)
    }

    func resolveConfirmation(accepted: Bool) {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        setMenuOpen(false)
        guard accepted else { return }
        switch pending {
        case .quickLoad(let slot):
            loadState(slot: slot)
        case .softReset:
            softReset()
        }
    }

    /// Writes the resume point. It is only used on the next launch if the .sav is still exactly
    /// what it is now, so it can never roll back progress the player saved in the game.
    @discardableResult
    private func writeAutoState() -> Bool {
        guard !closed, linkMode == .none, settings.autoResume else { return false }
        let slot = primary
        let store = StateStore(baseName: slot.baseName)
        store.ensureDirectory()
        let temporary = store.directory.appendingPathComponent("auto.tmp")

        // The game may write its save at the very moment of the capture; if the file changed
        // while the state was taken, try once more.
        for _ in 0..<2 {
            try? FileManager.default.removeItem(at: temporary)
            slot.engine.flushSave()
            let before = StateStore.signature(of: slot.saveURL)
            do {
                try slot.engine.saveState(to: temporary)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                return false
            }
            slot.engine.flushSave()
            let after = StateStore.signature(of: slot.saveURL)
            if before == after {
                guard installFile(temporary, at: store.autoURL) else { return false }
                store.writeAutoSignature(after)
                return true
            }
        }
        try? FileManager.default.removeItem(at: temporary)
        store.deleteAutoState()
        return false
    }

    private func installFile(_ temporary: URL, at destination: URL) -> Bool {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: temporary.path))?[.size] as? NSNumber
        guard let bytes = size?.intValue, bytes > 0 else {
            try? fm.removeItem(at: temporary)
            return false
        }
        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try fm.moveItem(at: temporary, to: destination)
            }
            return true
        } catch {
            try? fm.removeItem(at: temporary)
            return false
        }
    }

    private func currentFramePNG() -> Data? {
        var pixels = [UInt32](repeating: 0, count: GBAEngine.width * GBAEngine.height)
        _ = primary.engine.copyFrame(into: &pixels)
        guard pixels.contains(where: { $0 & 0x00FF_FFFF != 0 }) else { return nil }
        return FrameImage.pngData(from: pixels)
    }

    // MARK: - Link: two games of this app

    var isLinked: Bool {
        return linkMode != .none
    }

    /// Starts the second game (player 2) and connects both with a virtual cable.
    /// Both games must be outside the Cable Club when this is called.
    func startSelfLink(partnerGame: GameEntry, partnerProfile: String) throws {
        guard !closed else { return }
        guard linkMode == .none else { throw SessionError.alreadyLinked }
        let sameSave = partnerGame.saveURL(profile: partnerProfile).standardizedFileURL == primary.saveURL.standardizedFileURL
        if sameSave {
            throw SessionError.sameSave
        }
        guard let engine = GBAEngine() else { throw SessionError.engineUnavailable }
        let slot = PlayerSlot(engine: engine, game: partnerGame, profile: partnerProfile)
        do {
            try configure(slot)
            // Player 2 is held to player 1's clock by the cable, not by the audio clock.
            engine.setAudioActive(false)
            try engine.start()
            let result = GBAEngine.linkLocal(primary.engine, engine)
            if result != 0 {
                throw BridgeError(code: result, context: "Link")
            }
        } catch {
            engine.shutdown()
            throw error
        }
        partner = slot
        linkMode = .selfLink
        viewingPartner = false
        userPaused = false
        updatePause()
        showToast("Link ativo: use J1/J2 para alternar entre os jogos")
    }

    /// Disconnects the cable and closes player 2 (its save is flushed first).
    func stopSelfLink() {
        guard linkMode == .selfLink, let other = partner else { return }
        if viewingPartner {
            other.engine.setKeys(0)
            other.engine.setAudioActive(false)
            audio.setHandle(primary.engine.rawHandle)
            primary.engine.setAudioActive(true)
            viewingPartner = false
        }
        GBAEngine.unlinkLocal(primary.engine, other.engine)
        other.engine.flushSave()
        other.engine.shutdown()
        partner = nil
        linkMode = .none
        appliedSpeedEngine = nil
        applyKeys()
        applySpeed()
        updatePause()
        showToast("Link encerrado")
    }

    /// Shows the other player's screen and sends the controls / audio to it.
    func switchPlayer() {
        guard linkMode == .selfLink, let other = partner, !closed else { return }
        let from = viewingPartner ? other : primary
        let to = viewingPartner ? primary : other
        from.engine.setKeys(0)
        // The clock moves with the player on screen: old player off the audio clock, audio
        // source switched, new player on it.
        from.engine.setAudioActive(false)
        audio.setHandle(to.engine.rawHandle)
        to.engine.setAudioActive(true)
        viewingPartner.toggle()
        appliedSpeedEngine = nil
        applyKeys()
        applySpeed()
        showToast("Jogo \(viewingPartner ? 2 : 1): \(activeSlot.displayName)")
    }

    // MARK: - Link: another device

    /// Starts looking for / waiting for another device. The game keeps running normally
    /// until the devices are connected.
    func beginNetSearch(role: LinkTransport.Role) {
        guard !closed, linkMode == .none else { return }
        netRole = role
        transport.onConnected = { [weak self] in
            self?.transportConnected()
        }
        transport.onDisconnected = { [weak self] in
            self?.transportDisconnected()
        }
        transport.start(as: role)
    }

    private func transportConnected() {
        guard !closed, linkMode == .none else { return }
        let engine = primary.engine
        let link = transport
        engine.netSend = { [weak link] data in
            link?.send(data)
        }
        transport.onData = { [weak engine] data in
            engine?.linkNetReceive(data)
        }
        do {
            try engine.linkNetAttach(role: netRole == .host ? 0 : 1)
        } catch {
            engine.netSend = nil
            transport.onData = nil
            transport.stop()
            errorMessage = error.localizedDescription
            return
        }
        engine.linkNetHello()
        linkMode = .net
        netStatus = .netWaiting
        userPaused = false
        setFastForward(false)
        updatePause()
        showToast("Conectado! Agora entrem na sala do Cabo Link nos dois aparelhos")
    }

    private func transportDisconnected() {
        guard !closed, linkMode == .net else { return }
        stopNetLink()
        showToast("O link com o outro aparelho terminou")
    }

    /// Leaves the link (or stops searching). Safe to call at any time.
    func stopNetLink() {
        if linkMode == .net {
            primary.engine.linkNetDetach()
            linkMode = .none
            netStatus = .none
            appliedSpeedEngine = nil
            applySpeed()
        }
        transport.onData = nil
        transport.stop()
        updatePause()
    }

    // MARK: - Game controllers

    private func setupControllers() {
        let hub = ControllerHub.shared
        hub.start()
        hub.onHeldChanged = { [weak self] held in
            self?.controllerHeldChanged(held)
        }
        // The stick mode can be set per game (and changed from the game menu while playing).
        hub.analogConfig = { [weak self] in
            guard let self = self else { return AnalogConfig.standard }
            return self.settings.analogConfig(forGame: self.primary.game.stem)
        }
        // A controller that was already holding buttons when the game opened.
        controllerHeldChanged(hub.held)
    }

    private func controllerHeldChanged(_ held: Set<PhysicalButton>) {
        guard !closed else { return }
        let result = ControllerHub.shared.mapping.resolve(held)
        controllerKeys = result.keys
        controllerTurbo = result.turbo
        updateTurboTimer()
        applyKeys()

        let newlyPressed = result.actions.subtracting(controllerActions)
        let released = controllerActions.subtracting(result.actions)
        controllerActions = result.actions

        if newlyPressed.contains(.fastForward) {
            fastForwardPress(true)
        }
        if released.contains(.fastForward) {
            fastForwardPress(false)
        }
        // The menu is a one-shot action; while it is open the game is paused and the sheet is
        // in front, so presses meant for the game do nothing.
        guard !menuOpen else { return }
        for action in newlyPressed where action.isOneShot {
            switch action {
            case .menu: menuRequested = true
            case .quickSave: quickSave()
            case .quickLoad: requestQuickLoad()
            case .softReset: requestSoftReset()
            default: break
            }
        }
    }

    /// Turbo A / B from the controller: press and release 30 times a second while held.
    private func updateTurboTimer() {
        if controllerTurbo != 0 {
            guard turboTimer == nil else { return }
            turboPhase = true
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                guard let self = self, !self.closed else { return }
                self.turboPhase.toggle()
                self.applyKeys()
            }
            RunLoop.main.add(timer, forMode: .common)
            turboTimer = timer
        } else {
            turboTimer?.invalidate()
            turboTimer = nil
            turboPhase = false
        }
    }

    // MARK: - Closing

    private func saveCover() {
        if let png = currentFramePNG() {
            library.saveCover(png, for: primary.game)
        }
    }

    /// Writes everything to disk and shuts the cores down. Called when the player leaves the
    /// game; also runs if the session is released.
    func close() {
        guard !closed else { return }
        if linkMode == .selfLink {
            stopSelfLink()
        }
        stopNetLink()
        saveCover()
        primary.engine.flushSave()
        _ = writeAutoState()

        closed = true
        // Before the core is destroyed: the achievements hook lives on the core's thread.
        AchievementsManager.shared.endGame(for: primary.engine)
        heartbeat?.invalidate()
        heartbeat = nil
        toastWork?.cancel()
        toastWork = nil
        settingsObserver = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        ControllerHub.shared.detachHandlers()
        turboTimer?.invalidate()
        turboTimer = nil
        transport.onConnected = nil
        transport.onDisconnected = nil
        // The audio thread must never see a destroyed core.
        audio.onInterruption = nil
        audio.setHandle(nil)
        audio.stop()
        primary.engine.shutdown()
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
