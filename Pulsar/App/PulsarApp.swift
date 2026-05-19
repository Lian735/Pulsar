import SwiftUI

@main
struct PulsarApp: App {
    private static let contentWidth: CGFloat = 922.5
    private static let rootPadding: CGFloat = 22

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(width: Self.contentWidth)
                .padding(Self.rootPadding)
                .fixedSize()
        }
        .defaultSize(
            width: Self.contentWidth + (Self.rootPadding * 2),
            height: 820
        )
        .windowResizability(.contentSize)
    }
}
