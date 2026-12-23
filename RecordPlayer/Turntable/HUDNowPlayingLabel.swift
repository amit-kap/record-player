import SwiftUI

/// The song and its album in one line at the window's bottom right while the playback panel is closed (Amit,
/// 2026-12-23), with the track list's mark at the left: the blinking dot while the sound loads, then the moving bars.
/// It comes when a song starts and leaves when the music stops; the resting pointer does not hide it, and a click opens
/// the panel. It has no glass and no shadow: the bars step for a whole song, and must not redraw a blurred surface.
struct HUDNowPlayingLabel: View {
    let model: TurntableModel
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 480

    var body: some View {
        let motion = HUDMotion.panel(reduceMotion: reduceMotion)
        ZStack(alignment: .trailing) {
            if isOn {
                label
                    .transition(reduceMotion ? .opacity : .offset(y: 16).combined(with: .opacity))
            }
        }
        .frame(maxWidth: Self.width, alignment: .trailing)
        .animation(motion, value: title)
        .animation(motion, value: album)
        .animation(motion, value: isOn)
    }

    private var label: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                // One mark swaps for the other at once, as in the track list, in a place that slides with the line: a
                // group, or the new mark would jump to where the line ends up, over the old name.
                ZStack {
                    if model.isLoadingSound {
                        HUDLoadingDot()
                            .transition(.identity)
                    } else {
                        HUDEqualizer(isPlaying: model.isPlaying)
                            .transition(.identity)
                    }
                }
                .frame(width: 13, height: 12)
                .geometryGroup()
                // Only weight tells the song from the album (Amit, 2026-12-23).
                name(title, weight: .bold)
                    .layoutPriority(1)
                if let album {
                    name(album, weight: .regular)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show playback (H)")
        .accessibilityLabel([title, album].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows playback")
    }

    /// The music plays, or is about to.
    private var isOn: Bool { model.isPlaying || model.isLoadingSound }

    /// The song under the needle or about to be, and still the last one while the label leaves.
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

    /// One part of the line. A new text comes in from below while the old one leaves upwards, inside the line. Both end at
    /// the same right edge, whatever their lengths.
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
