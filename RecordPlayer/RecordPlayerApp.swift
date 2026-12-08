import SwiftUI

@main
struct RecordPlayerApp: App {
    init() {
        #if DEBUG
        // `--fresh` clears every saved setting (last record, recent covers, panel choices) before anything reads
        // them, so the app opens as on a first launch. Apple Music permission is the system's and stays.
        if CommandLine.arguments.contains("--fresh"), let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        // Command-line renders and checks run without waiting for a window.
        Task { @MainActor in
            if await TurntableSnapshot.runIfRequested() { exit(0) }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Record Player") { AboutPanel.show() }
            }
            // MusicKit can't sign out or give up access itself; turning access off in System Settings is the
            // disconnect. macOS then reopens the app, which comes back on the steps to connect.
            CommandGroup(after: .appSettings) {
                Button("Disconnect Apple Music\u{2026}") { AppleMusicConnection.openSettings() }
            }
        }
        #if DEBUG
        .commands { MusicKitTestCommands() }
        #endif
    }
}
