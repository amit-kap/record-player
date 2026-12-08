import AppKit

/// The About box, showing the version and build as "0.2 (build 67)" (`_process/develop.md`, Version).
enum AboutPanel {
    /// The version as MAJOR.MINOR, and the build: the commit count on `main`, stamped into Info.plist at build time
    /// by `scripts/stamp-build-number.sh`.
    static var versionLine: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String ?? "0")
            .split(separator: ".").prefix(2).joined(separator: ".")
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (build \(build))"
    }

    @MainActor
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: versionLine, .version: ""])
        NSApp.activate()
    }
}
