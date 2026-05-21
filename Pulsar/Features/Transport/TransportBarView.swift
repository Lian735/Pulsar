import SwiftUI

struct TransportBarView: View {
    @ObservedObject var analyzer: AudioAnalyzer
    @ObservedObject var playback: AudioPlaybackController
    let canControlPlayback: Bool
    let selectedMarkerIndices: Set<Int>
    let timecode: (Double) -> String
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(height: 30)
                        .padding(.horizontal, 12)
                        .padding(4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                }
                .help("Undo marker edit")
                .disabled(!analyzer.canUndo)
                .buttonStyle(.plain)

                Button(action: onRedo) {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(height: 30)
                        .padding(.horizontal, 12)
                        .padding(4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                }
                .help("Redo marker edit")
                .disabled(!analyzer.canRedo)
                .buttonStyle(.plain)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .frame(height: 30)
                        .padding(.horizontal, 12)
                        .foregroundStyle(selectedMarkerIndices.isEmpty ? Color.secondary.opacity(0.5) : Color.red)
                        .padding(4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(selectedMarkerIndices.isEmpty)
                .buttonStyle(.plain)

                Spacer()

                VStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        Text("\(timecode(playback.currentTime))")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 18))
                            .contentTransition(.numericText())
                            .animation(.easeInOut(duration: 0.18), value: playback.currentTime)
                        Text(" / \(timecode(analyzer.duration))")
                            .foregroundStyle(.secondary.opacity(0.7))
                            .font(.system(size: 18))
                    }
                }
            }

            Button {
                playback.togglePlayback()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(.plain)
            .help(playback.isPlaying ? "Pause" : "Play")
            .disabled(!canControlPlayback)
        }
        .buttonStyle(.bordered)
    }
}
