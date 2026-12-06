import SwiftUI

/// Bluetooth controller settings: what iOS sees, a live view of the buttons being pressed,
/// the button mapping (with "learn by pressing") and the option to hide the on-screen buttons.
struct ControllerSettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject private var hub = ControllerHub.shared

    @State private var confirmReset = false

    var body: some View {
        List {
            detectedSection
            optionSection
            if hub.hasUsableController {
                mappingSection
            }
            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label("Restaurar mapeamento padrão", systemImage: "arrow.uturn.backward")
                }
            } footer: {
                Text("Padrão: botão da direita = A, botão de baixo = B, ombros = L e R, + = Start, − ou botão da esquerda = Select, botão de cima = avanço rápido, Home = menu.")
            }
        }
        .navigationTitle("Controle Bluetooth")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hub.start() }
        .onDisappear { hub.cancelLearning() }
        .confirmationDialog("Restaurar o mapeamento padrão?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Restaurar", role: .destructive) {
                hub.resetMapping()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os botões voltam ao que eram quando você instalou o app.")
        }
    }

    // MARK: - Detected controllers

    private var detectedSection: some View {
        Section {
            if hub.controllers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nenhum controle detectado pelo iPhone.")
                        .font(.body)
                    Text("Conectar em Ajustes > Bluetooth só pareia o aparelho. Para o iOS entregar os botões aos jogos, o controle precisa estar no modo que o iPhone reconhece como controle de jogo. No GameSir Nova Lite, é o modo que aparece como \"Pro Controller\" (desligado, segure Y + Home até a luz piscar rápido em azul; se não funcionar, tente Home + B). No modo Android (A + Home) o iOS não envia os botões.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(hub.controllers) { info in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(info.name)
                        Spacer()
                        Image(systemName: info.usable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(info.usable ? Color.green : Color.orange)
                    }
                    Text("\(info.kind) · \(info.elements) botões/eixos reconhecidos")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !info.usable {
                        Text("O iPhone vê o aparelho, mas não reconheceu botões de gamepad. Tente outro modo de pareamento do controle.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            if hub.hasUsableController {
                HStack {
                    Text("Apertando agora")
                    Spacer()
                    Text(heldText)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Controles detectados")
        } footer: {
            if hub.hasUsableController {
                Text("Aperte botões no controle: o nome deve aparecer em \"Apertando agora\". Se aparecer, o controle está funcionando.")
            }
        }
    }

    private var heldText: String {
        let held = PhysicalButton.allCases.filter { hub.held.contains($0) }
        if held.isEmpty { return "nada" }
        return held.map { $0.title }.joined(separator: ", ")
    }

    // MARK: - Options

    private var optionSection: some View {
        Section {
            Toggle("Esconder botões da tela com controle", isOn: $settings.hideTouchWhenController)
        } footer: {
            Text("Quando um controle está conectado, os botões da tela somem e só ficam o Menu e o avanço rápido no topo. Desligue para continuar vendo os botões. Também dá para abrir o menu pelo botão mapeado como \"Menu do jogo\".")
        }
    }

    // MARK: - Mapping

    private var mappingSection: some View {
        Section {
            ForEach(ControllerAction.allCases) { action in
                row(action)
            }
        } header: {
            Text("Botões")
        } footer: {
            Text("Toque em \"…\" ao lado de uma ação, escolha \"Aprender botão\" e aperte o botão do controle que você quer usar nela. O botão escolhido deixa de fazer o que fazia antes.")
        }
    }

    private func row(_ action: ControllerAction) -> some View {
        let learning = hub.learning == action
        let buttons = hub.mapping.buttons(for: action)
        return HStack {
            Text(action.title)
            Spacer()
            if learning {
                Text("Aperte um botão…")
                    .foregroundStyle(Color.accentColor)
                Button("Cancelar") {
                    hub.cancelLearning()
                }
                .buttonStyle(.borderless)
            } else {
                Text(buttons.isEmpty ? "—" : buttons.map { shortTitle($0) }.joined(separator: " + "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                Menu {
                    Button {
                        hub.beginLearning(action)
                    } label: {
                        Label("Aprender botão", systemImage: "gamecontroller")
                    }
                    if !buttons.isEmpty {
                        Button(role: .destructive) {
                            hub.clear(action)
                        } label: {
                            Label("Tirar botões", systemImage: "xmark.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
            }
        }
    }

    private func shortTitle(_ button: PhysicalButton) -> String {
        return button.title
    }
}
