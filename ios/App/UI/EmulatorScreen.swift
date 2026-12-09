import SwiftUI

/// The game screen: picture, on-screen controls and the small bar with Menu / fast forward.
/// Portrait and landscape have their own layouts.
struct EmulatorScreen: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let onExit: () -> Void

    @ObservedObject private var layouts = LayoutStore.shared
    @ObservedObject private var hub = ControllerHub.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showMenu = false

    private let aspect = CGFloat(GBAEngine.width) / CGFloat(GBAEngine.height)

    /// The button layout this game uses (its own, the default, or the original).
    private var preset: LayoutPreset {
        return layouts.active(forGame: session.primary.game.stem).preset
    }

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            let layout = preset
            let shownItems = landscape ? layout.landscape : layout.portrait
            // During the link with yourself the J1/J2 switch must be reachable: if the layout has
            // no J1/J2 button of its own, the top bar (which has one) is shown.
            let switchMissing = session.linkMode == .selfLink && !shownItems.contains(where: { $0.kind == .playerSwitch })
            // With a controller the on-screen buttons can be hidden; the top bar (Menu, fast
            // forward) then stays visible so the menu is always reachable by touch too.
            let touchHidden = settings.hideTouchWhenController && hub.hasUsableController
            let barVisible = layout.topBarVisible(landscape: landscape) || switchMissing || touchHidden
            ZStack {
                Color.black.ignoresSafeArea()
                if landscape && settings.landscapeFullscreen {
                    fullscreenLayout(width: proxy.size.width, items: layout.landscape, barVisible: barVisible)
                } else if landscape {
                    landscapeLayout(width: proxy.size.width, items: layout.landscape, barVisible: barVisible)
                } else {
                    portraitLayout(items: layout.portrait, barVisible: barVisible)
                }
                if !barVisible {
                    statusBadge
                }
                toastOverlay
                AchievementToastOverlay()
            }
            .alert(confirmationTitle, isPresented: confirmationBinding) {
                Button(confirmationButton, role: .destructive) {
                    session.resolveConfirmation(accepted: true)
                }
                Button("Cancelar", role: .cancel) {
                    session.resolveConfirmation(accepted: false)
                }
            } message: {
                Text(confirmationMessage)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showMenu, onDismiss: {
            session.setMenuOpen(false)
        }) {
            MenuView(session: session, settings: settings, onExit: onExit)
        }
        .alert("Atenção", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.errorMessage ?? "")
        }
        .onAppear {
            OrientationController.shared.enterGame(mode: settings.orientationMode)
        }
        .onChange(of: settings.orientationMode) { mode in
            OrientationController.shared.enterGame(mode: mode)
        }
        .onDisappear {
            // Also covered by HomeView's onDismiss; doing it twice is harmless.
            OrientationController.shared.leaveGame()
        }
        .onChange(of: session.menuRequested) { requested in
            guard requested else { return }
            session.menuRequested = false
            if !showMenu {
                session.setMenuOpen(true)
                showMenu = true
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                session.appBecameActive()
            case .inactive:
                session.appLeftForeground(background: false)
            case .background:
                session.appLeftForeground(background: true)
            @unknown default:
                break
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { session.errorMessage != nil },
            set: { newValue in
                if !newValue { session.errorMessage = nil }
            }
        )
    }

    // MARK: - Questions (quick load, soft reset button)

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { session.pendingConfirmation != nil },
            set: { newValue in
                // Tapping a button answers first; this only matters if the alert goes away
                // some other way, and then it counts as "no".
                if !newValue { session.resolveConfirmation(accepted: false) }
            }
        )
    }

    private var confirmationTitle: String {
        switch session.pendingConfirmation {
        case .quickLoad(let slot)?: return "Carregar o slot \(slot)?"
        case .softReset?: return "Reiniciar o jogo?"
        case nil: return ""
        }
    }

    private var confirmationMessage: String {
        switch session.pendingConfirmation {
        case .quickLoad?:
            return "O jogo volta ao momento salvo nesse slot. O que você fez desde então se perde (o save atual vai antes para um backup)."
        case .softReset?:
            return "É como apertar o botão de reset do console: o que foi salvo dentro do jogo é mantido, o que não foi salvo se perde."
        case nil:
            return ""
        }
    }

    private var confirmationButton: String {
        switch session.pendingConfirmation {
        case .quickLoad?: return "Carregar"
        case .softReset?: return "Soft reset"
        case nil: return "OK"
        }
    }

    /// What the buttons that do something once (Menu, quick save...) do.
    private func perform(_ kind: ControlKind) {
        switch kind {
        case .menu:
            session.setMenuOpen(true)
            showMenu = true
        case .quickSave:
            session.quickSave()
        case .quickLoad:
            session.requestQuickLoad()
        case .softReset:
            session.requestSoftReset()
        case .playerSwitch:
            session.switchPlayer()
        default:
            break
        }
    }

    @ViewBuilder
    private func controls(landscape: Bool, items: [ControlItem]) -> some View {
        if settings.hideTouchWhenController && hub.hasUsableController {
            // Nothing to touch: an empty area (the picture keeps its place).
            Color.clear.allowsHitTesting(false)
        } else {
            ControlsView(session: session, settings: settings, landscape: landscape, items: items,
                         onAction: { kind in perform(kind) })
        }
    }

    // MARK: - Layouts

    private func portraitLayout(items: [ControlItem], barVisible: Bool) -> some View {
        VStack(spacing: 0) {
            if barVisible {
                topBar
                    .padding(.horizontal, 12)
                    .frame(height: 46)
            }
            ScreenView(session: session, smooth: settings.smoothScreen)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
            controls(landscape: false, items: items)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Width of the Menu / fast-forward bar in landscape. The L and R buttons sit in the top
    /// corners and reach at most about 20% of the width, so the bar stays inside the middle half
    /// of the screen and can never cover them (bigger controls included).
    private func landscapeBarWidth(_ screenWidth: CGFloat) -> CGFloat {
        return max(220, min(430, screenWidth * 0.5))
    }

    private func landscapeLayout(width: CGFloat, items: [ControlItem], barVisible: Bool) -> some View {
        // Layer order matters: the controls cover the whole screen, so the top bar must sit
        // above them or its buttons (Menu, fast forward) would never receive a touch.
        ZStack(alignment: .top) {
            ScreenView(session: session, smooth: settings.smoothScreen)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, barVisible ? 38 : 0)
            controls(landscape: true, items: items)
                .ignoresSafeArea()
            if barVisible {
                topBar
                    .frame(maxWidth: landscapeBarWidth(width))
                    .frame(height: 38)
            }
        }
    }

    /// Landscape with the picture as big as possible: it takes the whole height and the controls
    /// are drawn on top of it. The stretch setting (0...1) goes from the original 3:2 shape
    /// (0) to the full width of the screen (1).
    private func fullscreenLayout(width screenWidth: CGFloat, items: [ControlItem], barVisible: Bool) -> some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                let fullWidth = proxy.size.width
                let fullHeight = proxy.size.height
                // Original 3:2 picture using the whole height (or the whole width if the
                // screen is too square for that, as on some iPads).
                let baseWidth = min(fullHeight * aspect, fullWidth)
                let baseHeight = baseWidth / aspect
                let amount = CGFloat(min(max(settings.landscapeStretch, 0), 1))
                let width = baseWidth + amount * (fullWidth - baseWidth)
                ScreenView(session: session, smooth: settings.smoothScreen, stretch: true)
                    .frame(width: width, height: baseHeight)
                    .position(x: fullWidth / 2, y: fullHeight / 2)
            }
            .ignoresSafeArea()
            // Controls sit above the picture; the top bar above the controls (see landscapeLayout).
            controls(landscape: true, items: items)
                .ignoresSafeArea()
            if barVisible {
                // Centered, not in the corners: the corners belong to the L and R buttons.
                topBar
                    .frame(maxWidth: landscapeBarWidth(screenWidth))
                    .frame(height: 38)
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                session.setMenuOpen(true)
                showMenu = true
            } label: {
                Label("Menu", systemImage: "line.3.horizontal")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
                    .foregroundColor(.white)
            }

            Spacer(minLength: 0)

            if session.linkMode == .selfLink {
                playerSwitch
            } else if session.linkMode == .net {
                Label("Link", systemImage: "link")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(session.netStatus == .netConnected ? Color.green : Color.orange)
            } else if session.isEffectivelyPaused {
                Label("Pausado", systemImage: "pause.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.yellow)
            }

            Spacer(minLength: 0)

            FastForwardButton(session: session, settings: settings)
        }
    }

    private var playerSwitch: some View {
        Button {
            session.switchPlayer()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                Text(session.viewingPartner ? "J2" : "J1")
                    .font(.subheadline.weight(.bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.blue.opacity(0.55)))
            .foregroundColor(.white)
        }
    }

    // MARK: - Status without the top bar

    /// With the top bar hidden, the pause / link state is still shown (text only, not tappable).
    private var statusBadge: some View {
        VStack {
            Group {
                if session.linkMode == .net {
                    Label("Link", systemImage: "link")
                        .foregroundColor(session.netStatus == .netConnected ? Color.green : Color.orange)
                } else if session.isEffectivelyPaused {
                    Label("Pausado", systemImage: "pause.fill")
                        .foregroundColor(.yellow)
                }
            }
            .font(.footnote.weight(.semibold))
            .padding(.top, 6)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    // MARK: - Toast

    private var toastOverlay: some View {
        VStack {
            Spacer().frame(height: 64)
            if let text = session.toast {
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    .foregroundColor(.white)
                    .transition(.opacity)
            }
            Spacer()
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: session.toast)
    }
}

/// Fast-forward button. In "toggle" mode a tap switches it on or off; in "hold" mode the game
/// is fast only while the finger stays on the button.
struct FastForwardButton: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    // A GestureState goes back to false by itself when the gesture ends OR is cancelled (a
    // system gesture, a sheet opening...), so the button can never stay stuck down.
    @GestureState private var pressing = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "forward.fill")
            Text(settings.ffLabel)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Capsule().fill(session.ffActive ? Color.orange : Color.white.opacity(0.16)))
        .foregroundColor(session.ffActive ? Color.black : (session.fastForwardAllowed ? Color.white : Color.white.opacity(0.35)))
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressing) { _, state, _ in
                    state = true
                }
        )
        .onChange(of: pressing) { down in
            session.fastForwardPress(down)
        }
        .onDisappear {
            // Hold mode: leaving the screen while the finger is down must not leave it fast.
            if pressing { session.fastForwardPress(false) }
        }
        .accessibilityLabel("Avanço rápido")
        .accessibilityAddTraits(.isButton)
    }
}
