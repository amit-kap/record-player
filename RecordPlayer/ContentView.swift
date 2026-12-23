import OSLog
import SwiftUI

struct ContentView: View {
    @State private var turntable = Launch.setup.model
    @State private var mediaKeys = MediaKeys()
    /// The saved camera view.
    @State private var cameraView = UserDefaults.standard.string(forKey: ContentView.cameraKey)
        .flatMap(TurntableCameraView.init) ?? .top
    @State private var adjustedPoses: [TurntableCameraView: CameraPose] = [:]
    @State private var isAdjustingCamera = false
    /// Whether the playback panel shows: the saved choice, or a launch flag's for that launch only. Plain state
    /// rather than `@AppStorage`, so a toggle's animation reaches the transition.
    /// Until Apple Music can play it always shows, since it holds the steps to connect.
    @State private var isPlaybackShown = !ContentView.isConnected || (ContentView.hudFlag
        ?? UserDefaults.standard.object(forKey: ContentView.playbackKey) as? Bool ?? true)
    /// Whether the look and feel panel shows instead. It starts hidden at every launch; `--look` shows it.
    @State private var isLookShown = ContentView.isConnected && ContentView.lookFlag
    /// The saved theme: the place the deck stands in.
    @State private var place = DeckPlace.flagged
        ?? UserDefaults.standard.string(forKey: ContentView.placeKey).flatMap(DeckPlace.init) ?? .initial
    /// The saved skin. Up to 1.1 skins were called themes, and were saved as that.
    @State private var skin = TurntableSkin.named(
        UserDefaults.standard.string(forKey: ContentView.skinKey) ?? UserDefaults.standard.string(forKey: "theme")
    ) ?? .studio
    @State private var pointer = PointerActivity()
    /// Whether the panel shows the controls rather than the steps to connect Apple Music.
    @State private var showsControls = ContentView.isConnected
    /// Bumped by File > Search Apple Music: the panel turns to the search and focuses its field.
    @State private var searchRequest = 0

    private static var isConnected: Bool {
        Launch.setup.connection.map { $0.state == .connected || $0.state == .checking } ?? true
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    private let network = NetworkStatus.shared
    /// Notices the user dismissed, kept hidden until their cause changes.
    @State private var dismissedNotices: Set<Notice> = []
    @State private var isBackOnlineShown = false
    @State private var wasOfflineShown = false

    var body: some View {
        HUDFramedTurntable(
            model: turntable, place: place, skin: skin, cameraView: cameraView, adjustedPoses: adjustedPoses,
            leftRoom: isLookShown ? 1 : 0, room: isPlaybackShown ? 1 : 0
        )
            // With reduced motion the deck moves at once, while the panels only fade.
            .animation(reduceMotion ? nil : HUDMotion.panel(reduceMotion: false), value: isPlaybackShown)
            .animation(reduceMotion ? nil : HUDMotion.panel(reduceMotion: false), value: isLookShown)
            .frame(minWidth: HUDLayout.minimumSize.width, minHeight: HUDLayout.minimumSize.height)
            .overlay(alignment: .trailing) {
                if isPlaybackShown {
                    playbackPanel
                        .padding(HUDLayout.inset)
                        // As high as the look and feel panel, which starts below the window's own buttons.
                        .padding(.top, HUDLayout.panelTop - HUDLayout.inset)
                        .ignoresSafeArea()
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .overlay(alignment: .leading) {
                if isLookShown {
                    HUDLookPanel(place: $place, skin: $skin, cameraView: $cameraView, hide: toggleLook)
                        .hudPanelShape()
                        .padding(HUDLayout.inset)
                        // Below the window's own buttons.
                        .padding(.top, HUDLayout.panelTop - HUDLayout.inset)
                        .ignoresSafeArea()
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
            }
            .overlay(alignment: .topLeading) {
                if !isLookShown {
                    // Mirrors the playback button at the top right.
                    HUDShowButton(
                        symbol: "slider.vertical.3", label: "Show look and feel", help: "Show look and feel (L)",
                        pointer: pointer, show: toggleLook
                    )
                        .padding(.top, HUDLayout.showButtonTop)
                        .padding(.leading, 25)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !isPlaybackShown {
                    // Where the panel's own close button sits, so opening and closing stay in one place.
                    HUDShowButton(
                        symbol: "music.note", label: "Show playback", help: "Show playback (H)",
                        pointer: pointer, show: togglePlayback
                    )
                        .padding(.top, HUDLayout.showButtonTop)
                        .padding(.trailing, 25)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                // Centred over the deck, clear of the playback panel.
                if let toast {
                    HUDToast(toast: toast, act: actOnToast, dismiss: dismissToast)
                        .padding(.top, HUDLayout.inset)
                        .padding(.horizontal, HUDLayout.inset)
                        .padding(.trailing, isPlaybackShown ? HUDLayout.rightRoom - HUDLayout.inset : 0)
                        .padding(.leading, isLookShown ? HUDLayout.leftRoom - HUDLayout.inset : 0)
                        .ignoresSafeArea()
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(HUDMotion.panel(reduceMotion: reduceMotion), value: toast)
            .onContinuousHover { _ in pointer.moved() }
            .onAppear { pointer.moved() }
            .overlay(alignment: .topTrailing) {
                if isAdjustingCamera {
                    CameraAdjustPanel(
                        view: cameraView,
                        original: turntable.spec.pose(for: cameraView),
                        pose: Binding(
                            get: { adjustedPoses[cameraView] ?? turntable.spec.pose(for: cameraView) },
                            set: { adjustedPoses[cameraView] = $0 }
                        ),
                        save: { CameraPoseStore.save(adjustedPoses, deck: turntable.spec.id) },
                        reset: {
                            adjustedPoses[cameraView] = nil
                            CameraPoseStore.save(adjustedPoses, deck: turntable.spec.id)
                        }
                    )
                    .padding(.top, 36)
                    .padding(.trailing, isPlaybackShown ? HUDLayout.rightRoom : 16)
                    .transition(.opacity)
                }
            }
            .onAppear { adjustedPoses = CameraPoseStore.load(deck: turntable.spec.id) }
            .onChange(of: place) { UserDefaults.standard.set(place.rawValue, forKey: Self.placeKey) }
            .onChange(of: skin) { UserDefaults.standard.set(skin.id, forKey: Self.skinKey) }
            .onChange(of: cameraView) { UserDefaults.standard.set(cameraView.rawValue, forKey: Self.cameraKey) }
            .background { keyboardShortcuts }
            .focusedSceneValue(\.deck, menuActions)
            .onAppear { mediaKeys.connect(to: turntable) }
            .task { await Launch.setup.connection?.start() }
            .task(id: showsControls) { if showsControls { await loadAppleMusic() } }
            .onChange(of: Launch.setup.connection?.state) { connectionChanged() }
            .onChange(of: notice) { _, new in if new == .offline { wasOfflineShown = true } }
            .onChange(of: network.quality) { old, new in networkChanged(from: old, to: new) }
            .onChange(of: turntable.isStreamStalled) { _, stalled in if !stalled { dismissedNotices.remove(.stalled) } }
            .onChange(of: turntable.mediaKeysKey) { mediaKeys.update(from: turntable) }
        #if DEBUG
            .task {
                if CommandLine.arguments.contains("--adjust") { isAdjustingCamera = true }
                if CommandLine.arguments.contains("--musickit-test") { MusicKitTestWindow.show() }
                // `--switch-skin <id>` fades to that skin two seconds after launch, for checking the change.
                if let flag = CommandLine.arguments.firstIndex(of: "--switch-skin"), CommandLine.arguments.count > flag + 1,
                   let target = TurntableSkin.named(CommandLine.arguments[flag + 1]) {
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        skin = target
                    }
                }
                // `--switch-place <name>` moves the deck to that place six seconds after launch, for checking the change.
                if let flag = CommandLine.arguments.firstIndex(of: "--switch-place"), CommandLine.arguments.count > flag + 1,
                   let target = DeckPlace(rawValue: CommandLine.arguments[flag + 1]) {
                    Task {
                        try? await Task.sleep(for: .seconds(6))
                        place = target
                    }
                }
                // `--panel-window` shows a copy of the playback panel in a window of its own, for screenshots of a
                // covered app.
                if CommandLine.arguments.contains("--panel-window") {
                    let window = NSWindow(
                        contentRect: NSRect(x: 80, y: 80, width: 332, height: 800), styleMask: [.titled],
                        backing: .buffered, defer: false
                    )
                    window.title = "Playback panel"
                    window.appearance = NSAppearance(named: .darkAqua)
                    window.contentView = NSHostingView(
                        rootView: HUDDetailPanel(model: turntable, source: Launch.setup.source, choose: load, hide: {})
                            .hudGlass(panel: true)
                            .padding(16)
                            .background(Color.black)
                    )
                    window.orderFront(nil)
                    window.isReleasedWhenClosed = false
                }
                // `--pick <title>` loads the first album found for that title and plays it, without saving it.
                if let flag = CommandLine.arguments.firstIndex(of: "--pick"), CommandLine.arguments.count > flag + 1,
                   let source = Launch.setup.source {
                    let title = CommandLine.arguments[flag + 1]
                    do {
                        // A library match first, else the first Apple Music album a search finds.
                        let found = try await (source.canSearch ? source.search(title) : source.browse()).first(where: { $0.title.localizedStandardContains(title) })
                        let searched = found == nil ? try await source.search(title).first { $0.kind == .album } : nil
                        guard let choice = found ?? searched
                        else { FileHandle.standardError.write(Data("pick: no \(title)\n".utf8)); return }
                        let record = try await source.record(for: choice)
                        FileHandle.standardError.write(Data("pick: \(record.title), \(record.tracks.count) tracks\n".utf8))
                        turntable.load(record)
                        try? await Task.sleep(for: .seconds(3))
                        // `--track N` starts from track N (from 1).
                        if let at = CommandLine.arguments.firstIndex(of: "--track"), CommandLine.arguments.count > at + 1,
                           let number = Int(CommandLine.arguments[at + 1]) {
                            turntable.play(track: number - 1)
                        } else {
                            turntable.togglePlay()
                        }
                        try? await Task.sleep(for: .seconds(20))
                        FileHandle.standardError.write(Data("pick: playing \(turntable.isPlaying), time \(Int(turntable.elapsedSeconds)) s, problem \(turntable.problem?.message ?? "none")\n".utf8))
                    } catch {
                        FileHandle.standardError.write(Data("pick: failed \(error)\n".utf8))
                    }
                }
                // `--autoplay` presses start after launch, for checking the playing state on screen.
                if CommandLine.arguments.contains("--autoplay") {
                    try? await Task.sleep(for: .seconds(1.5))
                    turntable.togglePlay()
                    try? await Task.sleep(for: .seconds(2.5))
                    turntable.nextTrack()
                    // `--view side` then glides to that view, for checking a change of view on screen.
                    if let flag = CommandLine.arguments.firstIndex(of: "--view"),
                       CommandLine.arguments.count > flag + 1,
                       let view = TurntableCameraView(rawValue: CommandLine.arguments[flag + 1]) {
                        cameraView = view
                    }
                }
            }
        #endif
    }

    /// The controls, or until Apple Music can play, the steps to connect it. When the last step is done, the ticks
    /// show for a moment, then the controls push the steps out to the left; when Apple Music is lost, the steps come back
    /// from the left. It is the same push as between the library and the player (`HUDDetailPanel`).
    private var playbackPanel: some View {
        ZStack {
            if showsControls {
                HUDDetailPanel(
                    model: turntable, source: Launch.setup.source, searchRequest: searchRequest,
                    choose: load, hide: togglePlayback
                )
                    .pushesWhole()
                    .transition(screenPush(from: HUDLayout.detailWidth))
            } else if let connection = Launch.setup.connection {
                ConnectionPanel(connection: connection, hide: togglePlayback)
                    .pushesWhole()
                    .transition(screenPush(from: -HUDLayout.detailWidth))
            }
        }
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity)
        .clipped()
        .hudGlass(panel: true)
        // The glass stays put while its content moves through it.
        .hudPanelShape()
    }

    /// A screen that comes from one side and leaves to the same side: the steps live left of the controls.
    private func screenPush(from x: CGFloat) -> AnyTransition { reduceMotion ? .opacity : .offset(x: x) }

    private func connectionChanged() {
        guard let state = Launch.setup.connection?.state else { return }
        switch state {
        case .connected:
            guard !showsControls else { return }
            Task {
                // While the ticks show, the last record and its cover load, so the controls push in whole, cover
                // and all, instead of the player and its cover arriving after them.
                let ticked = ContinuousClock.now
                await prepareControls()
                try? await Task.sleep(until: ticked + .seconds(0.9))
                withAnimation(HUDMotion.panel(reduceMotion: reduceMotion)) { showsControls = true }
            }
        case .checking:
            break
        default:
            withAnimation(HUDMotion.panel(reduceMotion: reduceMotion)) { showsControls = false }
            // The steps must be seen, so a hidden playback panel opens, in place of the look and feel.
            if !isPlaybackShown {
                withAnimation(HUDMotion.panel(reduceMotion: reduceMotion)) {
                    isLookShown = false
                    isPlaybackShown = true
                }
            }
        }
    }

    /// The notices about the network and the stream, most urgent first.
    private enum Notice: Hashable {
        case offline, stalled, limited, backOnline
    }

    /// The notice to show now, when no playback problem is showing.
    private var notice: Notice? {
        let candidate: Notice? = if network.quality == .offline {
            .offline
        } else if turntable.isStreamStalled {
            .stalled
        } else if network.quality == .limited {
            .limited
        } else if isBackOnlineShown {
            .backOnline
        } else {
            nil
        }
        return candidate.flatMap { dismissedNotices.contains($0) ? nil : $0 }
    }

    /// The alert to show, by priority: a playback problem, then offline, stalled, limited, back online.
    private var toast: Toast? {
        #if DEBUG
        if let forced = Self.forcedToast { return forced }
        #endif
        if let problem = turntable.problem { return Self.toast(for: problem) }
        return noticeToast
    }

    #if DEBUG
    /// `--toast <name>` shows one alert and keeps it, for checking each on screen: offline, hotspot, waiting,
    /// waiting-slow, back-online, refused, timeout, offline-play, no-subscription, no-access, not-found.
    private static let forcedToast: Toast? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--toast"), arguments.count > flag + 1 else { return nil }
        let refused = RecordSourceProblem.failed(
            title: "Couldn\u{2019}t play \u{201C}Slow Burn\u{201D}",
            detail: "Apple Music wouldn\u{2019}t play it. Try again, or pick another song.", reason: "The item is not available."
        )
        let timeout = RecordSourceProblem.failed(
            title: "\u{201C}Slow Burn\u{201D} didn\u{2019}t start", detail: "Apple Music took too long to answer."
        )
        return switch arguments[flag + 1] {
        case "offline": notice(.offline, limited: false)
        case "hotspot": notice(.limited, limited: true)
        case "waiting": notice(.stalled, limited: false)
        case "waiting-slow": notice(.stalled, limited: true)
        case "back-online": notice(.backOnline, limited: false)
        case "refused": toast(for: refused)
        case "timeout": toast(for: timeout)
        case "offline-play": toast(for: .offline)
        case "no-subscription": toast(for: .noSubscription)
        case "no-access": toast(for: .accessDenied)
        default: nil
        }
    }()
    #endif

    private var noticeToast: Toast? {
        notice.flatMap { Self.notice($0, limited: network.quality == .limited) }
    }

    /// A playback problem: red, with the button that deals with it.
    private static func toast(for problem: RecordSourceProblem) -> Toast {
        let symbol = switch problem {
        case .offline: "wifi.slash"
        case .noSubscription: "music.note"
        case .accessDenied: "lock.fill"
        case .failed, .unavailable: "exclamationmark.triangle.fill"
        }
        let action = switch problem.fix {
        case .retry: "Try again"
        case .openMusic: "Open Music"
        case .openSettings: "Open Settings"
        }
        return Toast(
            symbol: symbol, tone: .stopped, title: problem.title, detail: problem.detail, help: problem.reason,
            actionTitle: action
        )
    }

    /// A connection notice: no button, it goes away when its cause does. `limited` picks the stall's wording.
    private static func notice(_ notice: Notice, limited: Bool) -> Toast {
        switch notice {
        case .offline:
            Toast(
                symbol: "wifi.slash", tone: .stopped, title: "No internet connection",
                detail: "This Mac is offline. Music plays again once it reconnects."
            )
        case .stalled:
            Toast(
                symbol: "hourglass", tone: .warning, title: "Waiting for Apple Music\u{2026}",
                detail: limited
                    ? "This connection is too slow to stream smoothly."
                    : "The song will carry on as soon as it catches up."
            )
        case .limited:
            Toast(
                symbol: "personalhotspot", tone: .warning, title: "You\u{2019}re on a hotspot",
                detail: "Songs may pause or skip on this kind of connection."
            )
        case .backOnline:
            Toast(
                symbol: "wifi", tone: .fixed, title: "Internet connection is back",
                detail: "This Mac is online again, so music can play."
            )
        }
    }

    /// The alert's button: try the start again, or open what fixes it.
    private func actOnToast() {
        switch turntable.problem?.fix {
        case .retry: turntable.retry()
        case .openMusic: AppleMusicConnection.openMusic()
        case .openSettings: AppleMusicConnection.openSettings()
        case nil: break
        }
    }

    private func dismissToast() {
        if turntable.problem != nil {
            turntable.dismissProblem()
        } else if let notice {
            dismissedNotices.insert(notice)
        }
    }

    /// A dismissed offline or limited notice comes back with the next change; going back online is told once, and
    /// only after the offline notice was shown.
    private func networkChanged(from old: NetworkStatus.Quality, to new: NetworkStatus.Quality) {
        dismissedNotices.remove(.offline)
        if new != .limited { dismissedNotices.remove(.limited) }
        guard old == .offline, new != .offline, wasOfflineShown else {
            if new == .offline { isBackOnlineShown = false }
            return
        }
        wasOfflineShown = false
        dismissedNotices.remove(.backOnline)
        isBackOnlineShown = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            isBackOnlineShown = false
        }
    }

    /// Puts the last album back once Apple Music can play. A first launch starts empty, on the Browse screen. Only an
    /// Apple Music catalog album is put back (Amit, 2026-11-30).
    private func loadAppleMusic() async {
        guard turntable.record == nil, let appleMusic = Launch.setup.appleMusic else { return }
        guard case .record(let id) = LastRecord.saved, id.hasPrefix("music:catalog-album:"), let last = await appleMusic.record(id: id),
              turntable.record == nil else { return }
        turntable.place(last)
    }

    /// Puts the last record back and loads its cover at the player's size, so the controls push in whole. Right
    /// after access is allowed Apple Music still fetches its token, the album and the cover. After two seconds the
    /// controls come anyway, with the empty cover, and a late cover fades in when it lands.
    private func prepareControls() async {
        let pixels = Int((HUDLayout.coverSide * displayScale).rounded(.up))
        let logger = Logger(subsystem: "com.amitka.recordplayer", category: "connection")
        let start = ContinuousClock.now
        // Whichever ends first: the loading, or two seconds.
        let (done, finish) = AsyncStream<Void>.makeStream()
        Task {
            await loadAppleMusic()
            logger.notice("prepare: record \(turntable.record?.title ?? "none", privacy: .public) after \(ContinuousClock.now - start, privacy: .public)")
            let cover = await turntable.record?.artwork?.image(pixels: pixels)
            logger.notice("prepare: cover \(cover == nil ? "missing" : "loaded", privacy: .public) after \(ContinuousClock.now - start, privacy: .public)")
            finish.yield()
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            finish.yield()
        }
        for await _ in done { break }
        logger.notice("prepare: controls push in after \(ContinuousClock.now - start, privacy: .public)")
    }

    /// Loading a record by hand is the user's choice, so it is saved.
    private func load(_ record: Record?) {
        turntable.load(record)
        LastRecord.save(record)
    }

    private static let playbackKey = "hudShown"
    private static let placeKey = "place"
    private static let skinKey = "skin"
    private static let cameraKey = "cameraView"

    /// `--look` (debug) shows the look and feel panel at launch, in place of the playback panel.
    private static var lookFlag: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--look")
        #else
        false
        #endif
    }

    /// `--hud` and `--no-hud` show or hide the playback panel for one launch, for checking both on screen.
    private static var hudFlag: Bool? {
        #if DEBUG
        if CommandLine.arguments.contains("--no-hud") { return false }
        if CommandLine.arguments.contains("--look") { return false }
        if CommandLine.arguments.contains("--hud") { return true }
        #endif
        return nil
    }

    /// A toggle is the user's choice, so it is saved. Showing one panel hides the other.
    private func togglePlayback() {
        withAnimation(HUDMotion.panel(reduceMotion: reduceMotion)) {
            isPlaybackShown.toggle()
            if isPlaybackShown { isLookShown = false }
        }
        UserDefaults.standard.set(isPlaybackShown, forKey: Self.playbackKey)
        // The button that brings it back shows for a moment, even when the pointer is elsewhere.
        pointer.moved()
    }

    /// The look and feel panel is for a moment's change, so whether it shows is not saved.
    private func toggleLook() {
        withAnimation(HUDMotion.panel(reduceMotion: reduceMotion)) {
            isLookShown.toggle()
            if isLookShown, isPlaybackShown {
                isPlaybackShown = false
                UserDefaults.standard.set(false, forKey: Self.playbackKey)
            }
        }
        pointer.moved()
    }

    /// What the menu bar shows and does; every key the app answers to is a menu item (`DeckCommands`).
    private var menuActions: DeckMenuActions {
        DeckMenuActions(
            isPlaying: turntable.isPlaying,
            playPause: { turntable.togglePlay() },
            next: { turntable.nextTrack() },
            previous: { turntable.previousTrack() },
            isPlaybackShown: isPlaybackShown,
            togglePlayback: togglePlayback,
            isLookShown: isLookShown,
            toggleLook: toggleLook,
            cameraView: $cameraView,
            place: $place,
            skin: $skin,
            canSearch: showsControls,
            search: showSearch
        )
    }

    /// Opens the playback panel on the search, with its field focused.
    private func showSearch() {
        guard showsControls else { return }
        if !isPlaybackShown { togglePlayback() }
        searchRequest += 1
    }

    /// The camera tool has a key of its own, not in the menus.
    private var keyboardShortcuts: some View {
        Button("Adjust camera") { withAnimation(.easeOut(duration: 0.15)) { isAdjustingCamera.toggle() } }
            .keyboardShortcut("a", modifiers: [])
            .opacity(0)
    }
}

/// What the app starts with: Apple Music, whose albums load after launch. Debug builds play the bundled test records
/// instead with `--test-records` or `--record <folder>`, for checks that need no Apple Music (and the unsigned
/// `dev-build.sh` app, which MusicKit refuses).
@MainActor
private enum Launch {
    static let setup: (
        model: TurntableModel, source: RecordSource?, appleMusic: AppleMusicPlayback?, connection: AppleMusicConnection?
    ) = {
        #if DEBUG
        let arguments = CommandLine.arguments
        // A snapshot renders its own scene; the app never plays for it.
        if arguments.contains("--snapshot") { return (TurntableModel(), nil, nil, nil) }
        if arguments.contains("--test-records") || arguments.contains("--record") {
            guard let library = LocalPlayback.testLibrary() else { return (TurntableModel(), nil, nil, nil) }
            library.playback.isMuted = arguments.contains("--mute")
            let first = LastRecord.initial(from: library.records, preferred: library.preferred)
            library.playback.load(first)
            let source = FixedRecordSource(records: library.records)
            // With `--connection <state>` the sign-in steps show too, for checking them without Apple Music.
            let connection = arguments.contains("--connection") ? AppleMusicConnection() : nil
            return (TurntableModel(playback: library.playback, record: first), source, nil, connection)
        }
        #endif
        let appleMusic = AppleMusicPlayback()
        return (TurntableModel(playback: appleMusic), appleMusic, appleMusic, AppleMusicConnection())
    }()
}

private extension View {
    /// A panel's content that moves as one piece in the push: its layout is settled as a group, so the cover can't
    /// arrive ahead of the text, and with Reduce Motion the fade applies to the flattened content, so the cover can't
    /// show at full strength while the rest is still faint.
    func pushesWhole() -> some View {
        geometryGroup().compositingGroup()
    }
}
