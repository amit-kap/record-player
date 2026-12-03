import SwiftUI

/// The full-height panel on the left: how the deck looks. A theme (⌘1–⌘4) and a camera view (1–4), each a card
/// with a picture of it. Press L or its button to hide it. It and the playback panel show one at a time.
struct HUDLookPanel: View {
    @Binding var theme: TurntableTheme
    @Binding var cameraView: TurntableCameraView
    let hide: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            section("Theme") {
                ForEach(Array(TurntableTheme.all.enumerated()), id: \.element.id) { index, option in
                    HUDLookCard(
                        title: option.title, image: HUDLookImages.theme(option.id), shortcut: "⌘\(index + 1)",
                        isSelected: option.id == theme.id
                    ) { theme = option }
                }
            }
            section("Camera") {
                ForEach(Array(TurntableCameraView.allCases.enumerated()), id: \.element) { index, view in
                    HUDLookCard(
                        title: view.title, image: HUDLookImages.view(view), shortcut: "\(index + 1)",
                        isSelected: view == cameraView
                    ) { cameraView = view }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(HUDLayout.detailPadding)
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .hudGlass()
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
                symbol: "paintpalette", size: 11, label: "Hide look and feel", help: "Hide look and feel (L)",
                side: 24, action: hide
            )
        }
        .frame(height: 24)
        .padding(.leading, -4)
        .padding(.trailing, -4)
        .accessibilityElement(children: .contain)
    }

    private func section(_ title: String, @ViewBuilder cards: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .hudLabelStyle(0.45)
                .padding(.top, 20)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) { cards() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// One choice: a picture of it, then its name, a tick when it is chosen, and its key.
private struct HUDLookCard: View {
    let title: String
    let image: NSImage?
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
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color.white.opacity(0.06)
        }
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
