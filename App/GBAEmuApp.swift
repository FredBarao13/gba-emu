import SwiftUI

@main
struct GBAEmuApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var library = GameLibrary()
    @StateObject private var settings = SettingsStore()

    var body: some Scene {
        WindowGroup {
            HomeView(library: library, settings: settings)
        }
    }
}
