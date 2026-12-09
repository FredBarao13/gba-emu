import SwiftUI

/// The cheat list of the open game: add, edit, switch on/off, delete.
struct CheatsView: View {
    @ObservedObject var session: EmulatorSession

    @State private var adding = false
    @State private var editing: CheatItem?

    var body: some View {
        List {
            Section {
                if session.cheats.isEmpty {
                    Text("Nenhum cheat ainda. Toque em + para adicionar um código.")
                        .foregroundStyle(.secondary)
                }
                ForEach(session.cheats) { cheat in
                    HStack(spacing: 12) {
                        Button {
                            editing = cheat
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(cheat.name)
                                    .font(.headline)
                                    .foregroundColor(.primary)
                                Text(cheat.code.replacingOccurrences(of: "\n", with: "  ·  "))
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                                if let message = session.cheatErrors[cheat.id] {
                                    Text(message)
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Toggle("", isOn: Binding(
                            get: { cheat.enabled },
                            set: { session.setCheat(cheat.id, enabled: $0) }
                        ))
                        .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { session.cheats[$0].id }
                    for id in ids {
                        session.deleteCheat(id)
                    }
                }
            } footer: {
                Text("Os cheats valem para o jogo aberto (jogo 1) e ficam salvos por jogo. Códigos dependem da versão e da região da ROM.")
            }
        }
        .navigationTitle("Cheats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $adding) {
            CheatEditor(session: session, item: nil)
        }
        .sheet(item: $editing) { item in
            CheatEditor(session: session, item: item)
        }
    }
}

private struct CheatEditor: View {
    @ObservedObject var session: EmulatorSession
    let item: CheatItem?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var code = ""
    @State private var type: CheatType = .auto
    @State private var message: String?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Nome") {
                    TextField("Ex.: Rare Candy infinito", text: $name)
                }
                Section("Formato") {
                    Picker("Formato", selection: $type) {
                        ForEach(CheatType.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                }
                Section {
                    TextEditor(text: $code)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .disableAutocorrection(true)
                        .frame(minHeight: 130)
                } header: {
                    Text("Código")
                } footer: {
                    Text("Um código por linha (ou separados por vírgula). Exemplos: GameShark/Action Replay v1-v2 \"82003884 0001\"; Action Replay MAX \"XXXXXXXX YYYYYYYY\"; CodeBreaker \"XXXXXXXX YYYY\"; VBA \"XXXXXXXX:YY\". Com \"Detectar automaticamente\" o formato é reconhecido pelo código.")
                }
                if let message = message {
                    Section {
                        Text(message)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(item == nil ? "Novo cheat" : "Editar cheat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Salvar") { save() }
                }
            }
            .onAppear {
                guard !loaded, let item = item else { return }
                loaded = true
                name = item.name
                code = item.code
                type = item.type
            }
        }
    }

    private func save() {
        let result: String?
        if var existing = item {
            existing.name = name
            existing.code = code
            existing.type = type
            result = session.updateCheat(existing)
        } else {
            result = session.addCheat(name: name, code: code, type: type)
        }
        if let result = result {
            message = result
        } else {
            dismiss()
        }
    }
}
