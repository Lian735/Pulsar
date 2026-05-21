import AppKit
import Combine
import Foundation

@MainActor
final class AppCommandController: ObservableObject {
    @Published private(set) var canOpenAudio = true
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var canControlPlayback = false
    @Published private(set) var isPlaying = false

    var openAudio: (() -> Void)?
    var undo: (() -> Void)?
    var redo: (() -> Void)?
    var togglePlayback: (() -> Void)?
    var stopPlayback: (() -> Void)?

    func updateState(
        canUndo: Bool,
        canRedo: Bool,
        canControlPlayback: Bool,
        isPlaying: Bool
    ) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.canControlPlayback = canControlPlayback
        self.isPlaying = isPlaying
    }

    func performOpenAudio() {
        openAudio?()
    }

    func performUndo() {
        guard canUndo else { return }
        undo?()
    }

    func performRedo() {
        guard canRedo else { return }
        redo?()
    }

    func performTogglePlayback() {
        guard canControlPlayback else { return }
        togglePlayback?()
    }

    func performStopPlayback() {
        guard canControlPlayback else { return }
        stopPlayback?()
    }

    func showAboutPanel() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "Pulsar",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            .version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            .credits: Self.legalCredits()
        ])
    }

    private static func legalCredits() -> NSAttributedString {
        let text = """
        Pulsar uses Demucs for local stem separation.

        Legal information:
        Imprint: https://www.moysoft.com/en/imprint.html
        Privacy Policy: https://www.moysoft.com/en/privacy
        EULA: https://www.moysoft.com/en/eula
        """

        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.labelColor
            ]
        )

        for urlString in [
            "https://www.moysoft.com/en/imprint.html",
            "https://www.moysoft.com/en/privacy",
            "https://www.moysoft.com/en/eula"
        ] {
            let range = (text as NSString).range(of: urlString)
            guard range.location != NSNotFound, let url = URL(string: urlString) else { continue }
            attributed.addAttributes([
                .link: url,
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ], range: range)
        }

        return attributed
    }
}
