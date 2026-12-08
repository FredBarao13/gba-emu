import Foundation
import Combine

/// RetroAchievements for the game being played: the account, the game's progress, the pop-ups
/// and the list. The C layer (gbab_ra.h, rcheevos) does the achievement work; this class does the
/// network (URLSession), remembers the token (Keychain) and turns events into what the screens show.
///
/// Everything here runs on the main thread, except the three C callbacks, which copy what they
/// receive and hop to the main thread (or, for HTTP, start the request right away).
final class AchievementsManager: ObservableObject {
    static let shared = AchievementsManager()

    struct Account: Equatable {
        let username: String
        let displayName: String
        let avatarURL: URL?
        let score: Int
        let softcoreScore: Int
    }

    enum AccountState: Equatable {
        case signedOut
        case signingIn
        case signedIn(Account)
    }

    enum GameStatus: Equatable {
        case off            // not tracking (feature off, or no game)
        case needsLogin     // a game is running but nobody is signed in
        case loading        // signing in / fetching the achievements
        case ready
        case unknown        // the game is not in RetroAchievements
        case failed(String)
    }

    // MARK: - What the screens observe

    @Published private(set) var accountState: AccountState = .signedOut
    /// Why the last sign-in failed (nil when it did not).
    @Published private(set) var signInError: String?
    /// A token is saved but the sign-in is not active (for example: no network when the app opened).
    @Published private(set) var savedUser: String?
    /// The Keychain refused the token: the login lasts only until the app closes.
    @Published private(set) var keychainFailed = false

    @Published private(set) var gameStatus: GameStatus = .off
    @Published private(set) var summary: GameSummary?
    @Published private(set) var currentToast: AchievementToast?
    /// Unlocks are waiting to be sent: there is no connection to the server.
    @Published private(set) var offline = false
    /// Goes up whenever the list may have changed (an unlock, a new game).
    @Published private(set) var revision = 0

    var account: Account? {
        if case .signedIn(let account) = accountState { return account }
        return nil
    }

    var isSignedIn: Bool {
        return account != nil
    }

    // MARK: - Private state

    private let session: URLSession
    private let userAgent: String
    private let clientLock = NSLock()
    private var client: OpaquePointer?

    private var nextToken: UInt32 = 1
    private var loginHandlers: [UInt32: (RAResult, String?) -> Void] = [:]
    private var loadHandlers: [UInt32: (RAResult, String?) -> Void] = [:]

    private weak var engine: GBAEngine?
    private var romURL: URL?
    /// Goes up every time tracking stops. Events carry the value they were created under, so the
    /// ones from a previous game (still on their way to the main thread) are dropped.
    private let generationLock = NSLock()
    private var generationValue = 0
    fileprivate var gameGeneration: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generationValue
    }
    /// gbab_ra_load_game was called and the game has not been unloaded since.
    private var gameStarted = false
    private var idleTimer: Timer?

    private var queue = ToastQueue()
    private var toastTimer: DispatchWorkItem?
    private var toastShownAt = Date()
    private var nextToastID = 1

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        // "App/version (system)": the C layer adds "mGBA/version rcheevos/version" (RetroAchievements format).
        let os = ProcessInfo.processInfo.operatingSystemVersion
        userAgent = "GBAEmu/\(version) (iOS \(os.majorVersion).\(os.minorVersion))"
        // The Swift enums mirror the C constants.
        assert(RAResult.ok.rawValue == Int(GBAB_RA_OK))
        assert(RAResult.credentials.rawValue == Int(GBAB_RA_ERR_CREDENTIALS))
        assert(RAResult.unknownGame.rawValue == Int(GBAB_RA_ERR_UNKNOWN_GAME))
        assert(RAResult.aborted.rawValue == Int(GBAB_RA_ERR_ABORTED))
        assert(RAResult.other.rawValue == Int(GBAB_RA_ERR_OTHER))
    }

    // MARK: - Account

    /// Signs in with the password (used once: only the token the server returns is kept).
    func signIn(user: String, password: String) {
        let name = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard accountState == .signedOut else { return }
        guard !name.isEmpty, !password.isEmpty else {
            signInError = "Digite o usuário e a senha."
            return
        }
        guard let client = ensureClient() else {
            signInError = RAText.signInError(.other, message: nil, usedPassword: true)
            return
        }
        accountState = .signingIn
        signInError = nil
        let token = newToken()
        loginHandlers[token] = { [weak self] result, message in
            self?.finishLogin(result: result, message: message, usedPassword: true)
        }
        gbab_ra_login_password(client, name, password, token)
    }

    /// Signs in again with the token saved in the Keychain (at app start, or on "try again").
    @discardableResult
    func restoreSession() -> Bool {
        guard accountState == .signedOut, let saved = RAKeychain.load(), let client = ensureClient() else { return false }
        savedUser = saved.user
        accountState = .signingIn
        signInError = nil
        let token = newToken()
        loginHandlers[token] = { [weak self] result, message in
            self?.finishLogin(result: result, message: message, usedPassword: false)
        }
        gbab_ra_login_token(client, saved.user, saved.token, token)
        return true
    }

    func signOut() {
        let hadGame = engine != nil
        stopTracking()
        if let client = currentClient {
            gbab_ra_logout(client)
        }
        loginHandlers.removeAll()
        RAKeychain.clear()
        accountState = .signedOut
        savedUser = nil
        signInError = nil
        keychainFailed = false
        gameStatus = hadGame ? .needsLogin : .off
    }

    private func finishLogin(result: RAResult, message: String?, usedPassword: Bool) {
        var signedIn = false
        if result == .ok, let client = currentClient, let account = readAccount(client) {
            if usedPassword {
                keychainFailed = !RAKeychain.save(user: account.username, token: readToken(client))
            }
            accountState = .signedIn(account)
            savedUser = nil
            signInError = nil
            signedIn = true
        } else {
            accountState = .signedOut
            if result == .credentials {
                if !usedPassword {
                    RAKeychain.clear()      // the token is no longer valid
                }
                savedUser = nil
            }
            signInError = result == .ok
                ? RAText.signInError(.other, message: nil, usedPassword: usedPassword)
                : RAText.signInError(result, message: message, usedPassword: usedPassword)
        }
        // A game is already running and was waiting for this.
        if engine != nil && !gameStarted {
            if signedIn {
                startLoad()
            } else if result == .credentials || result == .aborted {
                gameStatus = .needsLogin
            } else {
                gameStatus = .failed(signInError ?? RAText.signInError(.other, message: nil, usedPassword: false))
            }
        }
    }

    private func readAccount(_ client: OpaquePointer) -> Account? {
        var info = GBABRAUser()
        guard gbab_ra_user_info(client, &info) != 0 else { return nil }
        return Account(username: cString(info.username),
                       displayName: cString(info.displayName),
                       avatarURL: urlOrNil(cString(info.avatarUrl)),
                       score: Int(info.score),
                       softcoreScore: Int(info.softcoreScore))
    }

    private func readToken(_ client: OpaquePointer) -> String {
        var info = GBABRAUser()
        guard gbab_ra_user_info(client, &info) != 0 else { return "" }
        return cString(info.token)
    }

    // MARK: - The game

    /// Starts tracking the game that is running. Safe to call again for another game.
    func beginGame(engine: GBAEngine, rom: URL) {
        stopTracking()
        self.engine = engine
        self.romURL = rom
        summary = nil
        offline = false
        switch accountState {
        case .signedIn:
            startLoad()
        case .signingIn:
            gameStatus = .loading       // started when the sign-in ends
        case .signedOut:
            resumeSignIn()
        }
    }

    /// Nobody is signed in: try the saved token, or ask the player to sign in.
    private func resumeSignIn() {
        guard RAKeychain.load() != nil else {
            gameStatus = .needsLogin
            return
        }
        gameStatus = .loading
        if !restoreSession() {
            gameStatus = .failed(RAText.signInError(.other, message: nil, usedPassword: false))
        }
    }

    /// "Try again" after a failure (no network, for example) while the game keeps running.
    func retry() {
        guard engine != nil, !gameStarted else { return }
        switch accountState {
        case .signedIn:
            startLoad()
        case .signingIn:
            break
        case .signedOut:
            resumeSignIn()
        }
    }

    /// Stops tracking, if `engine` is the game being tracked. Call it BEFORE the engine is shut down.
    func endGame(for engine: GBAEngine) {
        guard self.engine === engine else { return }
        stopTracking()
        self.engine = nil
        romURL = nil
        gameStatus = .off
        revision += 1
    }

    private func startLoad() {
        guard let engine = engine, let rom = romURL, let handle = engine.rawHandle, let client = currentClient else {
            gameStatus = .off
            return
        }
        gameStatus = .loading
        let generation = gameGeneration
        let token = newToken()
        loadHandlers[token] = { [weak self] result, message in
            self?.finishLoad(result: result, message: message, generation: generation)
        }
        let started = Int(gbab_ra_load_game(client, handle, rom.path, token))
        if started != Int(GBAB_RA_OK) {
            loadHandlers[token] = nil
            finishLoad(result: RAResult(code: started), message: nil, generation: generation)
            return
        }
        gameStarted = true
        startIdleTimer()
    }

    private func finishLoad(result: RAResult, message: String?, generation: Int) {
        guard generation == gameGeneration, engine != nil else { return }
        switch result {
        case .ok:
            refreshSummary()
            gameStatus = .ready
            revision += 1
            if let summary = summary {
                push(AchievementToast(id: newToastID(), style: .info, title: summary.title,
                                      subtitle: summary.progressText, points: 0, badgeURL: summary.badgeURL))
            }
        case .aborted:
            break
        case .unknownGame:
            unloadGame()
            summary = nil
            gameStatus = .unknown
            push(AchievementToast(id: newToastID(), style: .info, title: "RetroAchievements",
                                  subtitle: "Jogo não reconhecido", points: 0, badgeURL: nil))
        case .credentials:
            // The session expired while the game was loading.
            unloadGame()
            RAKeychain.clear()
            accountState = .signedOut
            savedUser = nil
            signInError = RAText.signInError(.credentials, message: nil, usedPassword: false)
            gameStatus = .needsLogin
        case .other:
            unloadGame()
            summary = nil
            gameStatus = .failed(RAText.loadError(.other, message: message))
            push(AchievementToast(id: newToastID(), style: .info, title: "Conquistas indisponíveis",
                                  subtitle: "Não foi possível falar com o RetroAchievements", points: 0, badgeURL: nil))
        }
    }

    /// Unloads the game from the C layer and forgets everything shown for it. Keeps the engine
    /// (so signing in again can resume tracking).
    private func stopTracking() {
        unloadGame()
        generationLock.lock()
        generationValue += 1
        generationLock.unlock()
        loadHandlers.removeAll()
        clearToasts()
        summary = nil
        offline = false
        revision += 1
    }

    /// Detaches the C layer from the game (the per-frame hook stops) and stops the idle timer.
    /// When this returns no more events are created for the game.
    private func unloadGame() {
        idleTimer?.invalidate()
        idleTimer = nil
        if gameStarted, let client = currentClient {
            gbab_ra_unload_game(client)
        }
        gameStarted = false
    }

    private func startIdleTimer() {
        idleTimer?.invalidate()
        // While the game is paused nothing else runs the server queue (the frame does it otherwise).
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, self.gameStarted, let client = self.currentClient else { return }
            gbab_ra_idle(client)
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func refreshSummary() {
        guard let client = currentClient else { return }
        var info = GBABRAGame()
        guard gbab_ra_game_info(client, &info) != 0 else {
            summary = nil
            return
        }
        summary = GameSummary(gameId: Int(info.gameId),
                              title: cString(info.title),
                              badgeURL: urlOrNil(cString(info.badgeUrl)),
                              total: Int(info.numAchievements),
                              unlocked: Int(info.numUnlocked),
                              unsupported: Int(info.numUnsupported),
                              pointsTotal: Int(info.pointsTotal),
                              pointsUnlocked: Int(info.pointsUnlocked))
    }

    // MARK: - The list

    /// The achievements of the running game, grouped for the list screen (empty when there is none).
    func loadSections() -> [AchievementSection] {
        guard gameStatus == .ready, let client = currentClient, let list = gbab_ra_list_create(client) else { return [] }
        defer { gbab_ra_list_destroy(list) }
        var entries: [(group: AchievementGroup, item: AchievementItem)] = []
        let buckets = gbab_ra_list_bucket_count(list)
        for bucket in 0..<buckets {
            let group = AchievementGroup(code: Int(gbab_ra_list_bucket_type(list, bucket)))
            let count = gbab_ra_list_item_count(list, bucket)
            for index in 0..<count {
                var raw = GBABRAAchievement()
                guard gbab_ra_list_get(list, bucket, index, &raw) != 0 else { continue }
                let item = AchievementItem(id: Int(raw.id),
                                           title: text(raw.title),
                                           detail: text(raw.description),
                                           points: Int(raw.points),
                                           badgeURL: urlOrNil(text(raw.badgeUrl)),
                                           lockedBadgeURL: urlOrNil(text(raw.badgeLockedUrl)),
                                           progress: text(raw.progress),
                                           percent: Double(raw.percent),
                                           rarity: Double(raw.rarity),
                                           unlockDate: raw.unlockTime > 0 ? Date(timeIntervalSince1970: TimeInterval(raw.unlockTime)) : nil,
                                           unlocked: raw.unlocked != 0,
                                           kind: AchievementKind(code: Int(raw.type)))
                entries.append((group, item))
            }
        }
        return AchievementSections.build(entries)
    }

    // MARK: - Rich presence

    /// What the player is doing in the game ("Chapter 3, 12 badges..."), as the game's own script
    /// describes it; nil when the game has none. RetroAchievements gets the same text by itself.
    func richPresence() -> String? {
        guard gameStatus == .ready, let client = currentClient else { return nil }
        var buffer = [CChar](repeating: 0, count: 256)
        guard gbab_ra_rich_presence(client, &buffer, buffer.count) != 0 else { return nil }
        let message = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return message.isEmpty ? nil : message
    }

    // MARK: - Events from the C layer

    fileprivate struct RAEvent {
        let generation: Int
        let type: Int
        let points: Int
        let title: String
        let detail: String
        let badge: String
        let message: String
    }

    fileprivate func handle(_ event: RAEvent) {
        // The game ended (or another one started) while this was on its way.
        guard engine != nil, event.generation == gameGeneration else { return }
        switch event.type {
        case Int(GBAB_RA_EVENT_ACHIEVEMENT):
            refreshSummary()
            revision += 1
            push(AchievementToast(id: newToastID(), style: .unlocked, title: event.title,
                                  subtitle: event.detail, points: event.points, badgeURL: urlOrNil(event.badge)))
        case Int(GBAB_RA_EVENT_GAME_COMPLETED):
            refreshSummary()
            revision += 1
            push(AchievementToast(id: newToastID(), style: .completed, title: "Todas as conquistas!",
                                  subtitle: event.title, points: 0, badgeURL: summary?.badgeURL))
        case Int(GBAB_RA_EVENT_SUBSET_COMPLETED):
            push(AchievementToast(id: newToastID(), style: .completed, title: "Conjunto completo!",
                                  subtitle: event.title, points: 0, badgeURL: nil))
        case Int(GBAB_RA_EVENT_SERVER_ERROR):
            push(AchievementToast(id: newToastID(), style: .info, title: RAText.serverError(event.message),
                                  subtitle: "", points: 0, badgeURL: nil))
        case Int(GBAB_RA_EVENT_DISCONNECTED):
            if !offline {
                offline = true
                push(AchievementToast(id: newToastID(), style: .info, title: "Sem conexão com o RetroAchievements",
                                      subtitle: "As conquistas serão enviadas quando a conexão voltar.", points: 0, badgeURL: nil))
            }
        case Int(GBAB_RA_EVENT_RECONNECTED):
            if offline {
                offline = false
                push(AchievementToast(id: newToastID(), style: .info, title: "Conexão restabelecida",
                                      subtitle: "As conquistas pendentes foram enviadas.", points: 0, badgeURL: nil))
            }
        default:
            break
        }
    }

    fileprivate func handleNotify(kind: Int, token: UInt32, result: RAResult, message: String?) {
        switch kind {
        case Int(GBAB_RA_NOTIFY_LOGIN):
            if let handler = loginHandlers.removeValue(forKey: token) {
                handler(result, message)
            }
        case Int(GBAB_RA_NOTIFY_LOAD_GAME):
            // An abort only comes from a load that was replaced; the C layer reuses one token slot,
            // so it can arrive carrying the token of the load that replaced it.
            if result == .aborted { return }
            if let handler = loadHandlers.removeValue(forKey: token) {
                handler(result, message)
            }
        default:
            break
        }
    }

    // MARK: - Pop-ups

    private func newToastID() -> Int {
        nextToastID += 1
        return nextToastID
    }

    private func push(_ toast: AchievementToast) {
        if queue.push(toast) {
            currentToast = queue.current
            toastShownAt = Date()
        }
        scheduleToastTimer()    // with others waiting, the one on screen leaves sooner
    }

    private func scheduleToastTimer() {
        toastTimer?.cancel()
        guard let current = queue.current else { return }
        let remaining = max(0.6, queue.duration(of: current) - Date().timeIntervalSince(toastShownAt))
        let work = DispatchWorkItem { [weak self] in
            self?.finishToast()
        }
        toastTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private func finishToast() {
        toastTimer = nil
        queue.finish()
        currentToast = queue.current
        if queue.current != nil {
            toastShownAt = Date()
            scheduleToastTimer()
        }
    }

    private func clearToasts() {
        toastTimer?.cancel()
        toastTimer = nil
        queue.clear()
        currentToast = nil
    }

    // MARK: - C client and network

    private var currentClient: OpaquePointer? {
        clientLock.lock()
        defer { clientLock.unlock() }
        return client
    }

    private func ensureClient() -> OpaquePointer? {
        clientLock.lock()
        defer { clientLock.unlock() }
        if let existing = client {
            return existing
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let created = gbab_ra_create(userAgent, { ctx, requestId, url, postData, contentType, agent in
            guard let ctx = ctx, let url = url else { return }
            let manager = Unmanaged<AchievementsManager>.fromOpaque(ctx).takeUnretainedValue()
            manager.perform(requestId: requestId, url: String(cString: url),
                            body: postData.map { String(cString: $0) },
                            contentType: contentType.map { String(cString: $0) },
                            agent: agent.map { String(cString: $0) })
        }, { ctx, event in
            guard let ctx = ctx, let event = event else { return }
            let manager = Unmanaged<AchievementsManager>.fromOpaque(ctx).takeUnretainedValue()
            let raw = event.pointee
            let copy = RAEvent(generation: manager.gameGeneration, type: Int(raw.type), points: Int(raw.points), title: text(raw.title),
                               detail: text(raw.description), badge: text(raw.badgeUrl), message: text(raw.message))
            DispatchQueue.main.async {
                manager.handle(copy)
            }
        }, { ctx, kind, token, result, message in
            guard let ctx = ctx else { return }
            let manager = Unmanaged<AchievementsManager>.fromOpaque(ctx).takeUnretainedValue()
            let detail = message.map { String(cString: $0) }
            DispatchQueue.main.async {
                manager.handleNotify(kind: Int(kind), token: token, result: RAResult(code: Int(result)), message: detail)
            }
        }, context)
        client = created
        return created
    }

    private func newToken() -> UInt32 {
        nextToken &+= 1
        return nextToken
    }

    /// Runs one request for the C layer. Never logs the body (the login's carries the password).
    fileprivate func perform(requestId: UInt32, url: String, body: String?, contentType: String?, agent: String?) {
        guard let target = URL(string: url) else {
            DispatchQueue.global().async { [weak self] in
                self?.complete(requestId, status: -1, body: "endereço inválido")
            }
            return
        }
        var request = URLRequest(url: target)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 25
        if let body = body {
            request.httpMethod = "POST"
            request.httpBody = Data(body.utf8)
            request.setValue(contentType ?? "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        request.setValue(agent ?? userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            if error == nil, let http = response as? HTTPURLResponse {
                self.complete(requestId, status: http.statusCode, body: String(decoding: data ?? Data(), as: UTF8.self))
            } else {
                self.complete(requestId, status: -1, body: error?.localizedDescription ?? "sem resposta")
            }
        }
        task.resume()
    }

    private func complete(_ requestId: UInt32, status: Int, body: String) {
        guard let client = currentClient else { return }
        body.withCString { pointer in
            gbab_ra_http_complete(client, requestId, Int32(status), pointer, body.utf8.count)
        }
    }
}

// MARK: - C strings

/// A text from the C layer (nil becomes empty).
private func text(_ pointer: UnsafePointer<CChar>?) -> String {
    guard let pointer = pointer else { return "" }
    return String(cString: pointer)
}

/// A fixed-size char array of a C struct (imported by Swift as a tuple) as a String.
private func cString<T>(_ tuple: T) -> String {
    var copy = tuple
    return withUnsafePointer(to: &copy) { pointer in
        pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
    }
}

private func urlOrNil(_ string: String) -> URL? {
    return string.isEmpty ? nil : URL(string: string)
}
