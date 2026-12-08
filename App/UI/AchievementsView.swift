import SwiftUI

// RetroAchievements screens: the settings page (account + switch), the list of the running
// game's achievements, and the pop-up shown over the game.

// MARK: - Settings page

/// The "Conquistas" page of Ajustes (sections only: the caller wraps them in a Form).
struct AchievementsSettingsPage: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject private var manager = AchievementsManager.shared
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        accountSection
            .onAppear {
                manager.restoreSession()
            }
        trackingSection
        aboutSection
    }

    // MARK: Account

    @ViewBuilder
    private var accountSection: some View {
        switch manager.accountState {
        case .signedIn(let account):
            Section {
                HStack(spacing: 12) {
                    avatar(account.avatarURL)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.displayName.isEmpty ? account.username : account.displayName)
                            .font(.headline)
                        Text("Softcore: \(RAText.points(account.softcoreScore))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("Hardcore: \(RAText.points(account.score))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Button(role: .destructive) {
                    manager.signOut()
                } label: {
                    Label("Sair da conta", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } header: {
                Text("Conta do RetroAchievements")
            } footer: {
                if manager.keychainFailed {
                    Text("O iOS não deixou guardar o acesso no Keychain: você continua conectado até fechar o app e vai precisar entrar de novo depois.")
                } else {
                    Text("O app guarda só um código de acesso no Keychain do iPhone. A senha não é guardada.")
                }
            }
        case .signingIn:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Entrando…")
                }
            } header: {
                Text("Conta do RetroAchievements")
            }
        case .signedOut:
            Section {
                if let saved = manager.savedUser {
                    Label("Conta salva: \(saved)", systemImage: "person.crop.circle")
                    Button {
                        manager.restoreSession()
                    } label: {
                        Label("Reconectar", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        manager.signOut()
                    } label: {
                        Label("Esquecer esta conta", systemImage: "person.crop.circle.badge.xmark")
                    }
                } else {
                    TextField("Usuário", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Senha", text: $password)
                        .textContentType(.password)
                    Button {
                        signIn()
                    } label: {
                        Label("Entrar", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                }
                if let error = manager.signInError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Conta do RetroAchievements")
            } footer: {
                Text("Use o mesmo usuário e senha de retroachievements.org. A senha serve só para entrar: o app não a guarda, só o código de acesso que o site devolve.")
            }
        }
    }

    private func signIn() {
        let name = username
        let secret = password
        password = ""       // the password is not kept in the screen's state either
        manager.signIn(user: name, password: secret)
    }

    private func avatar(_ url: URL?) -> some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
    }

    // MARK: Switch

    private var trackingSection: some View {
        Section {
            Toggle(isOn: $settings.achievementsEnabled) {
                Label("Conquistas nos jogos", systemImage: "trophy")
            }
            if settings.achievementsEnabled, manager.gameStatus != .off {
                HStack {
                    Text("Jogo atual")
                    Spacer()
                    Text(statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        } footer: {
            Text("Ligado e com a conta conectada, o jogo que você abre é reconhecido pelo RetroAchievements e as conquistas aparecem na tela.")
        }
    }

    private var statusText: String {
        switch manager.gameStatus {
        case .off: return ""
        case .needsLogin: return "Entre na conta"
        case .loading: return "Carregando…"
        case .ready:
            if let summary = manager.summary {
                return "\(summary.unlocked)/\(summary.total)"
            }
            return "Pronto"
        case .unknown: return "Jogo não reconhecido"
        case .failed: return "Sem conexão"
        }
    }

    private var aboutSection: some View {
        Section {
            Label("Modo softcore: save states, cheats e avanço rápido continuam funcionando.", systemImage: "checkmark.circle")
            Label("Os pontos valem no seu perfil, mas não entram no ranking hardcore (que chega numa versão futura).", systemImage: "info.circle")
            Label("O seu perfil no RetroAchievements mostra o que você está jogando (presença rica), quando o jogo tem isso.", systemImage: "person.wave.2")
            Label("Os placares do site só funcionam no modo hardcore, por isso ainda não estão aqui.", systemImage: "list.number")
            Label("Títulos e descrições vêm do RetroAchievements, geralmente em inglês.", systemImage: "globe")
            Label("ROMs modificadas (hacks, traduções) costumam não ser reconhecidas.", systemImage: "questionmark.circle")
        } header: {
            Text("Como funciona")
        }
        .font(.footnote)
    }
}

// MARK: - The list

/// The achievements of the game that is running (opened from the game menu).
struct AchievementsListView: View {
    @ObservedObject private var manager = AchievementsManager.shared
    @State private var sections: [AchievementSection] = []

    var body: some View {
        List {
            content
        }
        .navigationTitle("Conquistas")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onChange(of: manager.revision) { _ in reload() }
        .onChange(of: manager.gameStatus) { _ in reload() }
    }

    @ViewBuilder
    private var content: some View {
        switch manager.gameStatus {
        case .ready:
            if let summary = manager.summary {
                header(summary)
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { item in
                        AchievementRow(item: item)
                    }
                } header: {
                    HStack {
                        Text(section.title)
                        Spacer()
                        Text("\(section.items.count) · \(RAText.points(section.totalPoints))")
                            .textCase(nil)
                    }
                }
            }
        case .loading:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Carregando conquistas…")
                }
            }
        case .needsLogin:
            message("Entre na sua conta em Ajustes > Conquistas para ver as conquistas deste jogo.", icon: "person.crop.circle.badge.exclamationmark")
        case .unknown:
            message(RAText.loadError(.unknownGame, message: nil), icon: "questionmark.circle")
        case .failed(let text):
            Section {
                Label(text, systemImage: "wifi.exclamationmark")
                Button {
                    manager.retry()
                } label: {
                    Label("Tentar de novo", systemImage: "arrow.clockwise")
                }
            }
        case .off:
            message("As conquistas estão desligadas. Ligue em Ajustes > Conquistas e abra o jogo de novo.", icon: "trophy")
        }
    }

    private func message(_ text: String, icon: String) -> some View {
        Section {
            Label(text, systemImage: icon)
                .font(.subheadline)
        }
    }

    private func header(_ summary: GameSummary) -> some View {
        Section {
            HStack(spacing: 12) {
                achievementBadge(summary.badgeURL, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.title)
                        .font(.headline)
                    Text(summary.progressText)
                        .font(.subheadline)
                    if summary.total > 0 {
                        Text(summary.pointsText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if summary.total > 0 {
                ProgressView(value: summary.fraction)
            }
            // The game's own description of what the player is doing (updates while it plays).
            TimelineView(.periodic(from: Date(), by: 2)) { _ in
                if let presence = manager.richPresence() {
                    Label(presence, systemImage: "gamecontroller")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if summary.isComplete {
                Label("Todas as conquistas!", systemImage: "star.circle.fill")
                    .foregroundStyle(.orange)
            }
            if manager.offline {
                Label("Sem conexão: as conquistas serão enviadas quando voltar.", systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("Modo softcore")
        }
    }

    private func reload() {
        sections = manager.loadSections()
    }
}

private func achievementBadge(_ url: URL?, size: CGFloat) -> some View {
    AsyncImage(url: url) { image in
        image.resizable().scaledToFit()
    } placeholder: {
        Color.secondary.opacity(0.18)
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: size * 0.16))
}

struct AchievementRow: View {
    let item: AchievementItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            achievementBadge(item.shownBadgeURL, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 6)
                    Text(item.pointsText)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.18)))
                }
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if item.hasProgress {
                    ProgressView(value: min(100, max(0, item.percent)), total: 100)
                    Text(item.progress)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if let label = item.kind.label {
                        Text(label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                    if let rarity = item.rarityText {
                        Text(rarity)
                    }
                    if let date = item.unlockDate {
                        Text(date, style: .date)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .opacity(item.unlocked ? 1 : 0.85)
        .padding(.vertical, 2)
    }
}

// MARK: - Pop-up over the game

/// Drawn over the game; never takes touches.
struct AchievementToastOverlay: View {
    @ObservedObject private var manager = AchievementsManager.shared

    var body: some View {
        VStack {
            if let toast = manager.currentToast {
                AchievementToastView(toast: toast)
                    .id(toast.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.top, 6)
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: manager.currentToast)
    }
}

struct AchievementToastView: View {
    let toast: AchievementToast

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                if !toast.subtitle.isEmpty {
                    Text(toast.subtitle)
                        .font(.caption)
                        .lineLimit(2)
                        .opacity(0.85)
                }
            }
            if toast.points > 0 {
                Text("+\(toast.points)")
                    .font(.footnote.weight(.heavy))
                    .foregroundColor(accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.86)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.65), lineWidth: 1))
        .foregroundColor(.white)
    }

    private var accent: Color {
        switch toast.style {
        case .unlocked: return .yellow
        case .completed: return .orange
        case .info: return .white
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let url = toast.badgeURL {
            achievementBadge(url, size: 40)
        } else {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundColor(accent)
                .frame(width: 40, height: 40)
        }
    }

    private var symbol: String {
        switch toast.style {
        case .unlocked: return "trophy.fill"
        case .completed: return "star.circle.fill"
        case .info: return "info.circle.fill"
        }
    }
}
