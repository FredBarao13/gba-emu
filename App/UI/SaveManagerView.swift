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
                Button(profile.isEmpty ? "Apagar o progresso do jogo" : "Apagar o save \"\(profile)\"", role: .destructive) {
                    performDelete(profile)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { profile in
                Text(profile.isEmpty
                     ? "O save principal e os save states dele serão apagados. Uma cópia do save fica nos backups."
                     : "O save, os save states e os backups dele serão apagados.")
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
        let base = game.baseName(profile: profile)
        if profile.isEmpty {
            SaveBackups.snapshot(saveURL: game.saveURL(profile: ""), baseName: base, reason: "antes-de-apagar")
            try? FileManager.default.removeItem(at: game.saveURL(profile: ""))
            try? FileManager.default.removeItem(at: AppPaths.states.appendingPathComponent(base, isDirectory: true))
        } else {
            library.removeProfile(game.id, name: profile, deleteFiles: true)
        }
        message = nil
        refresh += 1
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
        default:
            if reason.hasPrefix("antes-do-estado-") {
                return "Antes de carregar o estado " + reason.replacingOccurrences(of: "antes-do-estado-", with: "")
            }
            return reason.isEmpty ? "Backup" : reason
        }
    }
}
