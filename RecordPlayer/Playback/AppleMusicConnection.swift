import AppKit
import MusicKit
import OSLog

/// Whether this Mac can play Apple Music, as three steps the user takes in order: allow access, sign in, subscribe.
/// The playback panel shows these steps until all three are done (see `ConnectionPanel`).
///
/// What macOS reports, tested 2026-11-30:
/// - Before access is allowed, the account can't be read at all (`MusicSubscription.current` throws).
/// - Allow and Don't Allow take effect at once. After Don't Allow the prompt never shows again; only System Settings
///   turns access back on.
/// - A running app never learns of a change made in System Settings: macOS keeps its answer until the app quits, and
///   offers to quit and reopen it. So the steps start over from launch.
/// - Signing in or subscribing in Music arrives through `MusicSubscription.subscriptionUpdates`.
@MainActor
@Observable
final class AppleMusicConnection {
    enum Step: Int, CaseIterable, Sendable {
        case access = 1, signIn, subscription

        var title: String {
            switch self {
            case .access: "Allow access to Apple Music"
            case .signIn: "Sign in to Apple Music"
            case .subscription: "Subscribe to Apple Music"
            }
        }
    }

    enum State: String, Equatable, Sendable {
        /// Not read yet, at launch.
        case checking
        /// Access has never been asked for.
        case notAsked
        /// The user said no, or access is restricted.
        case accessOff
        case notSignedIn
        case noSubscription
        /// Allowed, but the account can't be read without the internet.
        case offline
        /// All three steps are done.
        case connected
    }

    private(set) var state: State = .checking

    var isConnected: Bool { state == .connected }

    /// The step the user is on, or nil when connected or not known yet.
    var currentStep: Step? {
        switch state {
        case .checking, .connected: nil
        case .notAsked, .accessOff, .offline: .access
        case .notSignedIn: .signIn
        case .noSubscription: .subscription
        }
    }

    /// Whether the current step went wrong and needs the user, rather than simply being next.
    var needsAction: Bool { state == .accessOff || state == .notSignedIn || state == .noSubscription }

    private let network = NetworkStatus.shared
    private let logger = Logger(subsystem: "com.amitka.recordplayer", category: "connection")
    @ObservationIgnored private var watching = false

    init() {
        #if DEBUG
        // `--connection <state>` shows that state and never changes it, for checking each one on screen.
        if let flag = CommandLine.arguments.firstIndex(of: "--connection"), CommandLine.arguments.count > flag + 1,
           let forced = State(rawValue: CommandLine.arguments[flag + 1]) {
            state = forced
            isForced = true
            return
        }
        #endif
        // Access is known at once; only the account needs a moment. So a new user never sees the controls first,
        // and a returning one never sees the steps.
        switch MusicAuthorization.currentStatus {
        case .notDetermined: state = .notAsked
        case .authorized: state = .checking
        default: state = .accessOff
        }
    }

    @ObservationIgnored private var isForced = false

    /// Reads the state, then keeps it current while the app runs.
    func start() async {
        guard !isForced, !watching else { return }
        watching = true
        await refresh()
        Task { await followAccount() }
        Task { await recheckWhenActive() }
        Task { await recheckWhenOnline() }
    }

    /// Step 1: shows the system prompt. It shows only once; after a no, `openSettings` is the way back.
    func allowAccess() async {
        guard !isForced else { return }
        _ = await MusicAuthorization.request()
        await refresh()
    }

    /// Steps 2 and 3 happen in Music: signing in, or starting a subscription.
    func openMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Privacy & Security → Media & Apple Music, where access is turned on or off.
    func openSettings() { Self.openSettings() }

    /// Also the way to disconnect: App menu → Disconnect Apple Music.
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Media") else { return }
        NSWorkspace.shared.open(url)
    }

    func refresh() async {
        guard !isForced else { return }
        let next = await Self.read(isOnline: network.isOnline)
        if next != state {
            logger.info("Apple Music connection: \(next.rawValue, privacy: .public)")
            state = next
        }
    }

    private static func read(isOnline: Bool) async -> State {
        switch MusicAuthorization.currentStatus {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .accessOff
        case .authorized: break
        @unknown default: return .accessOff
        }
        guard let subscription = try? await MusicSubscription.current else {
            return isOnline ? .notSignedIn : .offline
        }
        if subscription.canPlayCatalogContent { return .connected }
        if !isOnline { return .offline }
        // ASSUMPTION, not yet tested: an account that could start a subscription is signed in without one. A Mac
        // with no Apple ID signed in may report the same; the test needs a second macOS user or a friend's account.
        return subscription.canBecomeSubscriber ? .noSubscription : .notSignedIn
    }

    /// Signing in or subscribing in Music, while the app runs.
    private func followAccount() async {
        for await _ in MusicSubscription.subscriptionUpdates { await refresh() }
    }

    /// Coming back from Music, or back online, is read again when the app comes to the front.
    private func recheckWhenActive() async {
        for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
            await refresh()
        }
    }

    /// Coming back online reads the account again, since it could not be read without the internet.
    private func recheckWhenOnline() async {
        var wasOnline = network.isOnline
        while !Task.isCancelled {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = network.quality } onChange: { continuation.resume() }
            }
            let isOnline = network.isOnline
            if isOnline, !wasOnline { await refresh() }
            wasOnline = isOnline
        }
    }
}
