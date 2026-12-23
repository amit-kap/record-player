import SwiftUI

/// One side's round button and its panel as a single piece of glass (Amit, 2026-12-23: "Build option 1"): the button
/// grows into the panel while its icon turns into the X, and closing plays it backwards. With Reduce Motion the two
/// crossfade in place.
struct HUDSidePanel<Content: View>: View {
    let edge: HorizontalEdge
    let isOpen: Bool
    let symbol: String
    let label: String
    let help: String
    let pointer: PointerActivity
    let open: () -> Void
    /// The panel without its glass, laid out at the panel's full size.
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { window in
            HUDSidePanelGlass(
                progress: isOpen ? 1 : 0, window: window.size, edge: edge, symbol: symbol,
                isIdle: pointer.isIdle, reduceMotion: reduceMotion,
                button: HUDButton(symbol: symbol, label: label, help: help, action: open), content: content
            )
        }
        .ignoresSafeArea()
        .animation(HUDMotion.open(reduceMotion: reduceMotion), value: isOpen)
        .animation(.easeOut(duration: pointer.isIdle ? 0.6 : 0.15), value: pointer.isIdle)
    }
}

/// The glass at one moment between button (`progress` 0) and panel (1). It goes a little past 1 as it lands.
private struct HUDSidePanelGlass<Content: View>: View, Animatable {
    var progress: CGFloat
    let window: CGSize
    let edge: HorizontalEdge
    let symbol: String
    let isIdle: Bool
    let reduceMotion: Bool
    let button: HUDButton
    @ViewBuilder let content: () -> Content

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static var buttonSide: CGFloat { 30 }

    var body: some View {
        let glass = glassFrame
        let shape = RoundedRectangle(
            cornerRadius: reduceMotion ? 10 : mix(Self.buttonSide / 2, 10, min(progress, 1)), style: .continuous
        )
        ZStack(alignment: .topLeading) {
            if reduceMotion, progress < 1 {
                surface(RoundedRectangle(cornerRadius: Self.buttonSide / 2, style: .continuous), panel: 0)
                    .overlay { button }
                    .frame(width: buttonFrame.width, height: buttonFrame.height)
                    .offset(x: buttonFrame.minX, y: buttonFrame.minY)
                    .opacity(isIdle ? 0 : 1 - progress)
                    .allowsHitTesting(!isPanel)
            }
            if !reduceMotion || isPanel {
                surface(shape, panel: reduceMotion ? 1 : ramp(0, 0.6))
                    .overlay(alignment: .topLeading) {
                        if isPanel {
                            content()
                                .frame(width: panelFrame.width, height: panelFrame.height)
                                // Stays where the panel lands, while the glass opens over it.
                                .offset(x: panelFrame.minX - glass.minX, y: panelFrame.minY - glass.minY)
                                .opacity(reduceMotion ? 1 : ramp(0.35, 0.95))
                                .environment(\.isPanelMoving, isMoving)
                                // A click meant for the button must not land on a control that is on its way out.
                                .allowsHitTesting(progress > 0.9)
                        } else {
                            button
                        }
                    }
                    .clipShape(shape)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .frame(width: glass.width, height: glass.height)
                    .offset(x: glass.minX, y: glass.minY)
                    .opacity(glassOpacity)
                if isMoving { turningIcon }
            }
        }
        .frame(width: window.width, height: window.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    /// Whether there is any panel yet, rather than only the button.
    private var isPanel: Bool { progress > 0.01 }

    // MARK: Frames

    private var panelFrame: CGRect {
        CGRect(
            x: edge == .leading ? HUDLayout.inset : window.width - HUDLayout.inset - HUDLayout.detailWidth,
            y: HUDLayout.panelTop, width: HUDLayout.detailWidth,
            height: max(0, window.height - HUDLayout.panelTop - HUDLayout.inset)
        )
    }

    private var buttonFrame: CGRect {
        CGRect(
            x: edge == .leading ? 25 : window.width - 25 - Self.buttonSide, y: HUDLayout.showButtonTop,
            width: Self.buttonSide, height: Self.buttonSide
        )
    }

    private var glassFrame: CGRect {
        guard !reduceMotion else { return panelFrame }
        let from = buttonFrame, to = panelFrame
        return CGRect(
            x: mix(from.minX, to.minX, progress), y: mix(from.minY, to.minY, progress),
            width: max(0, mix(from.width, to.width, progress)), height: max(0, mix(from.height, to.height, progress))
        )
    }

    // MARK: Glass

    private func surface(_ shape: RoundedRectangle, panel: CGFloat) -> some View {
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(.black.opacity(0.45 * (1 - panel))))
            .overlay(shape.fill(Color.hudPanel.opacity(0.9 * panel)))
            .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }

    /// The button hides while the pointer rests, so a panel opened with a key fades in as it starts to grow.
    private var glassOpacity: CGFloat {
        if reduceMotion { return min(1, progress) }
        return isIdle ? ramp(0, 0.3) : 1
    }

    // MARK: Icon

    /// Between button and panel the icon is drawn here; at either end it is the button's own, or the header's X.
    private var isMoving: Bool { !reduceMotion && isPanel && progress < 0.98 }

    private var turningIcon: some View {
        let from = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
        let to = CGPoint(x: panelFrame.maxX - HUDLayout.detailPadding - 8, y: panelFrame.minY + HUDLayout.detailPadding + 12)
        return ZStack {
            HUDIcon(symbol: symbol)
                .scaleEffect(1 - 0.4 * ramp(0, 0.55))
                .rotationEffect(.degrees(90 * ramp(0, 0.55)))
                .opacity(1 - ramp(0.3, 0.55))
            HUDIcon(symbol: "xmark")
                .scaleEffect(0.6 + 0.4 * ramp(0.3, 0.9))
                .rotationEffect(.degrees(-90 * (1 - ramp(0.3, 0.9))))
                .opacity(ramp(0.3, 0.55))
        }
        .foregroundStyle(.white.opacity(0.62))
        .frame(width: Self.buttonSide, height: Self.buttonSide)
        .offset(
            x: mix(from.x, to.x, progress) - Self.buttonSide / 2, y: mix(from.y, to.y, progress) - Self.buttonSide / 2
        )
        .opacity(glassOpacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Timing

    private func mix(_ from: CGFloat, _ to: CGFloat, _ amount: CGFloat) -> CGFloat { from + (to - from) * amount }

    /// How far `progress` is from `start` to `end`, 0...1.
    private func ramp(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
        min(1, max(0, (progress - start) / (end - start)))
    }
}

extension EnvironmentValues {
    /// Whether the panel is still opening or closing: its own X waits, unseen, for the turning icon to land on it.
    @Entry var isPanelMoving = false
}
