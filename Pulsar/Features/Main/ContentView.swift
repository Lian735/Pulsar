import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var runner = DemucsRunner()
    @StateObject private var analyzer = AudioAnalyzer()
    @StateObject private var playback = AudioPlaybackController()
    @StateObject private var afterEffectsSync = AfterEffectsSyncController()

    @StateObject private var viewModel: ContentViewModel

    @State private var isTargeted = false
    @State private var isImporterPresented = false
    @State private var inputMode: AnalysisInputMode = .source
    @State private var selectedStemURLs: Set<URL> = []
    @State private var selectedMarkerIndices: Set<Int> = []
    @State private var selectionRect: CGRect?
    @State private var deletionSelectionRect: CGRect?
    @State private var deletionMarkerIndices: Set<Int> = []
    @State private var pendingMarkerDragDelta: Double = 0
    @State private var beatBackgroundGlowAmount: Double = 0
    @State private var stemGlowAmounts: [URL: Double] = [:]
    @State private var beatGlowGeneration = 0
    @State private var stemGlowGenerations: [URL: Int] = [:]
    @State private var previousPlaybackTime: Double = 0
    @State private var isAdvancedOptionsPopoverPresented = false
    @State private var isAfterEffectsOptionsPopoverPresented = false
    @State private var previewBeatGlowEnabled = true
    @State private var isStemMixReadyPopoverPresented = false
    @State private var isAfterEffectsEmergencySetupPresented = false

    init() {
        let runner = DemucsRunner()
        let analyzer = AudioAnalyzer()
        let playback = AudioPlaybackController()
        let afterEffectsSync = AfterEffectsSyncController()

        _runner = StateObject(wrappedValue: runner)
        _analyzer = StateObject(wrappedValue: analyzer)
        _playback = StateObject(wrappedValue: playback)
        _afterEffectsSync = StateObject(wrappedValue: afterEffectsSync)
        _viewModel = StateObject(
            wrappedValue: ContentViewModel(
                runner: runner,
                analyzer: analyzer,
                playback: playback,
                afterEffectsSync: afterEffectsSync
            )
        )
    }

    var body: some View {
        mainContent
        .background(TextFocusDismisser())
        .background(SpaceKeyHandler(onSpace: { playback.togglePlayback() }))
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.audio]) { result in
            if case let .success(url) = result {
                importAudio(url)
            }
        }
        .onAppear { viewModel.startAfterEffectsConnectionMonitor() }
        .onDisappear { viewModel.stopAfterEffectsConnectionMonitor() }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isTargeted) { providers in
            viewModel.handleDrop(providers, importAudio: importAudio)
        }
        .onChange(of: runner.stemFiles, initial: false) { previousStemFiles, stemFiles in
            viewModel.handleStemFilesChanged(
                previousStemFiles: previousStemFiles,
                stemFiles: stemFiles,
                inputMode: inputMode,
                setSelectedStemURLs: { selectedStemURLs = $0 },
                setStemMixReadyPopoverPresented: { isStemMixReadyPopoverPresented = $0 },
                refreshAnalysisInput: refreshAnalysisInput
            )
        }
        .onChange(of: inputMode) { _, _ in refreshAnalysisInput() }
        .onChange(of: selectedStemURLs) { _, _ in
            if inputMode == .stems {
                refreshAnalysisInput()
            }
        }
        .onChange(of: analyzer.analysisRevision, initial: false) { _, _ in
            withAnimation(.easeInOut(duration: 0.24)) {
                viewModel.handleAnalysisRevisionChanged(
                    resetMarkerUI: {
                        selectedMarkerIndices.removeAll()
                        deletionMarkerIndices.removeAll()
                        deletionSelectionRect = nil
                    },
                    resetGlowState: {
                        stemGlowAmounts.removeAll(keepingCapacity: true)
                        stemGlowGenerations.removeAll(keepingCapacity: true)
                        beatBackgroundGlowAmount = 0
                        previousPlaybackTime = 0
                    }
                )
            }
            viewModel.publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: selectedMarkerIndices)
        }
        .onChange(of: analyzer.beatTimestamps) { _, _ in
            viewModel.publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: selectedMarkerIndices)
        }
        .onChange(of: selectedMarkerIndices) { _, _ in
            viewModel.publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: selectedMarkerIndices)
        }
        .onChange(of: afterEffectsSync.settings) { _, _ in
            viewModel.publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: selectedMarkerIndices)
        }
        .onChange(of: playback.currentTime) { _, currentTime in
            viewModel.handlePlaybackMarkerGlow(
                currentTime: currentTime,
                previousPlaybackTime: &previousPlaybackTime,
                previewBeatGlowEnabled: previewBeatGlowEnabled,
                inputMode: inputMode,
                selectedStemURLs: selectedStemURLs,
                triggerBeatGlow: triggerBeatGlow,
                triggerStemGlow: triggerStemGlow
            )
        }
        .sheet(isPresented: $isAfterEffectsEmergencySetupPresented) {
            AfterEffectsEmergencySetupSheet(
                afterEffectsSync: afterEffectsSync,
                isPresented: $isAfterEffectsEmergencySetupPresented
            )
        }
    }

    private var mainContent: some View {
        MainContentView(
            viewModel: viewModel,
            runner: runner,
            analyzer: analyzer,
            playback: playback,
            afterEffectsSync: afterEffectsSync,
            isTargeted: $isTargeted,
            inputMode: $inputMode,
            selectedStemURLs: $selectedStemURLs,
            selectedMarkerIndices: $selectedMarkerIndices,
            selectionRect: $selectionRect,
            deletionSelectionRect: $deletionSelectionRect,
            deletionMarkerIndices: $deletionMarkerIndices,
            pendingMarkerDragDelta: $pendingMarkerDragDelta,
            beatBackgroundGlowAmount: $beatBackgroundGlowAmount,
            stemGlowAmounts: $stemGlowAmounts,
            isAdvancedOptionsPopoverPresented: $isAdvancedOptionsPopoverPresented,
            isAfterEffectsOptionsPopoverPresented: $isAfterEffectsOptionsPopoverPresented,
            previewBeatGlowEnabled: $previewBeatGlowEnabled,
            isStemMixReadyPopoverPresented: $isStemMixReadyPopoverPresented,
            isAfterEffectsEmergencySetupPresented: $isAfterEffectsEmergencySetupPresented,
            onImport: { isImporterPresented = true },
            onExportStemMix: {
                viewModel.exportCurrentStemMix(
                    inputMode: inputMode,
                    selectedStemURLs: selectedStemURLs
                )
            },
            onFinishMarkerDrag: { delta in
                viewModel.finishMarkerDrag(
                    delta: delta,
                    selectedMarkerIndices: selectedMarkerIndices,
                    clearPendingDelta: { pendingMarkerDragDelta = 0 }
                )
            },
            onDeleteMarkerNear: { timestamp in
                viewModel.deleteMarkerNear(timestamp) {
                    selectedMarkerIndices.removeAll()
                    deletionMarkerIndices.removeAll()
                    deletionSelectionRect = nil
                }
            },
            onDeleteMarkers: { indices in
                viewModel.deleteMarkers(indices) {
                    selectedMarkerIndices.removeAll()
                    deletionMarkerIndices.removeAll()
                    deletionSelectionRect = nil
                }
            },
            onPublishAfterEffects: {
                viewModel.publishAfterEffectsSync(selectedMarkerIndices: selectedMarkerIndices)
            },
            onRevealInstalledPlugin: {
                viewModel.revealInstalledAfterEffectsPluginFolder()
            },
            onRevealSyncFile: {
                viewModel.revealAfterEffectsSyncFile()
            }
        )
    }

    private func importAudio(_ url: URL) {
        viewModel.importAudio(url) {
            playback.stop()
            inputMode = .source
            selectedStemURLs.removeAll()
            selectedMarkerIndices.removeAll()
            deletionMarkerIndices.removeAll()
            deletionSelectionRect = nil
            runner.stemFiles.removeAll()
        }
    }

    private func refreshAnalysisInput() {
        viewModel.refreshAnalysisInput(
            inputMode: inputMode,
            selectedStemURLs: selectedStemURLs,
            clearMarkerSelection: {
                selectedMarkerIndices.removeAll()
                deletionMarkerIndices.removeAll()
                deletionSelectionRect = nil
            }
        )
        viewModel.publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: selectedMarkerIndices)
    }

    private func triggerBeatGlow(duration: Double) {
        beatGlowGeneration += 1
        let generation = beatGlowGeneration

        withAnimation(.easeIn(duration: 0.05)) {
            beatBackgroundGlowAmount = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard beatGlowGeneration == generation else { return }
            let outDuration = max(0.05, duration - 0.05)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                withAnimation(.easeOut(duration: outDuration)) {
                    beatBackgroundGlowAmount = 0
                }
            }
        }
    }

    private func triggerStemGlow(for stemURL: URL, duration: Double) {
        let generation = (stemGlowGenerations[stemURL] ?? 0) + 1
        stemGlowGenerations[stemURL] = generation

        withAnimation(.easeIn(duration: 0.05)) {
            stemGlowAmounts[stemURL] = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard stemGlowGenerations[stemURL] == generation else { return }
            let outDuration = max(0.05, duration - 0.05)
            withAnimation(.easeOut(duration: outDuration)) {
                stemGlowAmounts[stemURL] = 0
            }
        }
    }
}
