import SwiftUI

/// How the side panel shows an issue, an empty state or a load: an icon in a tile, a title, and one short line on
/// what to do, whose actions are links inside it (Amit, 2026-12-13). The panel speaks only of the music.
struct HUDIssue<Icon: View>: View {
    let title: String
    /// Markdown; a link's URL is `rp:` and the action's name, handed to `act`.
    var detail: String?
    var help: String?
    var act: (String) -> Void = { _ in }
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(spacing: 12) {
            icon()
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                if let detail {
                    Text(Self.linked(detail))
                        .font(.system(size: 12))
                        .lineSpacing(2)
                        .foregroundStyle(.white.opacity(0.5))
                        .environment(\.openURL, OpenURLAction { url in
                            act(url.absoluteString.replacingOccurrences(of: "rp:", with: ""))
                            return .handled
                        })
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }

    /// The detail with its links in the accent colour, a little heavier than the words around them.
    static func linked(_ markdown: String, size: CGFloat = 12) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in text.runs where run.link != nil {
            text[run.range].foregroundColor = .hudAccent
            text[run.range].font = .system(size: size, weight: .medium)
        }
        return text
    }
}

extension HUDIssue where Icon == HUDIssueSymbol {
    init(symbol: String, title: String, detail: String? = nil, help: String? = nil, act: @escaping (String) -> Void = { _ in }) {
        self.init(title: title, detail: detail, help: help, act: act) { HUDIssueSymbol(name: symbol) }
    }
}

/// A symbol in the issue tile.
struct HUDIssueSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
            .hudStateTile(side: HUDIssueTile.side)
    }
}

enum HUDIssueTile {
    static let side: CGFloat = 40
}

/// A record with a slash across it: nothing on the platter.
struct HUDNoRecordMark: View {
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: "opticaldisc")
            .font(.system(size: size, weight: .light))
            .foregroundStyle(.white.opacity(0.3))
            .overlay {
                Capsule()
                    .fill(.white.opacity(0.3))
                    .frame(width: size * 1.2, height: max(1.5, size * 0.045))
                    .background(Capsule().fill(Color.black.opacity(0.5)).padding(-size * 0.04))
                    .rotationEffect(.degrees(45))
            }
            .accessibilityHidden(true)
    }
}

/// The cover shown for a record without one (Amit's version A, 2026-12-13): a dark sleeve, a black record with grooves
/// and a sheen, and a label in the app's blue. Drawn once; nothing in it moves.
struct HUDGenericCover: View {
    let side: CGFloat

    var body: some View {
        Canvas { context, size in
            let s = size.width
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [Color(white: 0.17), Color(white: 0.075), Color(white: 0.04)]),
                    center: CGPoint(x: s * 0.3, y: s * 0.2), startRadius: 0, endRadius: s * 1.1
                )
            )
            let centre = CGPoint(x: s / 2, y: s / 2)
            let disc = s * 0.336
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.6), radius: s * 0.06, y: s * 0.05))
                layer.fill(circle(centre, disc), with: .color(Color(white: 0.045)))
            }
            // Grooves, fine and close.
            var r = disc - s * 0.01
            while r > s * 0.12 {
                context.stroke(circle(centre, r), with: .color(.white.opacity(0.045)), lineWidth: s * 0.002)
                r -= s * 0.011
            }
            // Two soft highlights across the grooves, as light on vinyl, fading in and out around the record.
            let sheen = Color.white.opacity(0.07)
            context.fill(
                circle(centre, disc),
                with: .conicGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0), .init(color: sheen, location: 0.12), .init(color: .clear, location: 0.26),
                        .init(color: .clear, location: 0.5), .init(color: sheen, location: 0.62), .init(color: .clear, location: 0.76),
                        .init(color: .clear, location: 1),
                    ]),
                    center: centre, angle: .degrees(-20)
                )
            )
            context.fill(
                circle(centre, s * 0.105),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.61, green: 0.76, blue: 1), .hudAccent, Color(red: 0.25, green: 0.44, blue: 0.82)]),
                    center: CGPoint(x: centre.x - s * 0.03, y: centre.y - s * 0.035), startRadius: 0, endRadius: s * 0.13
                )
            )
            context.fill(circle(centre, s * 0.012), with: .color(Color(white: 0.045)))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private func circle(_ centre: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }
}
