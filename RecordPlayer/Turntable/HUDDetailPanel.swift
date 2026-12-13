import OSLog
import SwiftUI

/// The full-height panel on the right. It opens on the search for records, or on the player when a record is on the
/// platter. Picking a record slides to the player; its back arrow slides back to the search. Press H or its button
/// to hide it.
struct HUDDetailPanel: View {
    let model: TurntableModel
    /// Where records come from. Nil while none is available.
    let source: RecordSource?
    /// Bumped by File > Search Apple Music: turns to the search and focuses its field.
    var searchRequest = 0
    /// Loads a record, or empties the platter with nil.
    let choose: (Record?) -> Void
    let hide: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsPlayer: Bool

    init(
        model: TurntableModel, source: RecordSource?, searchRequest: Int = 0,
        choose: @escaping (Record?) -> Void, hide: @escaping () -> Void
    ) {
        self.model = model
        self.source = source
        self.searchRequest = searchRequest
        self.choose = choose
        self.hide = hide
        _showsPlayer = State(initialValue: (model.record != nil || model.change != nil || Self.opensPlayer) && !Self.opensSearch)
        Logger(subsystem: "com.amitka.recordplayer", category: "connection")
            .notice("panel: opens on \(model.record == nil ? "search" : "player", privacy: .public)")
    }

    /// `--records` (debug) opens the search even with a record on the platter, for screenshots.
    private static var opensSearch: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--records")
        #else
        false
        #endif
    }

    /// `--player` (debug) opens the player even with nothing on the platter, for screenshots.
    private static var opensPlayer: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--player")
        #else
        false
        #endif
    }

    var body: some View {
        // Both screens sit side by side and the row slides as one, so the player pushes the search out to the left
        // and back brings it in from the left. The hidden screen is disabled, so its search field never keeps the
        // keyboard. With reduced motion they are stacked and crossfade instead.
        let row = reduceMotion ? AnyLayout(ZStackLayout()) : AnyLayout(HStackLayout(spacing: 0))
        row {
            HUDSearchPanel(
                model: model, source: source, focusRequest: searchRequest,
                choose: { record in
                    show(player: true)
                    choose(record)
                },
                showPlayer: { show(player: true) }, hide: hide
            )
            .screen(isShown: !showsPlayer, reduceMotion: reduceMotion)
            HUDPlayerScreen(model: model, back: { show(player: false) }, hide: hide)
                .screen(isShown: showsPlayer, reduceMotion: reduceMotion)
        }
        .offset(x: !reduceMotion && showsPlayer ? -HUDLayout.detailWidth : 0)
        .frame(width: HUDLayout.detailWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
        .clipped()
        .hudGlass(panel: true)
        // Any record arriving on the platter brings the player (picked here, put back at launch, or loaded by a
        // debug flag); an empty platter brings the search.
        .onChange(of: searchRequest) { show(player: false) }
        .onChange(of: model.record?.id) { _, new in
            if new == nil {
                show(player: false)
            } else if !Self.opensSearch {
                show(player: true)
            }
        }
    }

    private func show(player: Bool) {
        guard showsPlayer != player else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeInOut(duration: 0.35)) { showsPlayer = player }
    }
}

private extension View {
    /// One of the panel's two screens: full width, and only usable while shown. With reduced motion the screens
    /// crossfade in place instead of sliding.
    func screen(isShown: Bool, reduceMotion: Bool) -> some View {
        frame(width: HUDLayout.detailWidth)
            .frame(maxHeight: .infinity)
            .opacity(reduceMotion && !isShown ? 0 : 1)
            .disabled(!isShown)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

/// What the turntable is doing and the button that hides the panel, with `leading` before them and `trailing`
/// between them.
struct HUDPanelHeader<Leading: View, Trailing: View>: View {
    let model: TurntableModel
    let hide: () -> Void
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Circle()
                .fill(model.isPlaying ? Color.hudAccent : .white.opacity(0.25))
                .frame(width: 5, height: 5)
            Text(state)
                .hudLabelStyle(0.6)
                .lineLimit(1)
            Spacer(minLength: 0)
            trailing()
            HUDButton(
                symbol: "music.note", size: 11, label: "Hide playback", help: "Hide playback (H)", side: 24,
                action: hide
            )
        }
        .frame(height: 24)
        .padding(.trailing, -4)
        .accessibilityElement(children: .contain)
    }

    private var state: String {
        if model.change != nil { return "Changing record" }
        if model.record == nil { return "Empty" }
        if model.isLoadingSound { return "Loading" }
        if model.problem != nil { return "Stopped" }
        guard model.nowPlaying != nil else { return "Ready" }
        return model.isPlaying ? "Now playing" : "Paused"
    }
}

/// The player: the cover, the song under the needle, its controls and the record's tracks. The back arrow returns to
/// the search.
private struct HUDPlayerScreen: View {
    let model: TurntableModel
    let back: () -> Void
    let hide: () -> Void

    /// The record whose sound has begun, so the progress shows.
    @State private var startedRecord: String?

    private static let contentWidth = HUDLayout.coverSide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 10)
            if model.record == nil, model.change == nil {
                empty
            } else {
                HUDCover(artwork: artwork, side: Self.contentWidth)
                    .padding(.bottom, 16)
                info
                    .padding(.bottom, 16)
                if hasStarted {
                    progress
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
                transport
                HUDTrackList(model: model)
                    .padding(.top, 14)
                HUDRecordDetails(record: model.record)
            }
        }
        .padding(HUDLayout.detailPadding)
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: hasStarted)
        .onAppear(perform: noteStart)
        .onChange(of: model.isLoadingSound) { noteStart() }
        .onChange(of: model.nowPlaying) { noteStart() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Player")
    }

    /// A track's sound has begun on this record; until then there is no time to show. Once shown, it stays through
    /// track changes and pauses.
    private var hasStarted: Bool { startedRecord != nil && startedRecord == model.record?.id }

    private func noteStart() {
        if model.nowPlaying != nil, !model.isLoadingSound { startedRecord = model.record?.id }
    }

    // MARK: Header

    /// Back to the search, then the state and hide.
    private var header: some View {
        HUDPanelHeader(model: model, hide: hide) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.white.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Music Library")
            .accessibilityLabel("Back to Music Library")
            Spacer(minLength: 0)
        } trailing: {
            EmptyView()
        }
    }

    // MARK: Empty

    /// No record on the platter: a slashed record where the cover goes, and a way to pick one. Nothing to play, so
    /// no controls and no tracks (Amit, 2026-12-13).
    private var empty: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                .overlay(HUDNoRecordMark())
                .frame(width: Self.contentWidth, height: Self.contentWidth)
                .padding(.bottom, 16)
            Text("No record on the platter")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.bottom, 4)
            Text(HUDIssue<EmptyView>.linked("[Pick an album](rp:back) to put one on.", size: 13))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.5))
                .environment(\.openURL, OpenURLAction { _ in
                    back()
                    return .handled
                })
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Song

    private var artwork: Artwork? {
        model.nowPlaying == nil ? model.record?.artwork ?? model.nowPlayingArtwork : model.nowPlayingArtwork
    }

    /// Title, artist and album, read by VoiceOver as one line.
    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(model.record == nil ? 0.5 : 0.95))
                .minimumScaleFactor(0.7)
                .help(title)
            if let byline {
                Text(byline)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
            if let album {
                Text(album)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.42))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: model.nowPlaying)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    private var title: String {
        model.nowPlaying?.title ?? model.record?.title ?? "No record on the platter"
    }

    private var artist: String? {
        model.nowPlaying?.artist ?? model.record?.artist
    }

    private var album: String? { model.nowPlaying?.album }

    /// "Artist · Genre · Year", leaving out what is unknown.
    private var byline: String? {
        let parts = [artist, model.record?.genre, model.record?.year.map(String.init)]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    private var spokenSummary: String {
        if let track = model.nowPlaying {
            let state = model.isPlaying ? "Playing" : "Paused"
            return "\(state): \(track.title), by \(track.artist), from \(track.album). "
                + "\(clock(model.elapsedSeconds)) of \(clock(Int(track.duration.rounded())))"
        }
        guard let record = model.record else { return "No record on the platter" }
        return "On the platter: \(record.title), by \(record.artist). Not playing"
    }

    // MARK: Progress

    /// A thin line for the current track, with elapsed and length under it. The seconds hold their width, so
    /// nothing shifts as they tick.
    private var progress: some View {
        let track = model.nowPlaying
        let length = track.map { Int($0.duration.rounded()) }
        let fraction = length.map { $0 > 0 ? min(Double(model.elapsedSeconds) / Double($0), 1) : 0 } ?? 0
        return VStack(spacing: 8) {
            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 2)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.hudAccent)
                        .scaleEffect(x: fraction, anchor: .leading)
                        // Steps once a second, under a pixel, with no animation: a sweep that never ends kept the
                        // panel redrawing at the display's rate for the whole song.
                        .id(model.currentTrack)
                }
                .clipShape(Capsule())
            HStack {
                Text(track == nil ? "-:--" : clock(model.elapsedSeconds))
                    .foregroundStyle(.white.opacity(track == nil ? 0.3 : 0.8))
                Spacer()
                Text(length.map(clock) ?? "-:--")
                    .foregroundStyle(.white.opacity(0.4))
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
        }
        .accessibilityHidden(true)
    }

    // MARK: Transport

    /// The same actions as space and the arrow keys.
    private var transport: some View {
        let isLoaded = model.record != nil && model.change == nil && !model.isDragging
        let isOnRecord = isLoaded && model.isNeedleDown
        return HStack(spacing: 20) {
            HUDButton(
                symbol: "backward.fill", size: 13, label: "Previous track", help: "Previous track (←)", side: 36
            ) {
                model.previousTrack()
            }
            .disabled(!isOnRecord)
            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(HUDPlayButtonStyle())
            .disabled(!isLoaded)
            .help("Play or pause (space)")
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            HUDButton(
                symbol: "forward.fill", size: 13, label: "Next track", help: "Next track (→)", side: 36
            ) {
                model.nextTrack()
            }
            .disabled(!isOnRecord || model.currentTrack + 1 >= model.layout.trackCount)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 75 seconds becomes "1:15".
func clock(_ seconds: Int) -> String {
    "\(seconds / 60):" + String(format: "%02d", seconds % 60)
}

/// The play button: a light disc with a dark symbol, the one solid shape in the panel.
private struct HUDPlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.black.opacity(0.85) : .white.opacity(0.2))
            .background(Circle().fill(.white.opacity(fill(pressed: configuration.isPressed))))
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private func fill(pressed: Bool) -> Double {
        guard isEnabled else { return 0.08 }
        if pressed { return 0.7 }
        return isHovered ? 1 : 0.9
    }
}

// MARK: Cover

/// The cover as a square, loaded at the screen's pixel size. It starts on any size of the cover already decoded, so
/// it slides in with the panel instead of appearing after it, and keeps the last cover until the next one is ready,
/// then crossfades.
private struct HUDCover: View {
    let artwork: Artwork?
    let side: CGFloat

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: (id: String, image: CGImage)?

    init(artwork: Artwork?, side: CGFloat) {
        self.artwork = artwork
        self.side = side
        _shown = State(initialValue: artwork.flatMap { art in CoverPeek.shared.image(id: art.id).map { (art.id, $0) } })
        Logger(subsystem: "com.amitka.recordplayer", category: "connection")
            .notice("cover: \(artwork == nil ? "no artwork" : CoverPeek.shared.image(id: artwork!.id) == nil ? "not loaded yet" : "ready", privacy: .public)")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape
            .fill(.white.opacity(0.06))
            .overlay {
                if let shown {
                    Image(decorative: shown.image, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .id(shown.id)
                        .transition(.opacity)
                } else {
                    HUDGenericCover(side: side)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
            .frame(width: side, height: side)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: shown?.id)
            .task(id: "\(artwork?.id ?? "")@\(pixels)") {
                guard let artwork else {
                    shown = nil
                    return
                }
                if shown?.id != artwork.id, let peek = CoverPeek.shared.image(id: artwork.id) {
                    shown = (artwork.id, peek)
                }
                guard let loaded = await artwork.image(pixels: pixels), !Task.isCancelled else { return }
                shown = (artwork.id, loaded)
            }
            .accessibilityHidden(true)
    }

    private var pixels: Int { Int((side * displayScale).rounded(.up)) }
}

// MARK: Tracks

/// The record's tracks: number, title and length. The track under the needle is marked. A click on a row
/// moves the needle to that track.
private struct HUDTrackList: View {
    let model: TurntableModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
            ScrollViewReader { reader in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array((model.record?.tracks ?? []).enumerated()), id: \.offset) { index, track in
                            Button {
                                model.play(track: index)
                            } label: {
                                row(number: index + 1, track: track, isCurrent: isCurrent(index))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(index)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, HUDListRow.bleed)
                }
                // Wider than the column, so the rows' highlights keep their corners.
                .padding(.horizontal, -HUDListRow.bleed)
                .onChange(of: model.currentTrack) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        reader.scrollTo(model.currentTrack, anchor: .center)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tracks")
    }

    /// The track under the needle, or the one whose sound is loading before the arm moves.
    private func isCurrent(_ index: Int) -> Bool {
        (model.nowPlaying != nil || model.isLoadingSound) && index == model.currentTrack
    }

    private func row(number: Int, track: RecordTrack, isCurrent: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                if isCurrent {
                    if model.isLoadingSound {
                        HUDLoadingDot()
                    } else {
                        HUDEqualizer(isPlaying: model.isPlaying)
                    }
                } else {
                    Text(String(format: "%02d", number))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .frame(width: 18, alignment: .leading)
            Text(track.title)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(.white.opacity(isCurrent ? 0.95 : 0.62))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(clock(Int(track.duration.rounded())))
                .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                .foregroundStyle(.white.opacity(isCurrent ? 0.7 : 0.38))
        }
        .frame(height: Self.rowHeight)
        .hudListRow(isSelected: isCurrent, radius: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number), \(track.title), \(clock(Int(track.duration.rounded())))")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: Details

/// Track count and total length, each with its icon.
private struct HUDRecordDetails: View {
    let record: Record?

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
            HStack(spacing: 0) {
                if let record {
                    detail("list.bullet", "\(record.tracks.count) " + (record.tracks.count == 1 ? "track" : "tracks"))
                    Spacer(minLength: 8)
                    detail("clock", clock(Int(record.tracks.map(\.duration).reduce(0, +).rounded())))
                }
            }
            .padding(.top, 12)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
            Text(text)
                .hudLabelStyle(0.55)
                .tracking(0.6)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }
}

// MARK: Now-playing marks

/// Three bars that bounce while the song plays, and rest low while paused. They step about 8 times a second, like an
/// LED meter, rather than animating every frame: an endless animation here redrew the glass panel at the display's
/// rate and cost CPU for the whole song.
private struct HUDEqualizer: View {
    let isPlaying: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.125)) { context in
            let moving = isPlaying && !reduceMotion && !Self.isStillForCheck
            let step = moving ? context.date.timeIntervalSinceReferenceDate / 0.125 : 0
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3) { bar in
                    RoundedRectangle(cornerRadius: 1)
                        .frame(width: 3, height: height(bar: bar, step: step, moving: moving))
                }
            }
            .frame(width: 13, height: 12, alignment: .bottom)
        }
        .foregroundStyle(Color.hudAccent.opacity(isPlaying ? 1 : 0.5))
        .accessibilityHidden(true)
    }

    /// `--still-eq` (debug) keeps the bars still, for measuring their CPU cost.
    private static let isStillForCheck: Bool = {
        #if DEBUG
        CommandLine.arguments.contains("--still-eq")
        #else
        false
        #endif
    }()

    /// A height from 3 to 12 points that wanders differently for each bar; a still bar when not moving.
    private func height(bar: Int, step: Double, moving: Bool) -> CGFloat {
        guard moving else { return [6, 9, 4][bar] }
        let wave = sin(step * [0.9, 1.7, 1.3][bar] + Double(bar) * 2.1) * 0.5 + 0.5
        let jitter = sin(step * [3.1, 2.3, 3.7][bar]) * 0.25 + 0.75
        return 3 + 9 * wave * jitter
    }
}

/// A small dot that blinks while the song loads.
private struct HUDLoadingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let on = reduceMotion || Int(context.date.timeIntervalSinceReferenceDate / 0.5) % 2 == 0
            Circle()
                .fill(Color.hudAccent.opacity(on ? 1 : 0.2))
                .frame(width: 5, height: 5)
                .frame(width: 13, height: 12)
        }
        .accessibilityLabel("Loading")
    }
}
