import SwiftUI

/// The game screen: picture, on-screen controls and the small bar with Menu / fast forward.
/// Portrait and landscape have their own layouts.
struct EmulatorScreen: View {
    @ObservedObject var session: EmulatorSession
    @ObservedObject var settings: SettingsStore
    let onExit: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var showMenu = false

    private let aspect = CGFloat(GBAEngine.width) / CGFloat(GBAEngine.height)

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                if landscape && settings.landscapeFullscreen {
                    fullscreenLayout
                } else if landscape {
                    landscapeLayout
                } else {
                    portraitLayout
                }
                toastOverlay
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

    // MARK: - Layouts

    private var portraitLayout: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 12)
                .frame(height: 46)
            ScreenView(session: session, smooth: settings.smoothScreen)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
            ControlsView(session: session, settings: settings, landscape: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var landscapeLayout: some View {
        // Layer order matters: the controls cover the whole screen, so the top bar must sit
        // above them or its buttons (Menu, fast forward) would never receive a touch.
        ZStack(alignment: .top) {
            ScreenView(session: session, smooth: settings.smoothScreen)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 38)
            ControlsView(session: session, settings: settings, landscape: true)
                .ignoresSafeArea()
            topBar
                .frame(maxWidth: 430)
                .frame(height: 38)
        }
    }

    /// Landscape with the picture as big as possible: it takes the whole height and the controls
    /// are drawn on top of it. The stretch setting (0...1) goes from the original 3:2 shape
    /// (0) to the full width of the screen (1).
    private var fullscreenLayout: some View {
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
            ControlsView(session: session, settings: settings, landscape: true)
                .ignoresSafeArea()
            topBar
                .padding(.horizontal, 12)
                .frame(height: 38)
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
