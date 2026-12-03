import SwiftUI

/// A short alert that floats at the top of the window, over the deck: what went wrong, and what to do about it.
struct Toast: Equatable {
    enum Kind: Equatable {
        /// Something failed: an orange warning.
        case problem
        /// Something the user should know, with the SF Symbol that shows it.
        case notice(String)
    }

    var kind: Kind = .problem
    var message: String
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
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(symbolColor)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 16)
            Text(toast.message)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .contentTransition(.opacity)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360, alignment: .leading)
            if let title = toast.actionTitle {
                Button(title, action: act)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.hudAccent)
                    .fixedSize()
                    .transition(.opacity)
            }
            HUDButton(symbol: "xmark", size: 10, label: "Dismiss", help: "Dismiss", side: 24, action: dismiss)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .hudGlass(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var symbol: String {
        switch toast.kind {
        case .problem: "exclamationmark.triangle.fill"
        case .notice(let name): name
        }
    }

    private var symbolColor: Color {
        switch toast.kind {
        case .problem: .orange.opacity(0.9)
        case .notice: .white.opacity(0.9)
        }
    }
}
