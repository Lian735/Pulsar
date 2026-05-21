import SwiftUI

@main
struct PulsarApp: App {
    private static let contentWidth: CGFloat = 922.5
    private static let rootPadding: CGFloat = 22

    @StateObject private var appCommands = AppCommandController()
    private let softwareUpdateController = SoftwareUpdateController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appCommands)
                .frame(width: Self.contentWidth)
                .padding(Self.rootPadding)
                .fixedSize()
        }
        .defaultSize(
            width: Self.contentWidth + (Self.rootPadding * 2),
            height: 820
        )
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Pulsar") {
                    appCommands.showAboutPanel()
                }
            }

            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    softwareUpdateController.checkForUpdates()
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Open Audio...") {
                    appCommands.performOpenAudio()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!appCommands.canOpenAudio)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    appCommands.performUndo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!appCommands.canUndo)

                Button("Redo") {
                    appCommands.performRedo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!appCommands.canRedo)
            }

            CommandMenu("Playback") {
                Button(appCommands.isPlaying ? "Pause" : "Play") {
                    appCommands.performTogglePlayback()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!appCommands.canControlPlayback)

                Button("Stop") {
                    appCommands.performStopPlayback()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!appCommands.canControlPlayback)
            }
        }
    }
}
