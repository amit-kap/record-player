import Foundation

/// Tells a stalled stream from a playing one. Fed the playback time every so often, it reports a stall when the
/// time has barely moved for two seconds, and clears it as soon as the time moves again.
public struct StreamStall: Sendable, Equatable {
    /// How long the time may stand nearly still before it counts as a stall, in seconds.
    public static let window: Double = 2
    /// The least the time must move over the window to count as playing, in seconds.
    public static let minimumAdvance: Double = 0.5
    /// A step this large between two samples is playing, whatever came before.
    private static let step: Double = 0.2

    public private(set) var isStalled = false
    private struct Sample: Sendable, Equatable {
        var now: Double
        var time: Double
    }

    private var samples: [Sample] = []

    public init() {}

    /// Forgets the history, for a start, a pause, a load or a track change.
    public mutating func reset() {
        samples.removeAll()
        isStalled = false
    }

    /// Adds a sample and returns whether the stream is stalled now. `isInterrupted` means another app took the
    /// audio, which is never a stall.
    @discardableResult
    public mutating func feed(now: Double, time: Double, isInterrupted: Bool) -> Bool {
        if isInterrupted {
            reset()
            return false
        }
        if let last = samples.last, abs(time - last.time) > Self.step {
            samples.removeAll()
        }
        samples.append(Sample(now: now, time: time))
        // Keep one sample at or before the start of the window, so the window can be measured.
        while samples.count > 1, samples[1].now <= now - Self.window { samples.removeFirst() }
        let oldest = samples[0]
        isStalled = oldest.now <= now - Self.window && time - oldest.time < Self.minimumAdvance
        return isStalled
    }
}
