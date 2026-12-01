import SwiftUI

/// App settings. Used from the game menu and from the home screen.
struct SettingsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            fastForwardSection
            softResetSection
            screenSection
            behaviourSection
            Section {
                Text("BIOS opcional: copie o arquivo gba_bios.bin para a pasta BIOS do app (app Arquivos > No meu iPhone > GBA Emu > BIOS). Sem ele, o emulador usa uma BIOS interna compatível.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("BIOS")
            }
        }
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Fast forward

    private var fastForwardSection: some View {
        Section {
            Toggle("Sem limite de velocidade", isOn: $settings.ffUnlimited)

            if !settings.ffUnlimited {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Velocidade")
                        Spacer()
                        Text(settings.ffLabel)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.ffSpeed, in: 1.5...16, step: 0.5)
                }
                Stepper("Ajuste fino", value: $settings.ffSpeed, in: 1.1...32, step: 0.1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SettingsStore.speedPresets, id: \.self) { preset in
                            Button {
                                settings.ffSpeed = preset
                            } label: {
                                Text(presetLabel(preset))
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(settings.ffSpeed == preset ? Color.accentColor : Color.gray.opacity(0.2)))
                                    .foregroundColor(settings.ffSpeed == preset ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Picker("Botão de avanço rápido", selection: $settings.ffMode) {
                ForEach(FastForwardMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            Toggle("Silenciar o som durante o avanço", isOn: $settings.muteWhileFF)
        } header: {
            Text("Avanço rápido")
        } footer: {
            Text("O botão de avanço rápido fica no topo da tela do jogo. Sem limite = o mais rápido que o aparelho aguentar. Não funciona durante o link com outro aparelho.")
        }
    }

    private func presetLabel(_ value: Double) -> String {
        return value == value.rounded() ? "\(Int(value))x" : String(format: "%.1fx", value)
    }

    // MARK: - Soft reset

    private var softResetSection: some View {
        Section {
            Picker("Combinação de botões", selection: $settings.softResetCombo) {
                ForEach(SoftResetCombo.allCases) { combo in
                    Text(combo.label).tag(combo)
                }
            }
            if settings.softResetCombo != .off {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Tempo segurando")
                        Spacer()
                        Text(String(format: "%.1f s", settings.softResetHold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.softResetHold, in: 0.3...5, step: 0.1)
                }
            }
        } header: {
            Text("Soft reset")
        } footer: {
            Text("Segure a combinação para reiniciar o jogo, como no console. Enquanto a combinação está apertada, o jogo não recebe esses botões. Também há o item Soft reset no menu.")
        }
    }

    // MARK: - Screen and controls

    private var screenSection: some View {
        Section {
            Toggle("Suavizar a imagem", isOn: $settings.smoothScreen)
            Toggle("Vibração ao tocar nos botões", isOn: $settings.haptics)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Tamanho dos botões")
                    Spacer()
                    Text("\(Int((settings.controlsScale * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $settings.controlsScale, in: 0.7...1.4, step: 0.05)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Opacidade dos botões")
                    Spacer()
                    Text("\(Int((settings.controlsOpacity * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $settings.controlsOpacity, in: 0.2...1, step: 0.05)
            }
        } header: {
            Text("Tela e controles")
        }
    }

    // MARK: - Behaviour

    private var behaviourSection: some View {
        Section {
            Toggle("Continuar de onde parei", isOn: $settings.autoResume)
            Toggle("Respeitar o modo silencioso", isOn: $settings.respectSilentSwitch)
            Toggle("Controle externo: trocar A e B", isOn: $settings.swapControllerAB)
        } header: {
            Text("Comportamento")
        } footer: {
            Text("\"Continuar de onde parei\" retoma o jogo exatamente onde estava ao abri-lo de novo (só se você não tiver salvado dentro do jogo depois; nesse caso vale o save do jogo). Controles Bluetooth: o botão da direita é o A e o de baixo é o B; Menu = Start, Opções = Select, Y ou gatilho direito = avanço rápido.")
        }
    }
}
