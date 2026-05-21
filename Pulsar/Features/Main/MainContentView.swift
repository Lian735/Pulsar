import SwiftUI
import UniformTypeIdentifiers

struct MainContentView: View {
    @ObservedObject var viewModel: ContentViewModel
    @ObservedObject var runner: DemucsRunner
    @ObservedObject var analyzer: AudioAnalyzer
    @ObservedObject var playback: AudioPlaybackController
    @ObservedObject var afterEffectsSync: AfterEffectsSyncController

    @Binding var isTargeted: Bool
    @Binding var inputMode: AnalysisInputMode
    @Binding var selectedStemURLs: Set<URL>
    @Binding var selectedMarkerIndices: Set<Int>
    @Binding var selectionRect: CGRect?
    @Binding var deletionSelectionRect: CGRect?
    @Binding var deletionMarkerIndices: Set<Int>
    @Binding var pendingMarkerDragDelta: Double
    @Binding var beatBackgroundGlowAmount: Double
    @Binding var stemGlowAmounts: [URL: Double]
    @Binding var isAdvancedOptionsPopoverPresented: Bool
    @Binding var isAfterEffectsOptionsPopoverPresented: Bool
    @Binding var previewBeatGlowEnabled: Bool
    @Binding var isStemMixReadyPopoverPresented: Bool
    @Binding var isAfterEffectsEmergencySetupPresented: Bool

    let isAnalysisBusy: Bool
    let onImport: () -> Void
    let onExportStemMix: () -> Void
    let onFinishMarkerDrag: (Double) -> Void
    let onDeleteMarkerNear: (Double) -> Void
    let onDeleteMarkers: (Set<Int>) -> Void
    let onPublishAfterEffects: () -> Void
    let onRevealInstalledPlugin: () -> Void
    let onRevealSyncFile: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InputPickerView(
                runner: runner,
                analyzer: analyzer,
                inputMode: $inputMode,
                selectedStemURLs: $selectedStemURLs,
                isStemMixReadyPopoverPresented: $isStemMixReadyPopoverPresented,
                hasSamples: !analyzer.samples.isEmpty,
                iconName: viewModel.iconName(for:),
                onImport: onImport,
                onExportStemMix: onExportStemMix
            )

            VStack(spacing: 10) {
                VStack(spacing: 0) {
                    EditableWaveformView(
                        peaks: analyzer.waveformPeaks,
                        markers: analyzer.beatTimestamps,
                        selectedMarkerIndices: selectedMarkerIndices,
                        pendingMarkerDragDelta: pendingMarkerDragDelta,
                        duration: analyzer.duration,
                        playheadTime: playback.currentTime,
                        selectionRect: selectionRect,
                        deletionSelectionRect: deletionSelectionRect,
                        deletionMarkerIndices: deletionMarkerIndices,
                        onSelectionChanged: { selectedMarkerIndices = $0 },
                        onSelectionRectChanged: { selectionRect = $0 },
                        onDeletionSelectionChanged: { deletionMarkerIndices = $0 },
                        onDeletionSelectionRectChanged: { deletionSelectionRect = $0 },
                        onDeleteMarkers: onDeleteMarkers,
                        onMarkerDragChanged: { pendingMarkerDragDelta = $0 },
                        onMarkerDragEnded: onFinishMarkerDrag,
                        onDeleteMarkerNear: onDeleteMarkerNear,
                        onTogglePlayback: {
                            guard canControlPlayback else { return }
                            playback.togglePlayback()
                        }
                    )
                    .disabled(isAnalysisBusy)
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
                    .padding(.horizontal, 13)
                    Divider()
                    TimelineScrubber(
                        duration: analyzer.duration,
                        currentTime: playback.currentTime,
                        markers: analyzer.beatTimestamps,
                        onTogglePlayback: {
                            guard canControlPlayback else { return }
                            playback.togglePlayback()
                        },
                        onSeek: { playback.seek(to: $0) }
                    )
                    .frame(height: 54)
                    .disabled(!canControlPlayback)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 1)
                .background(Color.primary.opacity(0.06 + (0.08 * beatBackgroundGlowAmount)))
                .clipShape(RoundedRectangle(cornerRadius: pulsarCornerRadius))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: pulsarCornerRadius))
                .opacity(isAnalysisBusy && !analyzer.waveformPeaks.isEmpty ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.24), value: analyzer.analysisRevision)
                .animation(.easeInOut(duration: 0.18), value: isAnalysisBusy)
                .overlay {
                    if analyzer.waveformPeaks.isEmpty && !analyzer.isLoading {
                        emptyWaveformState
                    }
                }

                TransportBarView(
                    analyzer: analyzer,
                    playback: playback,
                    canControlPlayback: canControlPlayback,
                    selectedMarkerIndices: selectedMarkerIndices,
                    timecode: viewModel.timecode,
                    onUndo: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            analyzer.undoMarkerEdit()
                            selectedMarkerIndices.removeAll()
                        }
                    },
                    onRedo: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            analyzer.redoMarkerEdit()
                            selectedMarkerIndices.removeAll()
                        }
                    },
                    onDelete: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            analyzer.deleteMarkers(at: selectedMarkerIndices)
                            selectedMarkerIndices.removeAll()
                        }
                    }
                )
            }

            if !analyzer.samples.isEmpty {
                AfterEffectsSyncPanel(
                    afterEffectsSync: afterEffectsSync,
                    isOptionsPopoverPresented: $isAfterEffectsOptionsPopoverPresented,
                    canPublish: viewModel.canPublishAfterEffectsSync(selectedMarkerIndices: selectedMarkerIndices),
                    markerLabelColorName: viewModel.markerLabelColorName,
                    onPublish: onPublishAfterEffects,
                    onRevealInstalledPlugin: onRevealInstalledPlugin,
                    onRevealSyncFile: onRevealSyncFile,
                    onEmergencySetup: { isAfterEffectsEmergencySetupPresented = true }
                )
            }

            if !analyzer.samples.isEmpty {
                AdvancedOptionsSection(
                    analyzer: analyzer,
                    isPopoverPresented: $isAdvancedOptionsPopoverPresented,
                    previewBeatGlowEnabled: $previewBeatGlowEnabled,
                    isDisabled: analyzer.samples.isEmpty
                )
            }

            StatusBarView(
                runner: runner,
                analyzer: analyzer,
                selectedMarkerCount: selectedMarkerIndices.count
            )
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var emptyWaveformState: some View {
        VStack(spacing: 12) {
            Image(systemName: isTargeted ? "arrow.down.app.dashed" : "app.dashed")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 46, weight: .regular))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)

            Text(isTargeted ? "Drop to import audio" : "Import or drop an audio file")
                .font(.headline)
        }
        .padding()
    }

    private var canControlPlayback: Bool {
        !analyzer.samples.isEmpty && !isAnalysisBusy
    }
}
