import SwiftUI

/// A short alert that floats at the top of the window, over the deck: what went wrong, and what to do about it.
struct Toast: Equatable {
    /// How it reads at a glance: amber may get worse, red has stopped something, green is fixed.
    enum Tone: Equatable { case warning, stopped, fixed }

    var symbol: String
    var tone: Tone
    /// What happened, in a few words.
    var title: String
    /// What it means or what to do, in one short line.
    var detail: String
    /// More, shown on hover: the system's own words.
    var help: String?
    /// The button that deals with it, if there is one.
    var actionTitle: String?
}

/// Shows a toast. It stays until it is dismissed, acted on, or its cause goes away.
struct HUDToast: View {
    let toast: Toast
    let act: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: toast.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28)
                .background(Circle().fill(tint.opacity(0.16)))
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Text(toast.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.58))
            }
            .contentTransition(.opacity)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420, alignment: .leading)
            .help(toast.help ?? "")
            if let title = toast.actionTitle {
                Button(title, action: act)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.hudAccent)
                    .fixedSize()
                    .padding(.leading, 4)
                    .transition(.opacity)
            }
            HUDButton(symbol: "xmark", size: 10, label: "Dismiss", help: "Dismiss", side: 24, action: dismiss)
        }
        .padding(8)
        .hudGlass(radius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var tint: Color {
        switch toast.tone {
        case .warning: Color(red: 1, green: 0.72, blue: 0.30)
        case .stopped: Color(red: 1, green: 0.42, blue: 0.37)
        case .fixed: Color(red: 0.37, green: 0.83, blue: 0.54)
        }
    }
}
