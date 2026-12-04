import SwiftUI

/// Manages the saved button layouts: which one every game uses, a different one for a single
/// game, editing, copying, renaming and deleting. Reached from Settings > Botões na tela.
struct LayoutsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var library: GameLibrary
    @ObservedObject private var store = LayoutStore.shared

    @State private var editor: EditorRequest?
    @State private var renaming: LayoutPreset?
    @State private var renameText = ""
    @State private var deleting: LayoutPreset?
    @State private var confirmOriginal = false

    var body: some View {
        List {
            Section {
                ForEach(store.allPresets) { preset in
                    row(preset)
                }
            } header: {
                Text("Layouts")
            } footer: {
                Text("Cada layout guarda os botões do retrato e da paisagem. O layout \"Original\" não pode ser apagado nem alterado: para mudar, edite uma cópia. Para criar o seu, toque em \"…\" ao lado de um layout e escolha Editar.")
            }

            if !library.games.isEmpty {
                Section {
                    ForEach(library.games) { game in
                        Picker(game.title, selection: gameBinding(game)) {
                            Text("Padrão geral").tag(UUID?.none)
                            ForEach(store.allPresets) { preset in
                                Text(preset.name).tag(Optional(preset.id))
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } header: {
                    Text("Por jogo")
                } footer: {
                    Text("\"Padrão geral\" usa o layout marcado como \"Usado em todos os jogos\". Escolha outro para que só aquele jogo use um layout diferente.")
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmOriginal = true
                } label: {
                    Label("Voltar ao layout original em tudo", systemImage: "arrow.uturn.backward")
                }
            } footer: {
                Text("Todos os jogos passam a usar o layout original. Seus layouts continuam salvos.")
            }
        }
        .navigationTitle("Botões na tela")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $editor) { request in
            LayoutEditorView(settings: settings, original: request.preset, target: request.target, onClose: {
                editor = nil
            })
        }
        .alert("Renomear layout", isPresented: renameBinding) {
            TextField("Nome", text: $renameText)
            Button("Salvar") {
                if let preset = renaming {
                    store.rename(preset.id, to: renameText)
                }
                renaming = nil
            }
            Button("Cancelar", role: .cancel) {
                renaming = nil
            }
        }
        .confirmationDialog("Apagar o layout?", isPresented: deleteBinding, titleVisibility: .visible, presenting: deleting) { preset in
            Button("Apagar \"\(preset.name)\"", role: .destructive) {
                store.delete(preset.id)
                deleting = nil
            }
            Button("Cancelar", role: .cancel) {
                deleting = nil
            }
        } message: { _ in
            Text("Os jogos que usavam esse layout voltam ao padrão.")
        }
        .confirmationDialog("Voltar ao layout original?", isPresented: $confirmOriginal, titleVisibility: .visible) {
            Button("Voltar ao original", role: .destructive) {
                store.useOriginalEverywhere()
            }
            Button("Cancelar", role: .cancel) {}
        }
    }

    // MARK: - Rows

    private func row(_ preset: LayoutPreset) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.name)
                    .font(.body)
                let note = subtitle(preset)
                if !note.isEmpty {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isEveryGame(preset) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
            }
            Menu {
                Button {
                    editor = EditorRequest(preset: preset, target: nil)
                } label: {
                    Label(preset.isBuiltIn ? "Editar uma cópia" : "Editar", systemImage: "slider.horizontal.3")
                }
                Button {
                    store.setDefault(preset.isBuiltIn ? nil : preset.id)
                } label: {
                    Label("Usar em todos os jogos", systemImage: "checkmark.circle")
                }
                Button {
                    store.duplicate(preset.id)
                } label: {
                    Label("Duplicar", systemImage: "plus.square.on.square")
                }
                if !preset.isBuiltIn {
                    Button {
                        renameText = preset.name
                        renaming = preset
                    } label: {
                        Label("Renomear", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        deleting = preset
                    } label: {
                        Label("Apagar", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
        }
    }

    private func isEveryGame(_ preset: LayoutPreset) -> Bool {
        if preset.isBuiltIn { return store.defaultID == nil }
        return store.defaultID == preset.id
    }

    private func subtitle(_ preset: LayoutPreset) -> String {
        var parts: [String] = []
        if isEveryGame(preset) { parts.append("Usado em todos os jogos") }
        let games = store.perGame.values.filter { $0 == preset.id }.count
        if games == 1 { parts.append("1 jogo com este layout") }
        if games > 1 { parts.append("\(games) jogos com este layout") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Bindings

    private func gameBinding(_ game: GameEntry) -> Binding<UUID?> {
        return Binding(
            get: { store.perGame[game.stem] },
            set: { store.setLayout($0, forGame: game.stem) }
        )
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renaming != nil },
            set: { newValue in
                if !newValue { renaming = nil }
            }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deleting != nil },
            set: { newValue in
                if !newValue { deleting = nil }
            }
        )
    }
}
