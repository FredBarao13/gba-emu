import SwiftUI
import UniformTypeIdentifiers

/// Save files of one game (opened from the home screen): export, import, backups, extra saves.
struct SaveManagerView: View {
    let gameID: UUID
    @ObservedObject var library: GameLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var importProfile = ""
    @State private var showImporter = false
    @State private var newProfileName = ""
    @State private var showNewProfile = false
    @State private var deleteProfile: String?
    @State private var message: String?
    @State private var refresh = 0
    @State private var replaceRequest: ReplaceRequest?
    @State private var promoteProfile: String?
    @State private var oldMainName = ""
    @State private var showDeleteAll = false
    @State private var deleteAllText = ""

    /// "Substituir X com Y" waiting for the player's confirmation.
    private struct ReplaceRequest: Identifiable {
        let destination: String
        let source: String
        var id: String { return "\(destination)<-\(source)" }
    }

    var body: some View {
        NavigationStack {
            List {
                if let game = library.game(withID: gameID) {
                    ForEach([""] + game.profiles, id: \.self) { profile in
                        profileSection(game, profile)
                    }
                    Section {
                        Button {
                            newProfileName = ""
                            showNewProfile = true
                        } label: {
                            Label("Novo save", systemImage: "plus.circle")
                        }
                    } footer: {
                        Text("Saves extras servem, por exemplo, para trocar entre dois saves do mesmo jogo (menu do jogo > Link). Cada save tem seus próprios save states e backups.")
                    }
                    Section {
                        NavigationLink {
                            TrashView(game: game, library: library, onChanged: { refresh += 1 })
                        } label: {
                            Label("Apagados recentemente (\(SaveOps.trashEntries(.app, gameStem: game.stem).count))", systemImage: "arrow.uturn.backward.circle")
                        }
                        Button(role: .destructive) {
                            deleteAllText = ""
                            showDeleteAll = true
                        } label: {
                            Label("Apagar todos os saves deste jogo", systemImage: "trash.slash")
                        }
                    } footer: {
                        Text("Apagar todos deixa o jogo como novo: o save principal, os saves extras, os save states e os backups vão embora. Tudo fica em \"Apagados recentemente\" por \(SaveOps.trashDays) dias, e dá para restaurar. Os cheats não são mexidos.")
                    }
                } else {
                    Text("Jogo não encontrado.")
                }
                if let message = message {
                    Section {
                        Text(message)
                    }
                }
            }
            .id(refresh)
            .navigationTitle("Saves")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .alert("Novo save", isPresented: $showNewProfile) {
                TextField("Nome do save", text: $newProfileName)
                Button("Criar") {
                    if let game = library.game(withID: gameID) {
                        if library.addProfile(game.id, name: newProfileName) == nil {
                            message = "Nome inválido ou já existente."
                        } else {
                            message = nil
                        }
                        refresh += 1
                    }
                }
                Button("Cancelar", role: .cancel) {}
            }
            .confirmationDialog("Apagar este save?", isPresented: deleteFlag, titleVisibility: .visible, presenting: deleteProfile) { profile in
                Button(profile.isEmpty ? "Apagar o save principal" : "Apagar o save \"\(profile)\"", role: .destructive) {
                    performDelete(profile)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { _ in
                Text("O save, os save states e os backups dele vão para \"Apagados recentemente\" e ficam lá por \(SaveOps.trashDays) dias. Dá para restaurar.")
            }
            .confirmationDialog("Substituir o save?", isPresented: replaceFlag, titleVisibility: .visible, presenting: replaceRequest) { request in
                Button("Substituir \(saveName(request.destination))", role: .destructive) {
                    performReplace(request)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { request in
                Text("Depois disso, \(saveName(request.destination)) passa a ter o mesmo progresso de \(saveName(request.source)). O que ele tinha antes vai para os backups automáticos. Os save states dele continuam como estavam. \(sameTrainerNote)")
            }
            .alert("Tornar save principal", isPresented: promoteFlag) {
                TextField("Nome para o save principal atual", text: $oldMainName)
                Button("Trocar") {
                    performPromote()
                }
                Button("Cancelar", role: .cancel) {
                    promoteProfile = nil
                }
            } message: {
                Text("\"\(promoteProfile ?? "")\" vira o save principal, e o save principal de hoje vira um save extra. Escolha o nome dele (se deixar vazio, será \"Save anterior\"). Os save states e backups acompanham cada save. Nada é apagado.")
            }
            .alert("Apagar todos os saves?", isPresented: $showDeleteAll) {
                TextField("Digite APAGAR", text: $deleteAllText)
                Button("Apagar tudo", role: .destructive) {
                    performDeleteAll()
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("O jogo volta ao começo. Para confirmar, digite APAGAR. Tudo fica em \"Apagados recentemente\" por \(SaveOps.trashDays) dias.")
            }
        }
    }

    private var deleteFlag: Binding<Bool> {
        return Binding(
            get: { deleteProfile != nil },
            set: { newValue in
                if !newValue { deleteProfile = nil }
            }
        )
    }

    private var replaceFlag: Binding<Bool> {
        return Binding(
            get: { replaceRequest != nil },
            set: { newValue in
                if !newValue { replaceRequest = nil }
            }
        )
    }

    private var promoteFlag: Binding<Bool> {
        return Binding(
            get: { promoteProfile != nil },
            set: { newValue in
                if !newValue { promoteProfile = nil }
            }
        )
    }

    private func saveName(_ profile: String) -> String {
        return profile.isEmpty ? "o save principal" : "o save \"\(profile)\""
    }

    private let sameTrainerNote = "Atenção: os dois ficam com o mesmo treinador (nome e número)."

    // MARK: - One save file

    @ViewBuilder
    private func profileSection(_ game: GameEntry, _ profile: String) -> some View {
        let url = game.saveURL(profile: profile)
        let info = fileInfo(url)
        let base = game.baseName(profile: profile)
        Section {
            if let info = info {
                LabeledContent("Tamanho", value: sizeText(info.size))
                LabeledContent("Modificado", value: info.date.formatted(date: .abbreviated, time: .shortened))
                ShareLink(item: url) {
                    Label("Exportar .sav", systemImage: "square.and.arrow.up")
                }
            } else {
                Text("Ainda não há save. Ele é criado quando você salva dentro do jogo.")
                    .foregroundStyle(.secondary)
            }
            Button {
                importProfile = profile
                showImporter = true
            } label: {
                Label("Importar .sav (substitui este save)", systemImage: "square.and.arrow.down")
            }
            let sources = ([""] + game.profiles).filter { $0 != profile && fileInfo(game.saveURL(profile: $0)) != nil }
            if !sources.isEmpty {
                Menu {
                    ForEach(sources, id: \.self) { source in
                        Button(source.isEmpty ? "Save principal" : source) {
                            replaceRequest = ReplaceRequest(destination: profile, source: source)
                        }
                    }
                } label: {
                    Label("Substituir com outro save…", systemImage: "doc.on.doc")
                }
            }
            if !profile.isEmpty {
                Button {
                    oldMainName = ""
                    promoteProfile = profile
                } label: {
                    Label("Tornar este o save principal", systemImage: "arrow.up.circle")
                }
            }
            NavigationLink {
                BackupsView(game: game, profile: profile, onRestored: { refresh += 1 })
            } label: {
                Label("Backups automáticos (\(SaveBackups.list(baseName: base).count))", systemImage: "clock.arrow.circlepath")
            }
            Button(role: .destructive) {
                deleteProfile = profile
            } label: {
                Label(profile.isEmpty ? "Apagar progresso do jogo" : "Apagar este save", systemImage: "trash")
            }
        } header: {
            Text(profile.isEmpty ? "Save principal" : profile)
        }
    }

    private func fileInfo(_ url: URL) -> (size: Int, date: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0 else { return nil }
        let date = (attributes[.modificationDate] as? Date) ?? Date()
        return (size, date)
    }

    private func sizeText(_ bytes: Int) -> String {
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - Actions

    private func handleImport(_ result: Result<[URL], Error>) {
        guard let game = library.game(withID: gameID) else { return }
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 1_048_576 else {
                message = "Arquivo de save inválido (precisa ter entre 1 byte e 1 MB)."
                return
            }
            let destination = game.saveURL(profile: importProfile)
            let base = game.baseName(profile: importProfile)
            SaveBackups.snapshot(saveURL: destination, baseName: base, reason: "antes-de-importar")
            do {
                try data.write(to: destination, options: .atomic)
                // The old resume point belongs to the old save.
                StateStore(baseName: base).deleteAutoState()
                message = "Save importado."
            } catch {
                message = "Não foi possível importar: \(error.localizedDescription)"
            }
            refresh += 1
        }
    }

    private func performDelete(_ profile: String) {
        guard let game = library.game(withID: gameID) else { return }
        do {
            try library.deleteSave(game.id, profile: profile)
            message = "Save apagado. Ele está em \"Apagados recentemente\" por \(SaveOps.trashDays) dias."
        } catch {
            message = error.localizedDescription
        }
        refresh += 1
    }

    private func performReplace(_ request: ReplaceRequest) {
        guard let game = library.game(withID: gameID) else { return }
        do {
            try library.replaceSave(game.id, profile: request.destination, from: game.saveURL(profile: request.source))
            message = "Save substituído. O conteúdo anterior está nos backups automáticos."
        } catch {
            message = error.localizedDescription
        }
        replaceRequest = nil
        refresh += 1
    }

    private func performPromote() {
        guard let profile = promoteProfile else { return }
        promoteProfile = nil
        do {
            let oldName = try library.promote(gameID, profile: profile, oldMainName: oldMainName)
            message = "\"\(profile)\" agora é o save principal. O principal anterior virou \"\(oldName)\"."
        } catch {
            message = error.localizedDescription
        }
        refresh += 1
    }

    private func performDeleteAll() {
        guard deleteAllText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "APAGAR" else {
            message = "Nada foi apagado: a palavra APAGAR não foi digitada."
            return
        }
        do {
            let count = try library.deleteAllSaves(gameID)
            message = count == 0
                ? "Este jogo não tinha nada salvo."
                : "Todos os saves foram apagados. Eles estão em \"Apagados recentemente\" por \(SaveOps.trashDays) dias."
        } catch {
            message = error.localizedDescription
        }
        refresh += 1
    }
}

/// Saves deleted in the last 30 days: restore them or delete them for good.
private struct TrashView: View {
    let game: GameEntry
    @ObservedObject var library: GameLibrary
    let onChanged: () -> Void

    @State private var entries: [TrashEntry] = []
    @State private var message: String?
    @State private var purging: TrashEntry?

    var body: some View {
        List {
            if entries.isEmpty {
                Text("Nada foi apagado nos últimos \(SaveOps.trashDays) dias. Os saves que você apagar aparecem aqui e podem ser restaurados.")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.profile.isEmpty ? "Save principal" : entry.profile)
                        .font(.headline)
                    Text(details(entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("Restaurar") {
                            restore(entry)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("Apagar de vez", role: .destructive) {
                            purging = entry
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }
            if let message = message {
                Section {
                    Text(message)
                }
            }
        }
        .navigationTitle("Apagados recentemente")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        // The list behind is rebuilt only when leaving, otherwise it would pop this screen.
        .onDisappear(perform: onChanged)
        .confirmationDialog("Apagar de vez?", isPresented: purgeFlag, titleVisibility: .visible, presenting: purging) { entry in
            Button("Apagar de vez", role: .destructive) {
                SaveOps.deleteEntry(.app, entryID: entry.id)
                reload()
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Depois disso não dá mais para recuperar esse save.")
        }
    }

    private var purgeFlag: Binding<Bool> {
        return Binding(
            get: { purging != nil },
            set: { newValue in
                if !newValue { purging = nil }
            }
        )
    }

    private func details(_ entry: TrashEntry) -> String {
        var parts = ["Apagado em \(entry.deletedAt.formatted(date: .abbreviated, time: .shortened))"]
        parts.append(entry.hasSave ? "com save" : "sem save do jogo")
        if entry.stateCount > 0 {
            parts.append("\(entry.stateCount) save state\(entry.stateCount == 1 ? "" : "s")")
        }
        parts.append(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    private func reload() {
        entries = SaveOps.trashEntries(.app, gameStem: game.stem)
    }

    private func restore(_ entry: TrashEntry) {
        do {
            let name = try library.restoreFromTrash(game.id, entry: entry)
            message = "Restaurado como o save extra \"\(name)\". Para usá-lo como principal, use \"Tornar este o save principal\"."
        } catch {
            message = error.localizedDescription
        }
        reload()
    }
}

/// Automatic copies of one save file.
private struct BackupsView: View {
    let game: GameEntry
    let profile: String
    let onRestored: () -> Void

    @State private var backups: [SaveBackup] = []
    @State private var restoreTarget: SaveBackup?
    @State private var message: String?

    private var base: String { return game.baseName(profile: profile) }

    var body: some View {
        List {
            if backups.isEmpty {
                Text("Ainda não há backups. O app guarda uma cópia do save toda vez que o jogo é aberto, antes de carregar um save state e antes de substituir o save.")
                    .foregroundStyle(.secondary)
            }
            ForEach(backups) { backup in
                VStack(alignment: .leading, spacing: 6) {
                    Text(reasonText(backup.reason))
                        .font(.headline)
                    Text("\(backup.date.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: Int64(backup.size), countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("Restaurar") {
                            restoreTarget = backup
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        ShareLink(item: backup.url) {
                            Label("Exportar", systemImage: "square.and.arrow.up")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.vertical, 2)
            }
            if let message = message {
                Section {
                    Text(message)
                }
            }
        }
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .confirmationDialog("Restaurar este backup?", isPresented: restoreFlag, titleVisibility: .visible, presenting: restoreTarget) { backup in
            Button("Restaurar", role: .destructive) {
                restore(backup)
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("O save atual é copiado para um backup antes de ser substituído, e o ponto de retomada automático é descartado.")
        }
    }

    private var restoreFlag: Binding<Bool> {
        return Binding(
            get: { restoreTarget != nil },
            set: { newValue in
                if !newValue { restoreTarget = nil }
            }
        )
    }

    private func reload() {
        backups = SaveBackups.list(baseName: base)
    }

    private func restore(_ backup: SaveBackup) {
        do {
            try SaveBackups.restore(backup, to: game.saveURL(profile: profile), baseName: base)
            message = "Backup restaurado."
            onRestored()
        } catch {
            message = "Não foi possível restaurar: \(error.localizedDescription)"
        }
        reload()
    }

    private func reasonText(_ reason: String) -> String {
        switch reason {
        case "ao-abrir": return "Ao abrir o jogo"
        case "antes-de-restaurar": return "Antes de restaurar um backup"
        case "antes-de-importar": return "Antes de importar um save"
        case "antes-de-apagar": return "Antes de apagar o progresso"
        case "antes-de-substituir": return "Antes de substituir o save"
        case "antes-de-importar-progresso": return "Antes de copiar o progresso"
        default:
            if reason.hasPrefix("antes-do-estado-") {
                return "Antes de carregar o estado " + reason.replacingOccurrences(of: "antes-do-estado-", with: "")
            }
            return reason.isEmpty ? "Backup" : reason
        }
    }
}
