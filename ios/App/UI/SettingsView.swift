import SwiftUI

/// App settings. Used from the game menu and from the home screen.
struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    let library: GameLibrary

    var body: some View {
        List {
            Section {
                category("Tela e orientação", icon: "rectangle.on.rectangle", summary: orientationSummary) {
                    displaySection
                    orientationSection
                }
                category("Controles", icon: "gamecontroller") {
                    layoutSection
                    controllerSection
                    touchButtonsSection
                }
                category("Avanço rápido", icon: "forward.fill", summary: settings.ffLabel) {
                    fastForwardSection
                }
                category("Soft reset", icon: "arrow.counterclockwise", summary: softResetSummary) {
                    softResetSection
                }
                category("Saves e estados", icon: "externaldrive") {
                    resumeSection
                    quickSection
                }
                category("Conquistas", icon: "trophy", summary: settings.achievementsEnabled ? "Ligado" : "Desligado") {
                    AchievementsSettingsPage(settings: settings)
                }
                category("Som e sistema", icon: "speaker.wave.2") {
                    soundSection
                    biosSection
                }
            } footer: {
                Text("Tudo o que você muda aqui vale para todos os jogos, exceto o layout dos botões e o modo do analógico, que também podem ser escolhidos por jogo.")
            }
        }
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One line of the main list: opens a page with that group of settings.
    private func category<Page: View>(_ title: String, icon: String, summary: String? = nil,
                                      @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink {
            Form {
                page()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack {
                Label(title, systemImage: icon)
                if let summary = summary {
                    Spacer()
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var orientationSummary: String {
        switch settings.orientationMode {
        case .auto: return "Automática"
        case .portrait: return "Retrato"
        case .landscape: return "Paisagem"
        }
    }

    private var softResetSummary: String {
        if settings.softResetCombo == .off { return "Desligado" }
        return settings.softResetInstant ? "Na hora" : "Segurando"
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
                Toggle("Reiniciar na hora, sem segurar", isOn: $settings.softResetInstant)
                if !settings.softResetInstant {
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
            }
        } header: {
            Text("Soft reset")
        } footer: {
            if settings.softResetCombo != .off && settings.softResetInstant {
                Text("Atenção: com \"sem segurar\", o jogo reinicia no instante em que a combinação é apertada, e o que não foi salvo dentro do jogo se perde. Com uma combinação curta, como Start + Select, é fácil reiniciar sem querer. Enquanto a combinação está apertada, o jogo não recebe esses botões. Também há o item Soft reset no menu.")
            } else {
                Text("Segure a combinação para reiniciar o jogo, como no console. Enquanto a combinação está apertada, o jogo não recebe esses botões. Também há o item Soft reset no menu.")
            }
        }
    }

    // MARK: - Screen and controls

    private var displaySection: some View {
        Section {
            Toggle("Suavizar a imagem", isOn: $settings.smoothScreen)
        } header: {
            Text("Imagem")
        }
    }

    private var touchButtonsSection: some View {
        Section {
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
            Text("Botões na tela: aparência")
        }
    }

    // MARK: - Orientation and full screen

    private var orientationSection: some View {
        Section {
            Picker("Orientação do jogo", selection: $settings.orientationMode) {
                ForEach(OrientationMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            Toggle("Tela cheia em paisagem", isOn: $settings.landscapeFullscreen)
            if settings.landscapeFullscreen {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Esticar a imagem")
                        Spacer()
                        Text(stretchLabel)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.landscapeStretch, in: 0...1, step: 0.05)
                }
            }
        } header: {
            Text("Orientação e tela cheia")
        } footer: {
            Text("A orientação vale só dentro do jogo. Na tela cheia (só em paisagem), a imagem ocupa toda a altura da tela e os botões ficam por cima dela. Em 0% a imagem mantém a proporção original do GBA, com faixas pretas nas laterais; quanto mais você estica, mais ela preenche a largura, e mais distorcida fica.")
        }
    }

    private var stretchLabel: String {
        let percent = Int((settings.landscapeStretch * 100).rounded())
        return percent == 0 ? "0% (proporção original)" : "\(percent)%"
    }

    // MARK: - On-screen buttons

    private var layoutSection: some View {
        Section {
            NavigationLink {
                LayoutsView(settings: settings, library: library)
            } label: {
                Label("Botões na tela", systemImage: "gamecontroller")
            }
        } footer: {
            Text("Mova, redimensione, adicione e remova botões (avanço rápido, salvar e carregar rápido, soft reset, turbo...). Guarde layouts com nome e escolha qual cada jogo usa. Dentro do jogo, o atalho está em Menu > Editar botões na tela.")
        }
    }

    private var controllerSection: some View {
        Section {
            NavigationLink {
                ControllerSettingsView(settings: settings, library: library)
            } label: {
                Label("Controle Bluetooth", systemImage: "gamecontroller.fill")
            }
        } footer: {
            Text("Escolha o que cada botão do controle faz, veja se o iPhone reconhece o seu controle e esconda os botões da tela quando houver um controle conectado.")
        }
    }

    // MARK: - Quick save / load

    private var quickSection: some View {
        Section {
            Toggle("Salvar em slots rotativos", isOn: $settings.quickSaveRotating)
            if settings.quickSaveRotating {
                Stepper("Usar os slots 1 a \(settings.quickRotationSlots)", value: $settings.quickRotationSlots, in: 2...QuickSlots.slotCount)
            } else {
                Picker("Slot do salvar rápido", selection: $settings.quickSaveSlot) {
                    ForEach(1...QuickSlots.slotCount, id: \.self) { slot in
                        Text("Slot \(slot)").tag(slot)
                    }
                }
            }
            Toggle("Carregar o estado mais recente", isOn: $settings.quickLoadMostRecent)
            if !settings.quickLoadMostRecent {
                Picker("Slot do carregar rápido", selection: $settings.quickLoadSlot) {
                    ForEach(1...QuickSlots.slotCount, id: \.self) { slot in
                        Text("Slot \(slot)").tag(slot)
                    }
                }
            }
            Toggle("Perguntar antes de carregar", isOn: $settings.quickLoadConfirm)
            Toggle("Perguntar antes do soft reset (botão)", isOn: $settings.softResetButtonConfirm)
        } header: {
            Text("Salvar e carregar rápido")
        } footer: {
            Text("Valem para os botões \"Salvar rápido\", \"Carregar rápido\" e \"Soft reset\", que você adiciona em Botões na tela. No modo rotativo, cada salvamento usa o primeiro slot vazio entre os primeiros slots e, quando todos estão usados, o mais antigo; os slots seguintes nunca são tocados. \"Mais recente\" olha todos os 10 slots. Estados salvos não funcionam durante o link.")
        }
    }

    // MARK: - Resume, sound, BIOS

    private var resumeSection: some View {
        Section {
            Toggle("Continuar de onde parei", isOn: $settings.autoResume)
        } header: {
            Text("Retomar o jogo")
        } footer: {
            Text("\"Continuar de onde parei\" retoma o jogo exatamente onde estava ao abri-lo de novo (só se você não tiver salvado dentro do jogo depois; nesse caso vale o save do jogo).")
        }
    }

    private var soundSection: some View {
        Section {
            Toggle("Respeitar o modo silencioso", isOn: $settings.respectSilentSwitch)
        } header: {
            Text("Som")
        }
    }

    private var biosSection: some View {
        Section {
            Text("BIOS opcional: copie o arquivo gba_bios.bin para a pasta BIOS do app (app Arquivos > No meu iPhone > GBA Emu > BIOS). Sem ele, o emulador usa uma BIOS interna compatível.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("BIOS")
        }
    }
}
