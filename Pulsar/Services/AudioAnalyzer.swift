import AVFoundation
import Accelerate
import Combine
import Foundation

@MainActor
final class AudioAnalyzer: ObservableObject {
    @Published var threshold: Double = 1.45 {
        didSet { scheduleAnalysis() }
    }

    @Published var minimumSpacing: Double = 0.10 {
        didSet { scheduleAnalysis() }
    }

    @Published private(set) var audioURL: URL?
    @Published private(set) var samples: [Float] = []
    @Published private(set) var waveformPeaks: [Float] = []
    @Published private(set) var beatTimestamps: [Double] = []
    @Published private(set) var sampleRate: Double = 44_100
    @Published private(set) var duration: Double = 0
    @Published private(set) var isLoading = false
    @Published private(set) var isAnalyzing = false
    @Published private(set) var status = "Drop an audio file to begin."
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var analysisRevision = 0
    @Published private(set) var beatTimestampsBySourceURL: [URL: [Double]] = [:]

    private var analysisWorkItem: DispatchWorkItem?
    private var analysisGeneration = 0
    private var undoStack: [[Double]] = []
    private var redoStack: [[Double]] = []
    private var currentAnalysisSources: [LoadedAudio] = []
    private var currentSourceURLs: [URL] = []
    private var currentDisplayName: String?

    func loadAudioFile(_ url: URL) {
        loadAudioFiles([url], displayName: url.lastPathComponent)
    }

    func loadAudioFiles(_ urls: [URL], displayName: String? = nil) {
        guard !urls.isEmpty else { return }

        audioURL = urls.first
        currentDisplayName = displayName ?? Self.describe(urls: urls)
        isLoading = true
        isAnalyzing = false
        status = urls.count == 1
            ? "Loading \(currentDisplayName ?? urls[0].lastPathComponent)..."
            : "Loading preview mix and analyzing \(urls.count) stems individually..."
        if samples.isEmpty {
            waveformPeaks.removeAll(keepingCapacity: true)
            beatTimestamps.removeAll(keepingCapacity: true)
        }
        clearHistory()
        analysisWorkItem?.cancel()

        let threshold = Float(self.threshold)
        let minimumSpacing = self.minimumSpacing
        let generation = analysisGeneration + 1
        analysisGeneration = generation

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let loadedSources = try Self.loadPCMBuffers(from: urls)
                let previewAudio = try Self.makePreviewAudio(from: loadedSources)
                let peaks = Self.makeWaveformPeaks(from: previewAudio.samples, targetBinCount: 2_400)
                let analysis = Self.analyzeLoadedSourcesDetailed(
                    loadedSources,
                    threshold: threshold,
                    minimumSpacing: minimumSpacing,
                    duration: previewAudio.duration
                )

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.analysisGeneration == generation else { return }
                    self.currentAnalysisSources = loadedSources
                    self.currentSourceURLs = urls
                    self.samples = previewAudio.samples
                    self.waveformPeaks = peaks
                    self.beatTimestamps = analysis.mergedResult.timestamps
                    self.beatTimestampsBySourceURL = Self.sourceBeatMap(
                        urls: urls,
                        sourceResults: analysis.sourceResults
                    )
                    self.sampleRate = previewAudio.sampleRate
                    self.duration = previewAudio.duration
                    self.isLoading = false
                    self.isAnalyzing = false
                    self.analysisRevision += 1
                    self.status = Self.statusMessage(
                        markerCount: analysis.mergedResult.candidates.count,
                        sourceCount: loadedSources.count,
                        displayName: displayName ?? Self.describe(urls: urls),
                        usedBeatGrid: analysis.mergedResult.usedBeatGrid
                    )
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.analysisGeneration == generation else { return }
                    self.currentAnalysisSources.removeAll(keepingCapacity: true)
                    self.currentSourceURLs.removeAll(keepingCapacity: true)
                    self.beatTimestampsBySourceURL.removeAll(keepingCapacity: true)
                    self.isLoading = false
                    self.isAnalyzing = false
                    self.status = "Unable to analyze \(displayName ?? Self.describe(urls: urls)): \(error.localizedDescription)"
                }
            }
        }
    }

    func reanalyzeCurrentAudio() {
        scheduleAnalysis()
    }

    func reportImportFailure(_ error: Error, fileName: String) {
        isLoading = false
        isAnalyzing = false
        status = "Unable to import \(fileName): \(error.localizedDescription)"
    }

    func deleteMarker(near timestamp: Double, tolerance: Double) {
        guard let index = beatTimestamps.enumerated().min(by: {
            abs($0.element - timestamp) < abs($1.element - timestamp)
        })?.offset else {
            return
        }

        guard abs(beatTimestamps[index] - timestamp) <= tolerance else { return }
        deleteMarkers(at: Set([index]))
    }

    func deleteMarkers(at indices: Set<Int>) {
        guard !indices.isEmpty else { return }

        let filteredMarkers = beatTimestamps.enumerated().compactMap { index, timestamp in
            indices.contains(index) ? nil : timestamp
        }

        replaceMarkersWithUndo(filteredMarkers)
    }

    func moveMarkers(at indices: Set<Int>, by delta: Double) {
        guard !indices.isEmpty, duration > 0 else { return }

        var updated = beatTimestamps
        for index in indices where updated.indices.contains(index) {
            updated[index] = min(max(updated[index] + delta, 0), duration)
        }

        replaceMarkersWithUndo(updated.sorted())
    }

    func undoMarkerEdit() {
        guard let previousMarkers = undoStack.popLast() else { return }
        redoStack.append(beatTimestamps)
        beatTimestamps = previousMarkers
        updateHistoryAvailability()
    }

    func redoMarkerEdit() {
        guard let nextMarkers = redoStack.popLast() else { return }
        undoStack.append(beatTimestamps)
        beatTimestamps = nextMarkers
        updateHistoryAvailability()
    }

    private func scheduleAnalysis() {
        guard !currentAnalysisSources.isEmpty else { return }

        analysisWorkItem?.cancel()
        analysisGeneration += 1

        let analysisSources = currentAnalysisSources
        let currentThreshold = Float(threshold)
        let currentMinimumSpacing = minimumSpacing
        let currentDuration = duration
        let sourceCount = analysisSources.count
        let sourceURLs = currentSourceURLs
        let displayName = currentDisplayName ?? audioURL?.lastPathComponent ?? "current audio"
        let generation = analysisGeneration

        isAnalyzing = true

        var workItem: DispatchWorkItem?
        workItem = DispatchWorkItem { [weak self] in
            let analysis = Self.analyzeLoadedSourcesDetailed(
                analysisSources,
                threshold: currentThreshold,
                minimumSpacing: currentMinimumSpacing,
                duration: currentDuration
            )

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.analysisGeneration == generation,
                      workItem?.isCancelled == false
                else { return }

                self.beatTimestamps = analysis.mergedResult.timestamps
                self.beatTimestampsBySourceURL = Self.sourceBeatMap(
                    urls: sourceURLs,
                    sourceResults: analysis.sourceResults
                )
                self.isAnalyzing = false
                self.status = Self.statusMessage(
                    markerCount: analysis.mergedResult.candidates.count,
                    sourceCount: sourceCount,
                    displayName: displayName,
                    usedBeatGrid: analysis.mergedResult.usedBeatGrid
                )
                self.clearHistory()
            }
        }

        analysisWorkItem = workItem

        if let workItem {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.04, execute: workItem)
        }
    }

    private func replaceMarkersWithUndo(_ markers: [Double]) {
        undoStack.append(beatTimestamps)

        if undoStack.count > 100 {
            undoStack.removeFirst()
        }

        redoStack.removeAll(keepingCapacity: true)
        beatTimestamps = markers
            .filter { $0.isFinite }
            .map { min(max($0, 0), duration) }
            .sorted()
        updateHistoryAvailability()
        status = "Edited \(beatTimestamps.count) markers."
    }

    private func clearHistory() {
        undoStack.removeAll(keepingCapacity: true)
        redoStack.removeAll(keepingCapacity: true)
        updateHistoryAvailability()
    }

    private func updateHistoryAvailability() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }
}
