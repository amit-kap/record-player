import Network
import Observation

/// How good the Mac's connection is, kept current: one source for the whole app.
///
/// macOS reports an iPhone hotspot as expensive and constrained, and Apple Music then picks a low-bitrate stream
/// that can pause or skip songs (see plan.md). Normal Wi-Fi plays fine.
@MainActor
@Observable
final class NetworkStatus {
    static let shared = NetworkStatus()

    enum Quality: String, Sendable {
        case good, limited, offline
    }

    private(set) var quality: Quality = .good

    var isOnline: Bool { quality != .offline }

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var isForced = false

    private init() {
        #if DEBUG
        // `--network good|limited|offline` fixes the quality and ignores the monitor, for checking each on screen.
        if let flag = CommandLine.arguments.firstIndex(of: "--network"), CommandLine.arguments.count > flag + 1,
           let forced = Quality(rawValue: CommandLine.arguments[flag + 1]) {
            quality = forced
            isForced = true
            return
        }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let quality = Self.quality(of: path)
            Task { @MainActor in self?.update(quality) }
        }
        monitor.start(queue: DispatchQueue(label: "network-status"))
    }

    private func update(_ next: Quality) {
        guard !isForced, next != quality else { return }
        quality = next
    }

    private nonisolated static func quality(of path: NWPath) -> Quality {
        if path.status != .satisfied { return .offline }
        return path.isExpensive || path.isConstrained ? .limited : .good
    }
}
