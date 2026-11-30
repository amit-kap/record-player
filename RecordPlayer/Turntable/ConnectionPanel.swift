import SwiftUI

/// The playback panel before Apple Music can play: three numbered steps and one button that does the next one.
/// When all three are done, the controls push it out (see `ContentView`).
struct ConnectionPanel: View {
    let connection: AppleMusicConnection
    let hide: () -> Void

    private var state: AppleMusicConnection.State { connection.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 8) {
                Text(copy.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                Text(copy.description)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 24)
            steps
            Spacer(minLength: 16)
            if let action = copy.action {
                actionButton(action)
            }
        }
        .padding(HUDLayout.detailPadding)
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity)
        .hudGlass()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connect Apple Music")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 5, height: 5)
            Text(copy.status)
                .hudLabelStyle(0.6)
            Spacer()
            HUDButton(
                symbol: "sidebar.right", size: 11, label: "Hide playback", help: "Hide playback (H)", side: 24,
                action: hide
            )
        }
        .frame(height: 24)
        .padding(.trailing, -4)
    }

    private var dotColor: Color {
        if state == .connected { return .hudAccent }
        return connection.needsAction ? Self.attention : .white.opacity(0.25)
    }

    /// Orange: a step that went wrong and needs the user.
    private static let attention = Color(red: 1, green: 0.62, blue: 0.04)

    // MARK: Steps

    private var steps: some View {
        VStack(spacing: 0) {
            ForEach(AppleMusicConnection.Step.allCases, id: \.self) { step in
                let mark = mark(for: step)
                HStack(spacing: 12) {
                    badge(step, mark)
                    Text(step.title)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(mark == .toDo ? 0.5 : 0.9))
                }
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .overlay(alignment: .bottom) {
                    if step != .subscription { hairline(0.06) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(mark.spoken)
            }
        }
        .overlay(alignment: .top) { hairline(0.1) }
        .animation(.easeOut(duration: 0.2), value: state)
    }

    private enum Mark {
        case done, next, needsAction, toDo

        var spoken: String {
            switch self {
            case .done: "Done"
            case .next: "Next"
            case .needsAction: "Needs you"
            case .toDo: "To do"
            }
        }
    }

    private func mark(for step: AppleMusicConnection.Step) -> Mark {
        if state == .connected { return .done }
        // Offline, nothing can be read, so no step counts as done.
        guard state != .offline, let current = connection.currentStep else { return .toDo }
        if step.rawValue < current.rawValue { return .done }
        if step.rawValue > current.rawValue { return .toDo }
        return connection.needsAction ? .needsAction : .next
    }

    private func badge(_ step: AppleMusicConnection.Step, _ mark: Mark) -> some View {
        ZStack {
            switch mark {
            case .done:
                Circle().fill(Color.hudAccent)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            case .next:
                Circle().strokeBorder(Color.hudAccent.opacity(0.9), lineWidth: 1)
                number(step, color: .hudAccent, weight: .semibold)
            case .needsAction:
                Circle().fill(Self.attention)
                number(step, color: Color(red: 0.11, green: 0.08, blue: 0.02), weight: .bold)
            case .toDo:
                Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1)
                number(step, color: .white.opacity(0.45), weight: .medium)
            }
        }
        .frame(width: 20, height: 20)
    }

    private func number(_ step: AppleMusicConnection.Step, color: Color, weight: Font.Weight) -> some View {
        Text("\(step.rawValue)")
            .font(.system(size: 10, weight: weight, design: .monospaced))
            .foregroundStyle(color)
    }

    private func hairline(_ opacity: Double) -> some View {
        Rectangle().fill(.white.opacity(opacity)).frame(height: 0.5)
    }

    // MARK: Action

    private func actionButton(_ action: Action) -> some View {
        Button {
            switch action.kind {
            case .allow: Task { await connection.allowAccess() }
            case .settings: connection.openSettings()
            case .music: connection.openMusic()
            case .retry: Task { await connection.refresh() }
            }
        } label: {
            HStack(spacing: 8) {
                Text(action.title)
                    .hudLabelStyle(0.8)
                if action.kind == .settings || action.kind == .music {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(Color.hudAccent)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.hudAccent.opacity(0.7), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state == .checking)
    }

    // MARK: Copy

    private struct Action {
        enum Kind { case allow, settings, music, retry }
        let title: String
        let kind: Kind
    }

    private struct Copy {
        let status: String
        let title: String
        let description: String
        let action: Action?
    }

    private var copy: Copy {
        switch state {
        case .checking, .notAsked:
            Copy(
                status: "Not connected", title: "Connect Apple Music",
                description: "Three steps to play your Apple Music on the turntable.",
                action: Action(title: "Allow access", kind: .allow)
            )
        case .accessOff:
            Copy(
                status: "Access off", title: "Allow Apple Music",
                description: "Turn on Record Player in System Settings. It reopens when you do.",
                action: Action(title: "Open Settings", kind: .settings)
            )
        case .notSignedIn:
            Copy(
                status: "Waiting for sign-in", title: "Sign in to Apple Music",
                description: "Sign in in the Music app. This panel moves on by itself.",
                action: Action(title: "Open Music", kind: .music)
            )
        case .noSubscription:
            Copy(
                status: "Waiting for subscription", title: "Playing needs Apple Music",
                description: "Start a plan in the Music app. This panel moves on by itself.",
                action: Action(title: "Get Apple Music", kind: .music)
            )
        case .offline:
            Copy(
                status: "Offline", title: "You\u{2019}re offline",
                description: "Connect to the internet to reach Apple Music.",
                action: Action(title: "Try again", kind: .retry)
            )
        case .connected:
            Copy(
                status: "Connected", title: "Connected",
                description: "You\u{2019}re ready to load a record.",
                action: nil
            )
        }
    }
}
