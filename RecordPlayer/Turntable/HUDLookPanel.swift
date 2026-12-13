import SwiftUI

/// The full-height panel on the left: how the deck looks. A theme (⌘1–⌘4), a lighting (⌥⌘1–⌥⌘4) and a camera view (1–4), each a card
/// with a picture of it. Press L or its button to hide it. It and the playback panel show one at a time.
struct HUDLookPanel: View {
    @Binding var theme: TurntableTheme
    @Binding var lighting: TurntableLighting
    @Binding var cameraView: TurntableCameraView
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // The cards scroll under the header when the window is too short to show them all.
            ScrollView(.vertical) {
                cards
            }
            .scrollIndicators(.automatic)
            .padding(.horizontal, -HUDLayout.detailPadding)
            .contentMargins(.horizontal, HUDLayout.detailPadding, for: .scrollContent)
            .contentMargins(.bottom, 4, for: .scrollContent)
        }
        .padding(HUDLayout.detailPadding)
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .hudGlass(panel: true)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 0) {
            section("Theme", count: TurntableTheme.all.count) { index in
                let option = TurntableTheme.all[index]
                HUDLookCard(
                    title: option.title, image: HUDLookImages.theme(option.id), shortcut: "⌘\(index + 1)",
                    isSelected: option.id == theme.id
                ) { theme = option }
            }
            section("Lighting", count: TurntableLighting.all.count) { index in
                let option = TurntableLighting.all[index]
                HUDLookCard(
                    title: option.title, image: nil, art: AnyView(HUDLightingArt(id: option.id)),
                    shortcut: "⌥⌘\(index + 1)", isSelected: option.id == lighting.id
                ) { lighting = option }
            }
            section("Camera", count: TurntableCameraView.allCases.count) { index in
                let view = TurntableCameraView.allCases[index]
                HUDLookCard(
                    title: view.title, image: HUDLookImages.view(view), shortcut: "\(index + 1)",
                    isSelected: view == cameraView
                ) { cameraView = view }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            // As wide as the hide button, so the title is centred.
            Color.clear.frame(width: 24, height: 1)
            Spacer(minLength: 0)
            Text("Look & Feel")
                .hudLabelStyle(0.6)
                .lineLimit(1)
            Spacer(minLength: 0)
            HUDButton(
                symbol: "slider.vertical.3", size: 11, label: "Hide look and feel", help: "Hide look and feel (L)",
                side: 24, action: hide
            )
        }
        .frame(height: 24)
        .padding(.leading, -4)
        .padding(.trailing, -4)
        .accessibilityElement(children: .contain)
    }

    /// A titled grid of cards, two to a row. Not lazy: every card is built with the panel, so they all slide in with
    /// it instead of appearing on their own.
    private func section(_ title: String, count: Int, @ViewBuilder card: @escaping (Int) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .hudLabelStyle(0.45)
                .padding(.top, 20)
            Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 12) {
                ForEach(Array(stride(from: 0, to: count, by: 2)), id: \.self) { first in
                    GridRow {
                        card(first)
                        if first + 1 < count { card(first + 1) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// One choice: a picture of it, then its name, a tick when it is chosen, and its key.
private struct HUDLookCard: View {
    let title: String
    let image: NSImage?
    var art: AnyView? = nil
    let shortcut: String
    let isSelected: Bool
    let select: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                picture
                    .frame(maxWidth: .infinity)
                    .frame(height: HUDLayout.thumbnail.height)
                    .clipShape(shape)
                    .opacity(isSelected ? 1 : isHovered ? 0.9 : 0.72)
                    .overlay(
                        shape.strokeBorder(
                            isSelected ? Color.hudAccent : .white.opacity(isHovered ? 0.25 : 0.1),
                            lineWidth: isSelected ? 1.5 : 0.5
                        )
                    )
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(isSelected ? 0.95 : isHovered ? 0.85 : 0.7))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.hudAccent)
                        .opacity(isSelected ? 1 : 0)
                        .scaleEffect(isSelected ? 1 : 0.6)
                    Text(shortcut)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.white.opacity(0.08)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
                        )
                }
                .frame(height: 20)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .help("\(title) (\(shortcut))")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var picture: some View {
        if let art {
            art
        } else if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color.white.opacity(0.06)
        }
    }
}

/// A lighting's card: a dark ball on a dark ground, lit the way the lighting lights the deck. Drawn, not rendered, so
/// the four read as four moods at a glance (the Look & Feel design in Duet).
private struct HUDLightingArt: View {
    let id: String

    var body: some View {
        GeometryReader { box in
            let size = box.size
            ZStack {
                ground(size)
                ball(size)
            }
        }
    }

    @ViewBuilder private func ground(_ size: CGSize) -> some View {
        switch id {
        case "evening":
            glow(size, at: UnitPoint(x: 0.2, y: 0.1), base: rgb(0x14, 0x0E, 0x0A), stops: [
                .init(color: Color(red: 1, green: 0.67, blue: 0.35).opacity(0.85), location: 0),
                .init(color: Color(red: 1, green: 0.55, blue: 0.24).opacity(0.3), location: 0.4),
                .init(color: .clear, location: 0.75),
            ])
        case "daylight":
            LinearGradient(
                colors: [rgb(0xC8, 0xD0, 0xDA), rgb(0x6C, 0x74, 0x80)],
                startPoint: UnitPoint(x: 0.41, y: 0), endPoint: UnitPoint(x: 0.59, y: 1)
            )
        case "spotlight":
            // One hard pool of light from straight above, in a dark room.
            glow(size, at: UnitPoint(x: 0.5, y: 0.45), base: rgb(0x06, 0x06, 0x07), stops: [
                .init(color: Color(red: 1, green: 0.95, blue: 0.86).opacity(0.95), location: 0),
                .init(color: Color(red: 1, green: 0.93, blue: 0.82).opacity(0.6), location: 0.3),
                .init(color: .clear, location: 0.38),
            ])
        default:
            glow(size, at: UnitPoint(x: 0.2, y: 0.1), base: rgb(0x10, 0x10, 0x12), stops: [
                .init(color: Color(red: 1, green: 0.89, blue: 0.71).opacity(0.85), location: 0),
                .init(color: Color(red: 1, green: 0.85, blue: 0.63).opacity(0.25), location: 0.35),
                .init(color: .clear, location: 0.65),
            ])
        }
    }

    private func ball(_ size: CGSize) -> some View {
        let (light, dark, end, highlight, shadow): (Color, Color, CGFloat, UnitPoint, (x: CGFloat, y: CGFloat, blur: CGFloat, alpha: Double)) =
            switch id {
            case "evening": (rgb(0x5A, 0x3E, 0x28), rgb(0x0A, 0x0A, 0x0B), 0.6, UnitPoint(x: 0.35, y: 0.3), (6, 6, 14, 0.6))
            case "daylight": (rgb(0x5A, 0x5E, 0x64), rgb(0x12, 0x12, 0x14), 0.65, UnitPoint(x: 0.4, y: 0.3), (0, 4, 12, 0.35))
            case "spotlight": (rgb(0x6A, 0x66, 0x60), rgb(0x08, 0x08, 0x0A), 0.55, UnitPoint(x: 0.5, y: 0.2), (0, 9, 3, 0.85))
            default: (rgb(0x4A, 0x46, 0x42), rgb(0x0A, 0x0A, 0x0B), 0.6, UnitPoint(x: 0.35, y: 0.3), (8, 8, 12, 0.7))
            }
        let side = size.height * 40 / 72
        let reach = side * Self.farthestCorner(highlight)
        return Circle()
            .fill(RadialGradient(
                stops: [.init(color: light, location: 0), .init(color: dark, location: end)],
                center: highlight, startRadius: 0, endRadius: reach
            ))
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(shadow.alpha), radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
            .position(x: size.width / 2, y: size.height * 36 / 72)
    }

    /// A CSS `radial-gradient(circle at …)`: it reaches the box's farthest corner.
    private func glow(_ size: CGSize, at center: UnitPoint, base: Color, stops: [Gradient.Stop]) -> some View {
        let dx = max(center.x, 1 - center.x) * size.width, dy = max(center.y, 1 - center.y) * size.height
        return base.overlay(RadialGradient(stops: stops, center: center, startRadius: 0, endRadius: (dx * dx + dy * dy).squareRoot()))
    }

    private static func farthestCorner(_ point: UnitPoint) -> CGFloat {
        let dx = max(point.x, 1 - point.x), dy = max(point.y, 1 - point.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    private func rgb(_ r: Int, _ g: Int, _ b: Int) -> Color {
        Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}

/// The pictures on the cards, bundled as `theme-<id>.png` and `view-<view>.png`.
@MainActor
enum HUDLookImages {
    private static var cache: [String: NSImage] = [:]

    static func theme(_ id: String) -> NSImage? { image("theme-\(id)") }
    static func view(_ view: TurntableCameraView) -> NSImage? { image("view-\(view.rawValue)") }

    private static func image(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let image = Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
        cache[name] = image
        return image
    }
}
