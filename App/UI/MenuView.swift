import SwiftUI

/// The in-game menu (opens as a sheet, pausing the game while it is shown).
struct MenuView: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let onExit: () -> Void

    @ObservedObject private var layouts = LayoutStore.shared
    @ObservedObject private var achievements = AchievementsManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    @State private var layoutEditor: EditorRequest?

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
                    if settings.achievementsEnabled {
                        NavigationLink {
                            AchievementsListView()
                        } label: {
                            HStack {
                                Label("Conquistas", systemImage: "trophy")
                                if let progress = achievementsProgress {
                                    Spacer()
                                    Text(progress)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    NavigationLink {
                        LinkView(session: session, closeMenu: { dismiss() })
                    } label: {
                        Label(linkTitle, systemImage: "link")
                    }
                    NavigationLink {
                        ProgressCopyView(session: session)
                    } label: {
                        Label("Copiar progresso para outro save", systemImage: "doc.on.doc")
                    }
                    if ControllerHub.shared.hasUsableController {
                        Picker(selection: analogBinding) {
                            Text("Analógico: padrão geral").tag(AnalogMode?.none)
                            ForEach(AnalogMode.allCases) { mode in
                                Text("Analógico: \(mode.label)").tag(Optional(mode))
                            }
                        } label: {
                            Label("Analógico neste jogo", systemImage: "gamecontroller")
                        }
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
                    Button {
                        let stem = session.primary.game.stem
                        let active = layouts.active(forGame: stem)
                        layoutEditor = EditorRequest(preset: active.preset,
                                                     target: EditorTarget(game: stem, scope: active.scope))
                    } label: {
                        Label("Editar botões na tela", systemImage: "square.grid.2x2")
                    }
                    NavigationLink {
                        SettingsView(settings: settings, library: session.library)
                    } label: {
                        Label("Ajustes", systemImage: "gearshape")
                    }
                } footer: {
                    Text("Layout em uso neste jogo: \(layouts.active(forGame: session.primary.game.stem).preset.name).")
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
        .fullScreenCover(item: $layoutEditor) { request in
            LayoutEditorView(settings: settings, original: request.preset, target: request.target, onClose: {
                layoutEditor = nil
            })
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

    /// "3/10" next to the menu entry while the game's achievements are loaded.
    private var achievementsProgress: String? {
        guard achievements.gameStatus == .ready, let summary = achievements.summary, summary.total > 0 else { return nil }
        return "\(summary.unlocked)/\(summary.total)"
    }

    private var linkTitle: String {
        switch session.linkMode {
        case .none: return "Link (trocas e batalhas)"
        case .selfLink: return "Link ativo: dois jogos"
        case .net: return "Link ativo: outro aparelho"
        }
    }

    /// This game's own stick mode (nil = the general one from Settings).
    private var analogBinding: Binding<AnalogMode?> {
        let stem = session.primary.game.stem
        return Binding(
            get: { settings.analogGameModes[stem] },
            set: { settings.setAnalogMode($0, forGame: stem) }
        )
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
