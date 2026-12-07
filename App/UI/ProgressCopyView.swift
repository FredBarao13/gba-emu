import SwiftUI

/// In-game: writes the progress you have right now over another save of the same game
/// (the main save or an extra one). The old content of that save is backed up first.
struct ProgressCopyView: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var library: GameLibrary

    @State private var target: String?
    @State private var message: String?

    init(session: EmulatorSession) {
        self.session = session
        _library = ObservedObject(wrappedValue: session.library)
    }

    private func name(_ profile: String) -> String {
        return profile.isEmpty ? "Save principal" : profile
    }

    private var current: GameEntry {
        return library.game(withID: session.primary.game.id) ?? session.primary.game
    }

    private var destinations: [String] {
        return ([""] + current.profiles).filter { $0 != session.primary.profile }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Jogando agora", value: name(session.primary.profile))
            } footer: {
                Text("Escolha um save para receber o seu progresso de agora. Ele passa a começar exatamente deste ponto do jogo. O conteúdo que ele tinha vai para os backups automáticos e os save states dele não são mexidos. Os dois ficam com o mesmo treinador (nome e número).")
            }

            Section {
                if destinations.isEmpty {
                    Text("Este jogo só tem um save. Crie outro em Tela inicial > Saves, ou em Link > Criar novo save.")
                        .foregroundStyle(.secondary)
                }
                ForEach(destinations, id: \.self) { profile in
                    Button {
                        target = profile
                    } label: {
                        Label("Copiar para: \(name(profile))", systemImage: "doc.on.doc")
                    }
                    .disabled(!session.canCopyProgress)
                }
                if !session.canCopyProgress {
                    Text("Indisponível enquanto há link ativo. Desconecte primeiro (menu > Link).")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            } header: {
                Text("Substituir um save")
            }

            if let message = message {
                Section {
                    Text(message)
                }
            }
        }
        .navigationTitle("Copiar progresso")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Substituir o save?", isPresented: targetFlag, titleVisibility: .visible, presenting: target) { profile in
            Button("Substituir \"\(name(profile))\"", role: .destructive) {
                perform(profile)
            }
            Button("Cancelar", role: .cancel) {}
        } message: { profile in
            Text("\"\(name(profile))\" passa a ter o seu progresso de agora. O que ele tinha antes fica nos backups automáticos.")
        }
    }

    private var targetFlag: Binding<Bool> {
        return Binding(
            get: { target != nil },
            set: { newValue in
                if !newValue { target = nil }
            }
        )
    }

    private func perform(_ profile: String) {
        do {
            try session.copyProgress(toProfile: profile)
            message = "Pronto: \"\(name(profile))\" agora tem o seu progresso de agora."
        } catch {
            message = error.localizedDescription
        }
        target = nil
    }
}
