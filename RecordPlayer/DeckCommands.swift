import SwiftUI

/// What the menu bar acts on. The deck window publishes it while it is in front, so the menus show its state
/// (Play or Pause, the camera view, theme and lighting ticked) and reach its actions.
struct DeckMenuActions {
    var isPlaying: Bool
    var playPause: () -> Void
    var next: () -> Void
    var previous: () -> Void
    var isPlaybackShown: Bool
    var togglePlayback: () -> Void
    var isLookShown: Bool
    var toggleLook: () -> Void
    var cameraView: Binding<TurntableCameraView>
    var theme: Binding<TurntableTheme>
    var lighting: Binding<TurntableLighting>
    /// False until Apple Music is connected, since there is nothing to search before.
    var canSearch: Bool
    var search: () -> Void
}

private struct DeckMenuActionsKey: FocusedValueKey {
    typealias Value = DeckMenuActions
}

extension FocusedValues {
    var deck: DeckMenuActions? {
        get { self[DeckMenuActionsKey.self] }
        set { self[DeckMenuActionsKey.self] = newValue }
    }
}

/// The menu bar: File searches Apple Music, Controls plays, View holds the panels, camera views, themes and lightings, and
/// Help links to the site and the feedback form. Every key the app answers to is listed here.
struct DeckCommands: Commands {
    @FocusedValue(\.deck) private var deck

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Record Player") { AboutPanel.show() }
        }
        // MusicKit can't sign out or give up access itself; turning access off in System Settings is the
        // disconnect. macOS then reopens the app, which comes back on the steps to connect.
        CommandGroup(after: .appSettings) {
            Button("Disconnect Apple Music\u{2026}") { AppleMusicConnection.openSettings() }
        }
        // One deck, one window: no New Window.
        CommandGroup(replacing: .newItem) {
            Button("Search Apple Music\u{2026}") { deck?.search() }
                .keyboardShortcut("f")
                .disabled(deck?.canSearch != true)
        }
        CommandMenu("Controls") {
            Button(deck?.isPlaying == true ? "Pause" : "Play") { deck?.playPause() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(deck == nil)
            Divider()
            Button("Next") { deck?.next() }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(deck == nil)
            Button("Previous") { deck?.previous() }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(deck == nil)
        }
        CommandGroup(before: .toolbar) {
            Button(deck?.isPlaybackShown == true ? "Hide Playback" : "Show Playback") { deck?.togglePlayback() }
                .keyboardShortcut("h", modifiers: [])
                .disabled(deck == nil)
            Button(deck?.isLookShown == true ? "Hide Look & Feel" : "Show Look & Feel") { deck?.toggleLook() }
                .keyboardShortcut("l", modifiers: [])
                .disabled(deck == nil)
            Divider()
            Section("Camera") {
                ForEach(Array(TurntableCameraView.allCases.enumerated()), id: \.element) { index, view in
                    Toggle(view.title, isOn: Binding(
                        get: { deck?.cameraView.wrappedValue == view },
                        set: { _ in deck?.cameraView.wrappedValue = view }
                    ))
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                    .disabled(deck == nil)
                }
            }
            Divider()
            Section("Theme") {
                ForEach(Array(TurntableTheme.all.enumerated()), id: \.element.id) { index, option in
                    Toggle(option.title, isOn: Binding(
                        get: { deck?.theme.wrappedValue == option },
                        set: { _ in deck?.theme.wrappedValue = option }
                    ))
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .disabled(deck == nil)
                }
            }
            Divider()
            Section("Lighting") {
                ForEach(Array(TurntableLighting.all.enumerated()), id: \.element.id) { index, option in
                    Toggle(option.title, isOn: Binding(
                        get: { deck?.lighting.wrappedValue == option },
                        set: { _ in deck?.lighting.wrappedValue = option }
                    ))
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                    .disabled(deck == nil)
                }
            }
            Divider()
        }
        CommandGroup(replacing: .help) {
            Link("Record Player Website", destination: URL(string: "https://record-player.amitkap.com")!)
            Link("Send Feedback\u{2026}", destination: URL(string: "https://tally.so/r/9NW1VK")!)
        }
    }
}
