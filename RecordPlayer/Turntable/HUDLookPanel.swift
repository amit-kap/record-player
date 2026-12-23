import SwiftUI

/// The full-height panel on the left: how the deck looks. A theme, which is the place the deck stands in (⌘1–⌘4), a
/// skin (⌥⌘1–⌥⌘4) and a camera view (1–2), each a row with a small picture of it. Press L or its X to hide it. It and
/// the playback panel show one at a time.
struct HUDLookPanel: View {
    @Binding var place: DeckPlace
    @Binding var skin: TurntableSkin
    @Binding var cameraView: TurntableCameraView
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // The rows scroll under the header when the window is too short to show them all.
            ScrollView(.vertical) {
                choices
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

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            section("Theme", count: DeckPlace.allCases.count) { index in
                let option = DeckPlace.allCases[index]
                HUDLookRow(
                    title: option.title, image: HUDLookImages.place(option), shortcut: "⌘\(index + 1)",
                    isSelected: option == place
                ) { place = option }
            }
            section("Skins", count: TurntableSkin.all.count) { index in
                let option = TurntableSkin.all[index]
                HUDLookRow(
                    title: option.title, image: HUDLookImages.skin(option.id), shortcut: "⌥⌘\(index + 1)",
                    isSelected: option.id == skin.id
                ) { skin = option }
            }
            section("Camera", count: TurntableCameraView.allCases.count) { index in
                let view = TurntableCameraView.allCases[index]
                HUDLookRow(
                    title: view.title, image: HUDLookImages.view(view), shortcut: "\(index + 1)",
                    isSelected: view == cameraView
                ) { cameraView = view }
            }
        }
    }

    private var header: some View {
        HUDPanelHeader(
            title: "Look & Feel", closeLabel: "Hide look and feel", closeHelp: "Hide look and feel (L)", close: hide
        )
    }

    /// A titled list of rows. Not lazy: every row is built with the panel, so they all slide in with it instead of
    /// appearing on their own.
    private func section(_ title: String, count: Int, @ViewBuilder row: @escaping (Int) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .hudLabelStyle(0.45)
            VStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { row($0) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// One choice: a small picture of it, its name, a tick when it is chosen, and its key.
private struct HUDLookRow: View {
    let title: String
    let image: NSImage?
    let shortcut: String
    let isSelected: Bool
    let select: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                picture
                    .frame(width: HUDLayout.thumbnail.width, height: HUDLayout.thumbnail.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(isSelected ? 0.95 : isHovered ? 0.85 : 0.7))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.hudAccent)
                        .opacity(isSelected ? 1 : 0)
                        .scaleEffect(isSelected ? 1 : 0.6)
                    key
                }
            }
            .frame(height: 44)
            // The picture lines up with the section's title, and only the highlight reaches past it.
            .padding(.horizontal, HUDListRow.bleed - HUDListRow.inset)
            .hudListRow(isSelected: isSelected, radius: 10)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .help("\(title) (\(shortcut))")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var key: some View {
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

    @ViewBuilder private var picture: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color.white.opacity(0.06)
        }
    }
}

/// The pictures on the rows, bundled as `place-<name>.png`, `skin-<id>.png` and `view-<view>.png`.
@MainActor
enum HUDLookImages {
    private static var cache: [String: NSImage] = [:]

    static func place(_ place: DeckPlace) -> NSImage? { image("place-\(place.rawValue)") }
    static func skin(_ id: String) -> NSImage? { image("skin-\(id)") }
    static func view(_ view: TurntableCameraView) -> NSImage? { image("view-\(view.rawValue)") }

    private static func image(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let image = Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
        cache[name] = image
        return image
    }
}
