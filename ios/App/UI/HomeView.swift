import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Home screen: every imported game stays here until the player removes it.
struct HomeView: View {
    @ObservedObject var library: GameLibrary
    @ObservedObject var settings: SettingsStore

    @Environment(\.scenePhase) private var scenePhase
    @State private var session: EmulatorSession?
    @State private var showImporter = false
    @State private var importing = false
    @State private var alertMessage: String?
    @State private var renaming: GameEntry?
    @State private var renameText = ""
    @State private var removing: GameEntry?
    @State private var managingSaves: GameEntry?
    @State private var showSettings = false
    @State private var search = ""
    @State private var coverTarget: GameEntry?
    @State private var showCoverPicker = false
    @State private var coverPick: PhotosPickerItem?
    @State private var cropRequest: CropRequest?

    /// A picture picked from the photo library, waiting to be cropped into a cover.
    private struct CropRequest: Identifiable {
        let id = UUID()
        let game: GameEntry
        let image: UIImage
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 16)]

    var body: some View {
        NavigationStack {
            ZStack {
                if library.games.isEmpty {
                    emptyState
                } else {
                    libraryContent
                        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar jogo")
                }
                if importing {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        ProgressView("Importando…")
                            .padding(20)
                            .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
                    }
                }
            }
            .navigationTitle("Meus jogos")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Ajustes")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if !library.games.isEmpty {
                        Button {
                            settings.libraryFavoritesOnly.toggle()
                        } label: {
                            Image(systemName: settings.libraryFavoritesOnly ? "star.fill" : "star")
                                .foregroundColor(settings.libraryFavoritesOnly ? .yellow : .accentColor)
                        }
                        .accessibilityLabel(settings.libraryFavoritesOnly ? "Mostrar todos os jogos" : "Mostrar só os favoritos")
                        Menu {
                            Section("Ordenar por") {
                                ForEach(LibrarySortKey.allCases) { key in
                                    sortButton(key)
                                }
                            }
                            Section {
                                Button {
                                    settings.librarySortReversed.toggle()
                                } label: {
                                    Label("Inverter a ordem", systemImage: "arrow.up.arrow.down")
                                }
                                Toggle("Favoritos primeiro", isOn: $settings.libraryFavoritesFirst)
                            }
                        } label: {
                            Image(systemName: settings.librarySortKey.isAscending(reversed: settings.librarySortReversed) ? "arrow.up" : "arrow.down")
                        }
                        .accessibilityLabel("Ordenar")
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Importar ROM")
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                alertMessage = error.localizedDescription
            }
        }
        .fullScreenCover(item: $session, onDismiss: {
            OrientationController.shared.leaveGame()
        }) { current in
            EmulatorScreen(session: current, settings: settings, onExit: {
                session = nil
            })
        }
        .sheet(item: $managingSaves) { game in
            SaveManagerView(gameID: game.id, library: library)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView(settings: settings, library: library)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("OK") { showSettings = false }
                        }
                    }
            }
        }
        .sheet(item: $renaming) { game in
            renameSheet(game)
        }
        .photosPicker(isPresented: $showCoverPicker, selection: $coverPick, matching: .images)
        .onChange(of: coverPick) { item in
            guard let item = item, let game = coverTarget else { return }
            coverPick = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    if let data = data, let image = CoverCropView.prepare(data) {
                        cropRequest = CropRequest(game: game, image: image)
                    } else {
                        alertMessage = "Não foi possível abrir essa imagem. Tente outra."
                    }
                }
            }
        }
        .sheet(item: $cropRequest) { request in
            CoverCropView(original: request.image, gameTitle: request.game.title, onFinish: { data in
                if let data = data {
                    do {
                        try library.setCustomCover(data, for: request.game)
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                cropRequest = nil
            })
        }
        .confirmationDialog("Remover o jogo?", isPresented: removeFlag, titleVisibility: .visible, presenting: removing) { game in
            Button("Remover e manter os saves") {
                library.remove(game.id, deleteSaves: false)
            }
            Button("Remover tudo (inclui saves e estados)", role: .destructive) {
                library.remove(game.id, deleteSaves: true)
            }
            Button("Cancelar", role: .cancel) {}
        } message: { game in
            Text("\"\(game.title)\" sai da tela inicial. Mantendo os saves, o progresso volta se você importar a mesma ROM de novo.")
        }
        .alert("Atenção", isPresented: alertFlag) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .onOpenURL { url in
            importFiles([url])
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                // ROMs copied in with the Files app show up on their own.
                library.reconcile()
            }
        }
    }

    // MARK: - Content

    /// The games to show: search, favorites filter and sort order applied.
    private var visibleGames: [GameEntry] {
        let sort = settings.librarySortKey
        let rows = library.games.map { game -> LibraryRow in
            var size: Int64 = 0
            if sort.needsSize {
                size = ((try? FileManager.default.attributesOfItem(atPath: game.romURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
            }
            return LibraryRow(id: game.id, title: game.title,
                              extraSearchText: [game.subtitle, game.stem, game.headerTitle, game.code],
                              lastPlayed: game.lastPlayed, addedAt: game.addedAt, byteSize: size,
                              isFavorite: settings.isFavorite(game.stem))
        }
        let ids = LibraryQuery.apply(rows, search: search, key: sort, reversed: settings.librarySortReversed,
                                     favoritesFirst: settings.libraryFavoritesFirst,
                                     favoritesOnly: settings.libraryFavoritesOnly)
        let byID = Dictionary(library.games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    @ViewBuilder
    private var libraryContent: some View {
        let games = visibleGames
        if games.isEmpty {
            noResults
        } else {
            grid(games)
        }
    }

    private func grid(_ games: [GameEntry]) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(games) { game in
                    GameCell(game: game, isFavorite: settings.isFavorite(game.stem), coverRevision: library.coverRevision)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            open(game)
                        }
                        .contextMenu {
                            contextMenu(for: game)
                        }
                }
            }
            .padding(16)
        }
    }

    /// One line of the sort menu. The chosen key shows an arrow and its direction; touching it
    /// again reverses the order, touching another key starts with that key's natural order.
    private func sortButton(_ key: LibrarySortKey) -> some View {
        let selected = settings.librarySortKey == key
        let reversed = settings.librarySortReversed
        return Button {
            if selected {
                settings.librarySortReversed.toggle()
            } else {
                settings.librarySortKey = key
                settings.librarySortReversed = false
            }
        } label: {
            if selected {
                Label("\(key.label) (\(key.directionText(reversed: reversed)))",
                      systemImage: key.isAscending(reversed: reversed) ? "arrow.up" : "arrow.down")
            } else {
                Text(key.label)
            }
        }
    }

    private var noResults: some View {
        VStack(spacing: 12) {
            Image(systemName: settings.libraryFavoritesOnly && search.isEmpty ? "star" : "magnifyingglass")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(settings.libraryFavoritesOnly && search.isEmpty ? "Nenhum favorito ainda" : "Nenhum jogo encontrado")
                .font(.title3.weight(.semibold))
            Text(settings.libraryFavoritesOnly && search.isEmpty
                 ? "Segure o dedo num jogo e escolha \"Favoritar\"."
                 : "Nenhum jogo combina com a busca e os filtros atuais.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            if settings.libraryFavoritesOnly || !search.isEmpty {
                Button("Mostrar todos os jogos") {
                    search = ""
                    settings.libraryFavoritesOnly = false
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Nenhum jogo ainda")
                .font(.title3.weight(.semibold))
            Text("Toque em + para importar uma ROM (.gba) do app Arquivos. Os jogos importados ficam aqui na tela inicial, com os saves guardados dentro do app.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Button {
                showImporter = true
            } label: {
                Label("Importar ROM", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private func contextMenu(for game: GameEntry) -> some View {
        Button {
            open(game)
        } label: {
            Label("Jogar", systemImage: "play.fill")
        }
        Button {
            settings.setFavorite(game.stem, !settings.isFavorite(game.stem))
        } label: {
            Label(settings.isFavorite(game.stem) ? "Remover dos favoritos" : "Favoritar",
                  systemImage: settings.isFavorite(game.stem) ? "star.slash" : "star")
        }
        if !game.profiles.isEmpty {
            Menu {
                ForEach(game.profiles, id: \.self) { profile in
                    Button(profile) {
                        open(game, profile: profile)
                    }
                }
            } label: {
                Label("Jogar com outro save", systemImage: "person.2")
            }
        }
        if StateStore(baseName: game.baseName(profile: "")).hasAutoState {
            Button {
                open(game, resume: false)
            } label: {
                Label("Jogar a partir do último save do jogo", systemImage: "arrow.uturn.backward")
            }
        }
        Button {
            managingSaves = game
        } label: {
            Label("Saves e backups", systemImage: "externaldrive")
        }
        Button {
            renameText = game.title
            renaming = game
        } label: {
            Label("Renomear", systemImage: "pencil")
        }
        Button {
            coverTarget = game
            showCoverPicker = true
        } label: {
            Label("Escolher capa da galeria…", systemImage: "photo")
        }
        if library.hasCustomCover(game) {
            Button {
                library.removeCustomCover(for: game)
            } label: {
                Label("Usar a capa automática", systemImage: "arrow.uturn.backward")
            }
        }
        Button(role: .destructive) {
            removing = game
        } label: {
            Label("Remover", systemImage: "trash")
        }
    }

    private func renameSheet(_ game: GameEntry) -> some View {
        NavigationStack {
            Form {
                TextField("Nome do jogo", text: $renameText)
            }
            .navigationTitle("Renomear")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancelar") { renaming = nil }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Salvar") {
                        library.rename(game.id, to: renameText)
                        renaming = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Actions

    private var removeFlag: Binding<Bool> {
        return Binding(
            get: { removing != nil },
            set: { newValue in
                if !newValue { removing = nil }
            }
        )
    }

    private var alertFlag: Binding<Bool> {
        return Binding(
            get: { alertMessage != nil },
            set: { newValue in
                if !newValue { alertMessage = nil }
            }
        )
    }

    private func open(_ game: GameEntry, profile: String = "", resume: Bool = true) {
        guard session == nil else { return }
        do {
            session = try EmulatorSession(game: game, profile: profile, library: library, settings: settings, resume: resume)
        } catch {
            alertMessage = "Não foi possível abrir \"\(game.title)\": \(error.localizedDescription)"
        }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        importing = true
        // Let the progress indicator appear before the copy starts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            var notes: [String] = []
            for url in urls {
                do {
                    let result = try library.importROM(from: url)
                    if !result.isNew {
                        notes.append("\"\(result.entry.title)\" já estava na tela inicial.")
                    }
                } catch {
                    notes.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            importing = false
            if !notes.isEmpty {
                alertMessage = notes.joined(separator: "\n")
            }
        }
    }
}

/// One game on the home screen: its cover (picked picture, else the last picture of the game,
/// else a placeholder), a star if it is a favorite, and its name.
private struct GameCell: View {
    let game: GameEntry
    let isFavorite: Bool
    /// Not used for drawing; it changes when a cover file changes so the cell is redrawn.
    let coverRevision: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            cover
                .aspectRatio(3.0 / 2.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.35), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.yellow)
                            .padding(6)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .padding(6)
                    }
                }
            Text(game.title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(game.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var cover: some View {
        if let picked = UIImage(contentsOfFile: game.customCoverURL.path) {
            Image(uiImage: picked)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
        } else if let image = UIImage(contentsOfFile: game.coverURL.path) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.none)
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color.indigo, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(game.code.isEmpty ? "GBA" : game.code)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundColor(.white.opacity(0.85))
            }
        }
    }
}
