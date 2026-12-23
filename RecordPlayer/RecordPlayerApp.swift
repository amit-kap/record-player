import SwiftUI

@main
struct RecordPlayerApp: App {
    init() {
        // One deck in one window: no tab bar or tab items in the View and Window menus.
        NSWindow.allowsAutomaticWindowTabbing = false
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
        Window("Record Player", id: "deck") {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        // 16:9, and tall enough for the least height of the content under the title bar.
        .defaultSize(width: 1360, height: 765)
        .windowResizability(.contentMinSize)
        .commands { DeckCommands() }
        #if DEBUG
        .commands { MusicKitTestCommands() }
        #endif
    }
}
