import SwiftUI
import TurntableCore

/// Where the HUD sits. The playback panel fills the right edge from top to bottom, the look and feel panel the left
/// edge, one at a time; the deck is framed in the space beside it. H shows or hides the playback, L the look.
enum HUDLayout {
    /// Gap between a panel and the window's edges, and between the playback panel and the deck.
    static let inset: CGFloat = 16
    static let detailWidth: CGFloat = 300
    /// Padding inside the playback panel.
    static let detailPadding: CGFloat = 16
    /// Side of the cover on the player screen: the panel's width inside its padding.
    static let coverSide = detailWidth - 2 * detailPadding
    /// Size of a row's picture in the look and feel panel.
    static let thumbnail = CGSize(width: 64, height: 36)

    /// What the deck keeps clear at the right while the playback panel shows.
    static let rightRoom = inset + detailWidth + inset
    /// The same at the left while the look and feel panel shows.
    static let leftRoom = rightRoom
    /// Where both side panels start: below the window's close, minimise and zoom buttons at the top left.
    static let panelTop: CGFloat = 36
    /// Top of the round buttons that open the panels, centred where the panels' own X is.
    static let showButtonTop: CGFloat = panelTop + detailPadding + 12 - 15

    /// The smallest window that leaves the deck fully visible beside the panel.
    static let minimumSize = CGSize(width: 1100, height: 720)
}

/// The one motion of both side panels: a panel sliding in or out with the deck beside it, and one screen pushing
/// another inside a panel.
enum HUDMotion {
    static func panel(reduceMotion: Bool) -> Animation {
        .easeOut(duration: reduceMotion ? 0.15 : 0.3)
    }
}

extension Color {
    /// The one accent: the deck's strobe blue. For the playing indicator, the progress and the selected view.
    static let hudAccent = Color(red: 0.45, green: 0.65, blue: 1.0)
}

extension Font {
    /// Small uppercase metadata: tracked, monospaced.
    static let hudLabel = Font.system(size: 10, weight: .medium, design: .monospaced)
}

extension View {
    /// Dark translucent glass with a hairline border. A side panel (`panel`) is 90% opaque, so the deck barely shows
    /// through behind its text.
    func hudGlass(radius: CGFloat = 10, panel: Bool = false) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(panel ? Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255).opacity(0.9) : .black.opacity(0.45))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .environment(\.colorScheme, .dark)
    }

    /// A full-height panel as one piece: clipped to its glass, so it slides in and out with its content inside rather
    /// than each card and label fading on its own. Both side panels use it.
    func hudPanelShape() -> some View {
        clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    /// The look of a metadata label.
    func hudLabelStyle(_ opacity: Double = 0.5) -> some View {
        font(.hudLabel)
            .tracking(1.1)
            .textCase(.uppercase)
            .foregroundStyle(.white.opacity(opacity))
    }
}

/// A round button that brings a hidden panel back. It fades while the pointer rests.
struct HUDShowButton: View {
    let symbol: String
    let label: String
    let help: String
    let pointer: PointerActivity
    let show: () -> Void

    var body: some View {
        HUDButton(symbol: symbol, label: label, help: help, action: show)
            .background(Circle().fill(.ultraThinMaterial).overlay(Circle().fill(.black.opacity(0.45))))
            .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
            .clipShape(Circle())
            .environment(\.colorScheme, .dark)
            .opacity(pointer.isIdle ? 0 : 1)
            .animation(.easeOut(duration: pointer.isIdle ? 0.6 : 0.15), value: pointer.isIdle)
    }
}

/// Knows whether the pointer has rested over the window for a few seconds.
@MainActor
@Observable
final class PointerActivity {
    private(set) var isIdle = false
    @ObservationIgnored private var lastMove = ContinuousClock.now
    @ObservationIgnored private var watch: Task<Void, Never>?

    private let restAfter: Duration = .seconds(2.5)

    func moved() {
        lastMove = .now
        if isIdle { isIdle = false }
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while let self {
                let due = lastMove + restAfter
                if ContinuousClock.now >= due {
                    isIdle = true
                    watch = nil
                    return
                }
                try? await Task.sleep(until: due)
            }
        }
    }
}

extension Font {
    /// The one size and weight of the icons in the side panels and alerts, lines about 2 pt thick (Amit, 2026-12-23).
    /// Not for play and pause, the tick inside a sign-in badge, or a symbol that stands in for a picture.
    static let hudIcon = Font.system(size: 13, weight: .bold)
}

/// An SF Symbol button with the panel's hover and pressed states.
struct HUDButton: View {
    let symbol: String
    let label: String
    let help: String
    var side: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: side, height: side)
        }
        .buttonStyle(HUDButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var icon: some View {
        if symbol == HUDSliders.symbol {
            HUDSliders()
                .fill(style: FillStyle(eoFill: true))
                .frame(width: HUDSliders.side, height: HUDSliders.side)
        } else {
            Image(systemName: symbol)
                .font(.hudIcon)
        }
    }
}

/// The look and feel icon: `slider.vertical.3` drawn on whole points, 12 by 12. The bars of the symbol itself are 4.5 pt
/// apart, so on a screen with one pixel to a point each came out blurred in its own way.
struct HUDSliders: Shape {
    static let symbol = "slider.vertical.3"
    static let side: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let bar: CGFloat = 2, knob: CGFloat = 4, hole: CGFloat = 2
        var path = Path()
        // Tops of the knobs, from the left.
        for (index, top) in [CGFloat(6), 2, 6].enumerated() {
            let x = rect.minX + CGFloat(index) * knob
            let end = bar / 2
            path.addRoundedRect(
                in: CGRect(x: x + 1, y: rect.minY, width: bar, height: top),
                cornerRadii: RectangleCornerRadii(topLeading: end, topTrailing: end)
            )
            path.addRoundedRect(
                in: CGRect(x: x + 1, y: rect.minY + top + knob, width: bar, height: Self.side - top - knob),
                cornerRadii: RectangleCornerRadii(bottomLeading: end, bottomTrailing: end)
            )
            let ring = CGRect(x: x, y: rect.minY + top, width: knob, height: knob)
            path.addEllipse(in: ring)
            path.addEllipse(in: ring.insetBy(dx: (knob - hole) / 2, dy: (knob - hole) / 2))
        }
        return path
    }
}

/// Closes a side panel: the same X in the same corner of every panel and screen.
struct HUDCloseButton: View {
    let label: String
    let help: String
    let action: () -> Void

    var body: some View {
        HUDButton(symbol: "xmark", label: label, help: help, side: 24, action: action)
    }
}

/// The one header of every screen in both side panels: a small label in the middle, after a dot where there is a state
/// to tell, with the X at the right and, where there is a way back, an arrow at the left (Amit, 2026-12-23).
struct HUDPanelHeader: View {
    let title: String
    var dot: Color?
    /// The way back to Music Library, on the player.
    var back: (() -> Void)?
    let closeLabel: String
    let closeHelp: String
    let close: () -> Void

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                if let dot {
                    Circle()
                        .fill(dot)
                        .frame(width: 5, height: 5)
                }
                Text(title)
                    .hudLabelStyle(0.6)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 0) {
                if let back { backButton(back) }
                Spacer(minLength: 0)
                HUDCloseButton(label: closeLabel, help: closeHelp, action: close)
                    .padding(.trailing, -4)
            }
        }
        .frame(height: 24)
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
    }

    private func backButton(_ back: @escaping () -> Void) -> some View {
        Button(action: back) {
            Image(systemName: "chevron.left")
                .font(.hudIcon)
                .foregroundStyle(.white.opacity(0.85))
                // The symbol is drawn 0.85 pt left of its own middle.
                .offset(x: 0.85)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Music Library")
        .accessibilityLabel("Back to Music Library")
    }
}

struct HUDButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HUDButtonBody(configuration: configuration)
    }
}

private struct HUDButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .foregroundStyle(.white.opacity(foreground))
            .background(shape.fill(.white.opacity(fill)))
            .contentShape(shape)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private var foreground: Double {
        guard isEnabled else { return 0.2 }
        return isHovered || configuration.isPressed ? 0.94 : 0.62
    }

    private var fill: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.2 }
        return isHovered ? 0.08 : 0
    }
}

/// The turntable with `room` (0...1) of the playback panel's space kept clear at the right. Animating `room`
/// glides the deck left as the panel comes and back as it goes.
struct HUDFramedTurntable: View, Animatable {
    let model: TurntableModel
    let place: DeckPlace
    let skin: TurntableSkin
    let cameraView: TurntableCameraView
    let adjustedPoses: [TurntableCameraView: CameraPose]
    /// How much of each panel's space is kept clear, 0...1.
    var leftRoom: Double
    var room: Double

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(leftRoom, room) }
        set { (leftRoom, room) = (newValue.first, newValue.second) }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The deck's first whole picture is on screen. Until then it is hidden, and the loader shows in its place.
    @State private var isDeckShown = false
    /// The loader waits a moment before it fades up, so a quick launch never flashes it.
    @State private var isLoaderShown = false
    /// How far the deck is from its first picture, 0...1.
    @State private var loadProgress = 0.0

    var body: some View {
        GeometryReader { proxy in
            // The scene takes its first poses from the first view it is made with, so it waits for a real size.
            if proxy.size.width > HUDLayout.rightRoom, proxy.size.height > 0 {
                TurntableView(
                    model: model, place: place, skin: skin, cameraView: cameraView, adjustedPoses: poses(in: proxy.size),
                    onShown: revealDeck, onProgress: advanceLoader
                )
                    .opacity(isDeckShown ? 1 : 0)
            }
        }
        .background(.black)
        .overlay {
            if !isDeckShown {
                HUDLoadingBar(progress: loadProgress)
                    .opacity(isLoaderShown ? 1 : 0)
                    // Centred in the room the panels leave, where the deck will be.
                    .offset(x: (HUDLayout.leftRoom * leftRoom - HUDLayout.rightRoom * room) / 2)
                    // It leaves quicker than the deck arrives, so it is gone before the deck is clear.
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
                    .task {
                        try? await Task.sleep(for: .seconds(0.25))
                        withAnimation(.easeOut(duration: 0.3)) { isLoaderShown = true }
                    }
            }
        }
        .ignoresSafeArea()
    }

    /// The deck fades up while its camera glides in (`TurntableScene.settleIn`); with reduced motion it only fades.
    /// Nothing keeps animating once it is shown: the loader is removed and its timeline with it.
    private func revealDeck() {
        let reveal = { withAnimation(reduceMotion ? .easeInOut(duration: 0.4) : .easeOut(duration: 0.8)) { isDeckShown = true } }
        guard isLoaderShown else { return reveal() }
        // The bar runs to 100% first, so the loader ends where it says it does.
        advanceLoader(to: 1)
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            reveal()
        }
    }

    /// The bar runs on to each new step, never back.
    private func advanceLoader(to progress: Double) {
        guard progress > loadProgress else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { loadProgress = progress }
    }

    private func poses(in size: CGSize) -> [TurntableCameraView: CameraPose] {
        guard room > 0 || leftRoom > 0 else { return adjustedPoses }
        var poses: [TurntableCameraView: CameraPose] = [:]
        for view in TurntableCameraView.allCases {
            let pose = adjustedPoses[view] ?? model.spec.pose(for: view)
            poses[view] = pose.leavingRoom(
                left: HUDLayout.leftRoom * leftRoom, right: HUDLayout.rightRoom * room, in: size
            )
        }
        return poses
    }
}

extension CameraPose {
    /// The same picture with `left` and `right` points kept clear at the sides of a view of `size`; see
    /// `CameraFraming.leavingRoom`.
    func leavingRoom(left: CGFloat, right: CGFloat, in size: CGSize) -> CameraPose {
        let framing = framing
        let room = framing.leavingRoom(left: left, right: right, in: size)
        var pose = self
        pose.halfExtent = room.halfExtent
        pose.offset += room.target - framing.target
        return pose
    }
}

/// The deck's loader: a short thin bar with the percentage under it. The number counts with the bar as it runs, and
/// both stand still between steps, so nothing animates while nothing changes.
struct HUDLoadingBar: View, Animatable {
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static let width: CGFloat = 140

    var body: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(.white.opacity(0.1))
                .frame(width: Self.width, height: 3)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.75))
                        .frame(width: Self.width * min(max(progress, 0), 1), height: 3)
                }
            Text("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
        }
        .accessibilityElement()
        .accessibilityLabel("Loading the turntable")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }
}
