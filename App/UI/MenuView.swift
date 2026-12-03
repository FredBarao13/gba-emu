import SwiftUI

/// The in-game menu (opens as a sheet, pausing the game while it is shown).
struct MenuView: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let onExit: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        dismiss()
                    } label: {
                        Label("Continuar jogando", systemImage: "play.fill")
                    }
                    Toggle(isOn: Binding(get: { session.userPaused }, set: { _ in session.togglePause() })) {
                        Label("Manter o jogo pausado", systemImage: "pause.fill")
                    }
                    .disabled(session.linkMode == .net)
                }

                Section("Jogo") {
                    NavigationLink {
                        StatesView(session: session, closeMenu: { dismiss() })
                    } label: {
                        Label("Save states (10 slots)", systemImage: "square.and.arrow.down")
                    }
                    NavigationLink {
                        CheatsView(session: session)
                    } label: {
                        Label("Cheats", systemImage: "wand.and.stars")
                    }
                    NavigationLink {
                        LinkView(session: session, closeMenu: { dismiss() })
                    } label: {
                        Label(linkTitle, systemImage: "link")
                    }
                }

                Section {
                    Button {
                        confirmReset = true
                    } label: {
                        Label("Soft reset", systemImage: "arrow.counterclockwise")
                    }
                } footer: {
                    if settings.softResetCombo == .off {
                        Text("O atalho de botões está desligado (Ajustes).")
                    } else if settings.softResetInstant {
                        Text("Atalho: aperte \(settings.softResetCombo.label). O jogo reinicia na hora, sem precisar segurar.")
                    } else {
                        Text("Atalho: segure \(settings.softResetCombo.label) por \(holdText) segundos.")
                    }
                }

                Section {
                    NavigationLink {
                        SettingsView(settings: settings)
                    } label: {
                        Label("Ajustes", systemImage: "gearshape")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        leaveGame()
                    } label: {
                        Label("Sair para a tela inicial", systemImage: "house")
                    }
                } footer: {
                    Text("O progresso é salvo automaticamente ao sair.")
                }
            }
            .navigationTitle(session.primary.game.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .confirmationDialog("Reiniciar o jogo?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Soft reset", role: .destructive) {
                session.softReset()
                dismiss()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("É como apertar o botão de reset do console: o que foi salvo dentro do jogo é mantido, o que não foi salvo se perde.")
        }
    }

    private var linkTitle: String {
        switch session.linkMode {
        case .none: return "Link (trocas e batalhas)"
        case .selfLink: return "Link ativo: dois jogos"
        case .net: return "Link ativo: outro aparelho"
        }
    }

    private var holdText: String {
        let value = settings.softResetHold
        return value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func leaveGame() {
        session.close()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            onExit()
        }
    }
}
