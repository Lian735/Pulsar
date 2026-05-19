import SwiftUI

struct StatusBarView: View {
    @ObservedObject var runner: DemucsRunner
    @ObservedObject var analyzer: AudioAnalyzer
    let selectedMarkerCount: Int

    var body: some View {
        HStack(spacing: 12) {
            Label(runner.status, systemImage: runner.isProcessing ? "clock" : "checkmark")
                .lineLimit(1)

            Divider()
                .frame(height: 18)

            Label(analyzer.status, systemImage: analyzer.isAnalyzing ? "scope" : "dot.scope")
                .lineLimit(1)

            Spacer()

            Text("\(selectedMarkerCount) selected")
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Text("\(analyzer.beatTimestamps.count) markers")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
