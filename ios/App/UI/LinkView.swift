import SwiftUI

/// Link cable: trade or battle with a second game inside this app (two games, or two saves of
/// the same game), or with another device over Bluetooth / local Wi-Fi.
struct LinkView: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var library: GameLibrary
    @ObservedObject var transport: LinkTransport
    let closeMenu: () -> Void

    @State private var partnerGameID: UUID?
    @State private var partnerProfile = ""
    @State private var showNewProfile = false
    @State private var newProfileName = ""
    @State private var errorText: String?
    @State private var searchingAs: LinkTransport.Role = .host

    init(session: EmulatorSession, closeMenu: @escaping () -> Void) {
        self.session = session
        self.closeMenu = closeMenu
        _library = ObservedObject(wrappedValue: session.library)
        _transport = ObservedObject(wrappedValue: session.transport)
    }

    var body: some View {
        List {
            selfLinkSection
            netLinkSection
            Section {
                Text("Ordem certa: 1) conecte aqui; 2) nos dois jogos, entrem na sala do Cabo Link (Centro Pokémon, andar de cima); 3) fale com a atendente. Quem cria a sala (ou o jogo 1) é o jogador 1, o líder da sala.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Como usar")
            }
        }
        .navigationTitle("Link")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: prepareDefaults)
        .alert("Novo save para o jogador 2", isPresented: $showNewProfile) {
            TextField("Nome do save", text: $newProfileName)
            if canCopyProgress {
                Button("Criar com o progresso do jogo 1") {
                    createProfile(copyProgress: true)
                }
                Button("Criar vazio (começa do zero)") {
                    createProfile(copyProgress: false)
                }
            } else {
                Button("Criar") {
                    createProfile(copyProgress: false)
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if canCopyProgress {
                Text("\"Com o progresso\" copia o save atual do jogo 1 para o novo: o novo save começa no mesmo ponto do jogo, com o mesmo treinador e as mesmas coisas. \"Vazio\" começa um jogo do zero. Depois de criado, os dois saves são independentes.")
            } else {
                Text("O save novo começa vazio. Para jogar com um save que você já tem, importe o arquivo .sav em Tela inicial > Saves. (Copiar o progresso do jogo 1 só é possível quando o jogador 2 usa o mesmo jogo.)")
            }
        }
    }

    // MARK: - Two games in this app

    private var partnerGame: GameEntry? {
        return library.games.first { $0.id == partnerGameID }
    }

    private func sameAsPlayerOne(_ game: GameEntry, _ profile: String) -> Bool {
        return game.saveURL(profile: profile).standardizedFileURL == session.primary.saveURL.standardizedFileURL
    }

    private func saveLabel(_ profile: String) -> String {
        return profile.isEmpty ? "Save principal" : profile
    }

    @ViewBuilder
    private var selfLinkSection: some View {
        Section {
            switch session.linkMode {
            case .selfLink:
                if let other = session.partner {
                    LabeledContent("Jogo 1", value: session.primary.displayName)
                    LabeledContent("Jogo 2", value: other.displayName)
                }
                Button {
                    session.switchPlayer()
                    closeMenu()
                } label: {
                    Label(session.viewingPartner ? "Voltar para o jogo 1" : "Ir para o jogo 2", systemImage: "arrow.left.arrow.right")
                }
                Button(role: .destructive) {
                    session.stopSelfLink()
                } label: {
                    Label("Desconectar os dois jogos", systemImage: "link.badge.plus")
                }
            case .net:
                Text("Desconecte o link com o outro aparelho para usar dois jogos aqui.")
                    .foregroundStyle(.secondary)
            case .none:
                if library.games.isEmpty {
                    Text("Importe uma ROM para usar este recurso.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Jogo do jogador 2", selection: $partnerGameID) {
                        ForEach(library.games) { game in
                            Text(game.title).tag(Optional(game.id))
                        }
                    }
                    .onChange(of: partnerGameID) { _ in
                        chooseFreeProfile()
                    }

                    if let game = partnerGame {
                        Picker("Save do jogador 2", selection: $partnerProfile) {
                            ForEach([""] + game.profiles, id: \.self) { profile in
                                Text(saveLabel(profile) + (sameAsPlayerOne(game, profile) ? " (em uso no jogo 1)" : ""))
                                    .tag(profile)
                            }
                        }
                        Button {
                            newProfileName = ""
                            showNewProfile = true
                        } label: {
                            Label("Criar novo save para este jogo", systemImage: "plus.circle")
                        }
                        if sameAsPlayerOne(game, partnerProfile) {
                            Text("O jogador 2 precisa de um save diferente do jogo 1. Para trocar entre dois saves do mesmo jogo, crie um novo save acima.")
                                .font(.footnote)
                                .foregroundColor(.orange)
                        }
                        Button {
                            connectSelf(game)
                        } label: {
                            Label("Conectar os dois jogos", systemImage: "link")
                        }
                        .disabled(sameAsPlayerOne(game, partnerProfile))
                    }
                    if let errorText = errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
        } header: {
            Text("Conectar comigo mesmo")
        } footer: {
            Text("Troque entre jogos diferentes (por exemplo FireRed e Emerald) ou entre dois saves do mesmo jogo. Os dois jogos rodam neste aparelho; o botão J1/J2 no topo da tela alterna qual deles você vê e controla.")
        }
    }

    private func prepareDefaults() {
        if partnerGameID == nil {
            partnerGameID = library.games.first { $0.id == session.primary.game.id }?.id ?? library.games.first?.id
        }
        chooseFreeProfile()
    }

    /// Picks a save of the chosen game that is not the one player 1 is using.
    private func chooseFreeProfile() {
        guard let game = partnerGame else { return }
        let options = [""] + game.profiles
        if let free = options.first(where: { !sameAsPlayerOne(game, $0) }) {
            partnerProfile = free
        } else {
            partnerProfile = ""
        }
    }

    /// The progress of player 1 can only be copied into a save of the same game (same cartridge code).
    private var canCopyProgress: Bool {
        guard let game = partnerGame else { return false }
        return game.code == session.primary.game.code
    }

    private func createProfile(copyProgress: Bool) {
        guard let game = partnerGame else { return }
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if copyProgress && canCopyProgress {
            // The running game keeps its save in memory-mapped storage: write it out first so the
            // copy is exactly what the game has now.
            session.primary.engine.flushSave()
            do {
                let created = try library.addProfile(game.id, name: name, copyingProgressFrom: session.primary.saveURL)
                partnerProfile = created
                errorText = nil
            } catch {
                errorText = error.localizedDescription
            }
            return
        }
        if let created = library.addProfile(game.id, name: name) {
            partnerProfile = created
            errorText = nil
        } else {
            errorText = "Já existe um save com esse nome."
        }
    }

    private func connectSelf(_ game: GameEntry) {
        errorText = nil
        do {
            try session.startSelfLink(partnerGame: game, partnerProfile: partnerProfile)
            closeMenu()
        } catch let error as BridgeError where error.code == BridgeError.busy {
            errorText = "Um dos jogos já está dentro da sala do Cabo Link. Saia da sala (volte ao mapa), conecte aqui e só então entre de novo."
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: - Another device

    @ViewBuilder
    private var netLinkSection: some View {
        Section {
            switch session.linkMode {
            case .net:
                LabeledContent("Conectado a", value: connectedName)
                LabeledContent("Estado", value: session.netStatus == .netConnected ? "Link ativo" : "Aguardando o outro jogo")
                Button(role: .destructive) {
                    session.stopNetLink()
                } label: {
                    Label("Desconectar", systemImage: "xmark.circle")
                }
            case .selfLink:
                Text("Desconecte os dois jogos deste aparelho para usar outro aparelho.")
                    .foregroundStyle(.secondary)
            case .none:
                if case .idle = transport.state {
                    Button {
                        searchingAs = .host
                        session.beginNetSearch(role: .host)
                    } label: {
                        Label("Criar sala (jogador 1)", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button {
                        searchingAs = .guest
                        session.beginNetSearch(role: .guest)
                    } label: {
                        Label("Entrar em uma sala (jogador 2)", systemImage: "magnifyingglass")
                    }
                } else {
                    searchingContent
                }
            }
        } header: {
            Text("Outro aparelho (Bluetooth / Wi-Fi)")
        } footer: {
            Text("Os dois aparelhos precisam estar com o app aberto, perto um do outro, com Bluetooth e Wi-Fi ligados. Na primeira vez, o iOS pede permissão para acessar a rede local: permita. Durante o link, o jogo não pode ser pausado nem acelerado.")
        }
    }

    @ViewBuilder
    private var searchingContent: some View {
        switch transport.state {
        case .waiting:
            HStack(spacing: 10) {
                ProgressView()
                Text(searchingAs == .host ? "Aguardando o outro aparelho entrar na sala…" : "Procurando salas por perto…")
            }
            if searchingAs == .guest {
                ForEach(transport.foundHosts) { host in
                    Button {
                        transport.invite(host)
                    } label: {
                        Label(host.peer.displayName, systemImage: "iphone")
                    }
                }
            }
        case .connecting(let name):
            HStack(spacing: 10) {
                ProgressView()
                Text("Conectando a \(name)…")
            }
        case .connected(let name):
            Text("Conectado a \(name).")
        case .failed(let message):
            Text(message)
                .foregroundColor(.red)
        case .idle:
            EmptyView()
        }
        Button(role: .cancel) {
            session.stopNetLink()
        } label: {
            Label("Cancelar", systemImage: "xmark")
        }
    }

    private var connectedName: String {
        if case .connected(let name) = transport.state {
            return name
        }
        return "—"
    }
}
