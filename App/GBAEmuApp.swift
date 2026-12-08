import SwiftUI

@main
struct GBAEmuApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var library = GameLibrary()
    @StateObject private var settings = SettingsStore()

    init() {
        // Signs in again with the saved token, but only when the player uses the feature.
        if UserDefaults.standard.bool(forKey: "achievementsEnabled") {
            AchievementsManager.shared.restoreSession()
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView(library: library, settings: settings)
        }
    }
}
