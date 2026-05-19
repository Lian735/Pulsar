import SwiftUI

struct AfterEffectsEmergencySetupSheet: View {
    @ObservedObject var afterEffectsSync: AfterEffectsSyncController
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Emergency Setup", systemImage: "wrench.and.screwdriver")
                    .font(.headline)

                Spacer()

                Button("Done") {
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
            }

            ScrollView {
                Text(afterEffectsSync.emergencySetupGuide)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 320)
        }
        .padding(18)
        .frame(width: 680, height: 480)
    }
}
