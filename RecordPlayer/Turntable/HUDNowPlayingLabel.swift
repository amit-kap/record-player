import SwiftUI

/// The song and its album in one line at the window's bottom right while the playback panel is closed (Amit,
/// 2026-12-23), with the track list's moving bars at the right while the music plays. It stays when the pointer rests,
/// and a click opens the panel. It has no glass and no shadow: the bars step for a whole song, and must not redraw a blurred surface.
struct HUDNowPlayingLabel: View {
    let model: TurntableModel
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 480

    var body: some View {
        let motion = HUDMotion.panel(reduceMotion: reduceMotion)
        Button(action: open) {
            HStack(spacing: 12) {
                // Only weight tells the song from the album (Amit, 2026-12-23).
                HStack(spacing: 8) {
                    name(title, weight: .bold)
                        .layoutPriority(1)
                    if let album {
                        name(album, weight: .regular)
                    }
                }
                if isOn {
                    // Still while the next song loads, so the names do not shift at every change.
                    HUDEqualizer(isPlaying: model.isPlaying && !model.isLoadingSound)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Outside the button, so only the names and bars take clicks, not the empty width beside a short name.
        .frame(maxWidth: Self.width, alignment: .trailing)
        .animation(motion, value: title)
        .animation(motion, value: album)
        .animation(motion, value: isOn)
        .help("Show playback (H)")
        .accessibilityLabel([title, album].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows playback")
    }

    /// The music plays, or is about to.
    private var isOn: Bool { model.isPlaying || model.isLoadingSound || model.isCueing }

    /// The song under the needle, or the last one played while the arm is at rest, as on the record's label. On a
    /// record not played yet it is the first song.
    private var song: RecordTrack? {
        guard let tracks = model.record?.tracks, tracks.indices.contains(model.currentTrack) else { return nil }
        return tracks[model.currentTrack]
    }

    private var title: String { song?.title ?? model.record?.title ?? "" }

    /// The song's album, or the artist of a record without tracks. Not repeated for a single named after its song.
    private var album: String? {
        let text = song.map(\.album) ?? model.record?.artist
        return text?.isEmpty == false && text != title ? text : nil
    }

    /// One part of the line. A new text comes in from below while the old one leaves upwards, inside the line.
    private func name(_ text: String, weight: Font.Weight) -> some View {
        ZStack(alignment: .trailing) {
            Text(text)
                .font(.system(size: 11, weight: weight))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .id(text)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 16).combined(with: .opacity),
                    removal: .offset(y: -16).combined(with: .opacity)
                ))
        }
        .clipped()
    }
}
