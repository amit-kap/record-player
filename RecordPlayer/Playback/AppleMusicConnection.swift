import AppKit
import MusicKit
import OSLog

/// Whether this Mac can play Apple Music, as two steps the user takes in order: allow access, then sign in with an Apple Music subscription.
/// The playback panel shows these steps until both are done (see `ConnectionPanel`).
///
/// What macOS reports, tested 2026-11-30:
/// - Before access is allowed, the account can't be read at all (`MusicSubscription.current` throws).
/// - Allow and Don't Allow take effect at once. After Don't Allow the prompt never shows again; only System Settings
///   turns access back on.
/// - A running app never learns of a change made in System Settings: macOS keeps its answer until the app quits, and
///   offers to quit and reopen it. So the steps start over from launch.
/// - macOS does not say whether the Mac has no Apple ID or an Apple ID without a subscription, so both are one state
///   (`noAccount`) and one step.
/// - Signing in or subscribing in Music arrives through `MusicSubscription.subscriptionUpdates`.
@MainActor
@Observable
final class AppleMusicConnection {
    enum Step: Int, CaseIterable, Sendable {
        case access = 1, account

        var title: String {
            switch self {
            case .access: "Allow access to Apple Music"
            case .account: "Sign in with an Apple Music subscription"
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
        /// No Apple ID is signed in, or the one that is has no Apple Music subscription: macOS does not say which.
        case noAccount
        /// Allowed, but the account can't be read without the internet.
        case offline
        /// Both steps are done.
        case connected
    }

    private(set) var state: State = .checking

    var isConnected: Bool { state == .connected }

    /// The step the user is on, or nil when connected or not known yet.
    var currentStep: Step? {
        switch state {
        case .checking, .connected: nil
        case .notAsked, .accessOff, .offline: .access
        case .noAccount: .account
        }
    }

    /// Whether the current step went wrong and needs the user, rather than simply being next.
    var needsAction: Bool { state == .accessOff || state == .noAccount }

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
            // `--connect-after <seconds>` then turns it to connected, to record the push without the system prompt.
            if let after = CommandLine.arguments.firstIndex(of: "--connect-after"), CommandLine.arguments.count > after + 1,
               let seconds = Double(CommandLine.arguments[after + 1]) {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.state = .connected
                }
            }
            // `--disconnect-after <seconds>` turns access off, to record the push back to the steps.
            if let after = CommandLine.arguments.firstIndex(of: "--disconnect-after"), CommandLine.arguments.count > after + 1,
               let seconds = Double(CommandLine.arguments[after + 1]) {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.state = .accessOff
                }
            }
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

    /// Step 2 happens in Music: signing in, or starting a subscription.
    func openMusic() { Self.openMusic() }

    static func openMusic() {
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
        // Without the internet nothing about the account can be told. With it, an account that can't play the catalog
        // is one step either way: no Apple ID, or an Apple ID without a subscription.
        if let subscription = try? await MusicSubscription.current, subscription.canPlayCatalogContent {
            return .connected
        }
        return isOnline ? .noAccount : .offline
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
