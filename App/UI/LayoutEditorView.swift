import SwiftUI
import UIKit

/// Where a layout saved as a new one goes: the game being played, or every game.
struct EditorTarget: Equatable {
    let game: String          // ROM file name without extension
    let scope: LayoutScope    // how the game gets its layout right now
}

/// What to edit. Used to present the editor (fullScreenCover(item:)).
struct EditorRequest: Identifiable {
    let id = UUID()
    let preset: LayoutPreset
    let target: EditorTarget?
}

/// Lets the editor's panel reach the touch surface (add / remove / resize act on the view, which
/// knows the real size of the area).
final class ControlsEditorHandle: ObservableObject {
    weak var view: ControlsUIView?
}

/// The touch surface of the editor: the same view the game uses, in editing mode.
struct ControlsEditorSurface: UIViewRepresentable {
    let handle: ControlsEditorHandle
    let items: [ControlItem]
    let landscape: Bool
    let selected: ControlKind?
    let opacity: Double
    let scale: Double
    let onSelect: (ControlKind?) -> Void
    let onChange: ([ControlItem]) -> Void

    func makeUIView(context: Context) -> ControlsUIView {
        let view = ControlsUIView()
        view.editing = true
        handle.view = view
        configure(view)
        return view
    }

    func updateUIView(_ view: ControlsUIView, context: Context) {
        handle.view = view
        configure(view)
    }

    private func configure(_ view: ControlsUIView) {
        view.landscape = landscape
        view.items = items
        view.selectedKind = selected
        view.opacityLevel = CGFloat(opacity)
        view.globalScale = CGFloat(scale)
        view.onSelect = onSelect
        view.onItemsChange = onChange
    }
}

/// The button editor: drag a button to move it, pick it to change its size or remove it, add
/// the extra buttons, reset, and save the result as a named layout.
///
/// The layout holds portrait and landscape together. The screen shows the orientation the
/// iPhone is in; "Girar" switches to the other one so both can be edited.
struct LayoutEditorView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject private var store = LayoutStore.shared
    @StateObject private var handle = ControlsEditorHandle()

    private let original: LayoutPreset
    private let target: EditorTarget?
    private let onClose: () -> Void

    @State private var draft: LayoutPreset
    @State private var selected: ControlKind?
    @State private var showPanel = true
    @State private var message: String?
    @State private var askName = false
    @State private var newName = ""
    @State private var askDiscard = false
    @State private var askReset = false

    private let aspect = CGFloat(GBAEngine.width) / CGFloat(GBAEngine.height)

    init(settings: SettingsStore, original: LayoutPreset, target: EditorTarget?, onClose: @escaping () -> Void) {
        self.settings = settings
        self.original = original
        self.target = target
        self.onClose = onClose
        _draft = State(initialValue: original)
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                if landscape {
                    landscapeEditor(width: proxy.size.width)
                } else {
                    portraitEditor
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onDisappear {
            OrientationController.shared.setEditorOverride(nil)
        }
        .alert("Salvar layout", isPresented: $askName) {
            TextField("Nome do layout", text: $newName)
            Button("Salvar") { saveAsNew() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(nameAlertMessage)
        }
        .confirmationDialog("Descartar as mudanças?", isPresented: $askDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) { onClose() }
            Button("Continuar editando", role: .cancel) {}
        }
        .confirmationDialog("Voltar ao layout original?", isPresented: $askReset, titleVisibility: .visible) {
            Button("Só esta orientação") { resetCurrentOrientation() }
            Button("Retrato e paisagem", role: .destructive) { resetBoth() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os botões voltam para onde estavam no layout original (a barra do topo também volta). Nada é salvo até você tocar em Salvar.")
        }
    }

    // MARK: - Screens

    private var portraitEditor: some View {
        let items = draft.items(landscape: false)
        return VStack(spacing: 0) {
            if draft.topBarVisible(landscape: false) {
                topBarMock
                    .padding(.horizontal, 12)
                    .frame(height: 46)
            }
            ZStack {
                picturePlaceholder
                if showPanel {
                    panel(landscape: false, items: items)
                        .padding(8)
                } else {
                    panelButton
                }
            }
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            surface(landscape: false, items: items)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func landscapeEditor(width: CGFloat) -> some View {
        let items = draft.landscape
        let barVisible = draft.topBarVisible(landscape: true)
        return ZStack(alignment: .top) {
            picturePlaceholder
                .padding(.top, barVisible ? 38 : 0)
            surface(landscape: true, items: items)
                .ignoresSafeArea()
            if barVisible {
                topBarMock
                    .frame(maxWidth: max(220, min(430, width * 0.5)))
                    .frame(height: 38)
            }
            VStack(spacing: 0) {
                Spacer().frame(height: barVisible ? 44 : 8)
                if showPanel {
                    panel(landscape: true, items: items)
                        .frame(maxWidth: 380)
                        .padding(.horizontal, 8)
                } else {
                    panelButton
                }
                Spacer(minLength: 8)
            }
        }
    }

    private func surface(landscape: Bool, items: [ControlItem]) -> some View {
        ControlsEditorSurface(
            handle: handle,
            items: items,
            landscape: landscape,
            selected: selected,
            opacity: settings.controlsOpacity,
            scale: settings.controlsScale,
            onSelect: { kind in
                selected = kind
                message = nil
            },
            onChange: { updated in
                draft.setItems(updated, landscape: landscape)
            }
        )
    }

    private var picturePlaceholder: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.white.opacity(0.07))
            .overlay(
                Text("Imagem do jogo")
                    .font(.footnote)
                    .foregroundColor(Color.white.opacity(0.25))
            )
            .aspectRatio(aspect, contentMode: .fit)
            .allowsHitTesting(false)
    }

    private var topBarMock: some View {
        HStack(spacing: 10) {
            mockCapsule("Menu", symbol: "line.3.horizontal")
            Spacer(minLength: 0)
            mockCapsule("FF \(settings.ffLabel)", symbol: "forward.fill")
        }
        .allowsHitTesting(false)
    }

    private func mockCapsule(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.16)))
            .foregroundColor(.white)
    }

    private var panelButton: some View {
        Button {
            showPanel = true
        } label: {
            Label("Painel", systemImage: "slider.horizontal.3")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.25)))
                .foregroundColor(.white)
        }
    }

    // MARK: - Panel

    private func panel(landscape: Bool, items: [ControlItem]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Button("Cancelar") { cancel() }
                Spacer()
                Text("Editar botões")
                    .font(.headline)
                Spacer()
                Button("Salvar") { save() }
                    .fontWeight(.bold)
            }
            if let message = message {
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    selectionSection(landscape: landscape, items: items)
                    Divider().background(Color.white.opacity(0.3))
                    actionsRow(items: items)
                    Toggle("Barra do topo (Menu e avanço rápido)", isOn: Binding(
                        get: { draft.showTopBar },
                        set: { setTopBar($0, landscape: landscape) }
                    ))
                    .font(.subheadline)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Tamanho geral").font(.subheadline)
                            Spacer()
                            Text("\(Int((settings.controlsScale * 100).rounded()))%")
                                .font(.subheadline)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.controlsScale, in: 0.7...1.4, step: 0.05)
                    }
                    HStack(spacing: 8) {
                        Button {
                            OrientationController.shared.setEditorOverride(landscape ? .portrait : .landscape)
                        } label: {
                            Label(landscape ? "Girar para retrato" : "Girar para paisagem", systemImage: "rotate.right")
                        }
                        .buttonStyle(.bordered)
                        Button {
                            showPanel = false
                        } label: {
                            Label("Ocultar painel", systemImage: "eye.slash")
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.footnote)
                    Text("Este layout tem retrato e paisagem. Você está editando \(landscape ? "a paisagem" : "o retrato"); use Girar para editar a outra. Um botão não pode ficar fora da tela nem em cima de outro.")
                        .font(.caption)
                        .foregroundColor(Color.white.opacity(0.55))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.1, opacity: 0.94)))
        .foregroundColor(.white)
    }

    private func selectionSection(landscape: Bool, items: [ControlItem]) -> some View {
        Group {
            if let kind = selected, let item = items.first(where: { $0.kind == kind }) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(kind.title)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(role: .destructive) {
                            handle.view?.removeItem(kind)
                        } label: {
                            Label("Remover", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .font(.footnote)
                        .disabled(isProtected(kind))
                    }
                    HStack {
                        Text("Tamanho")
                            .font(.subheadline)
                        Slider(value: Binding(
                            get: { item.scale },
                            set: { value in _ = handle.view?.setScale(kind, to: value) }
                        ), in: ControlItem.minScale...ControlItem.maxScale)
                        Text("\(Int((item.scale * 100).rounded()))%")
                            .font(.subheadline)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                    if isProtected(kind) {
                        Text("Com a barra do topo desligada, o botão Menu não pode ser removido.")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.55))
                    } else if !kind.explanation.isEmpty {
                        Text(kind.explanation)
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.55))
                    }
                }
            } else {
                Text("Toque em um botão para escolhê-lo e arraste para mover. Depois mude o tamanho dele ou remova.")
                    .font(.footnote)
                    .foregroundColor(Color.white.opacity(0.7))
            }
        }
    }

    private func actionsRow(items: [ControlItem]) -> some View {
        let missing = ControlsEditing.missingKinds(in: items)
        return HStack(spacing: 8) {
            Menu {
                ForEach(missing) { kind in
                    Button(kind.title) { add(kind) }
                }
            } label: {
                Label("Adicionar", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .disabled(missing.isEmpty)

            Button {
                askReset = true
            } label: {
                Label("Resetar", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)

            Menu {
                Button("Salvar como novo layout…") { askForName() }
            } label: {
                Label("Mais", systemImage: "ellipsis.circle")
            }
            .buttonStyle(.bordered)
        }
        .font(.footnote)
    }

    // MARK: - Actions

    private func isProtected(_ kind: ControlKind) -> Bool {
        return kind == .menu && !draft.showTopBar
    }

    private func add(_ kind: ControlKind) {
        message = nil
        if handle.view?.addItem(kind) == true { return }
        message = "Sem espaço livre para \"\(kind.title)\" nesta orientação. Diminua ou remova algum botão e tente de novo."
    }

    private func setTopBar(_ on: Bool, landscape: Bool) {
        message = nil
        if on {
            draft.showTopBar = true
            return
        }
        // Without the bar, the layout must have its own Menu button (in both orientations).
        let current = draft.items(landscape: landscape)
        if !current.contains(where: { $0.kind == .menu }) {
            guard handle.view?.addItem(.menu) == true else {
                message = "Sem espaço para o botão Menu. Libere um espaço antes de desligar a barra do topo."
                return
            }
        }
        let other = draft.items(landscape: !landscape)
        if !other.contains(where: { $0.kind == .menu }) {
            // Put it where there is room if it is the orientation on screen; for the other one
            // the standard spot is used (it can be moved when that orientation is edited).
            draft.setItems(other + [ControlsDefaults.fallbackMenu(landscape: !landscape)], landscape: !landscape)
        }
        draft.showTopBar = false
    }

    private func resetCurrentOrientation() {
        message = nil
        selected = nil
        let landscape = isLandscapeNow
        draft.setItems(landscape ? ControlsDefaults.landscape : ControlsDefaults.portrait, landscape: landscape)
        // The original layout has no Menu button, so the bar comes back.
        draft.showTopBar = true
    }

    private func resetBoth() {
        message = nil
        selected = nil
        draft.portrait = ControlsDefaults.portrait
        draft.landscape = ControlsDefaults.landscape
        draft.showTopBar = true
    }

    /// The orientation on screen (the editor shows the one the iPhone is in).
    private var isLandscapeNow: Bool {
        return handle.view?.landscape ?? false
    }

    private func cancel() {
        if draft != original {
            askDiscard = true
        } else {
            onClose()
        }
    }

    private func save() {
        message = nil
        if original.isBuiltIn {
            askForName()
            return
        }
        var toSave = draft
        toSave.id = original.id
        if store.save(toSave) {
            onClose()
        } else {
            message = "Não foi possível salvar o layout."
        }
    }

    private func askForName() {
        newName = original.isBuiltIn ? "Meu layout" : store.uniqueName(original.name)
        askName = true
    }

    private var nameAlertMessage: String {
        guard let target = target else {
            return "Dê um nome para este layout."
        }
        if target.scope == .game {
            return "Dê um nome. O layout novo passa a valer só para este jogo."
        }
        return "Dê um nome. O layout novo passa a valer para todos os jogos (dá para mudar em Ajustes > Botões na tela)."
    }

    private func saveAsNew() {
        guard let created = store.create(name: newName, from: draft) else {
            message = "Não foi possível salvar o layout."
            return
        }
        if let target = target {
            if target.scope == .game {
                store.setLayout(created.id, forGame: target.game)
            } else {
                store.setDefault(created.id)
            }
        }
        onClose()
    }
}
