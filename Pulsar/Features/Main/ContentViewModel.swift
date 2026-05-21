import AppKit
import AVFoundation
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ContentViewModel: ObservableObject {
    let runner: DemucsRunner
    let analyzer: AudioAnalyzer
    let playback: AudioPlaybackController
    let afterEffectsSync: AfterEffectsSyncController

    private var afterEffectsConnectionTimer: Timer?
    private var pendingStemSeparationURL: URL?

    init(
        runner: DemucsRunner,
        analyzer: AudioAnalyzer,
        playback: AudioPlaybackController,
        afterEffectsSync: AfterEffectsSyncController
    ) {
        self.runner = runner
        self.analyzer = analyzer
        self.playback = playback
        self.afterEffectsSync = afterEffectsSync
    }

    func startAfterEffectsConnectionMonitor() {
        afterEffectsSync.refreshPluginInstallState()
        afterEffectsSync.refreshAfterEffectsConnectionStatus()
        afterEffectsConnectionTimer?.invalidate()
        afterEffectsConnectionTimer = Timer.scheduledTimer(timeInterval: 1.5, target: Self.self, selector: #selector(Self.timerFired(_:)), userInfo: WeakBox(self), repeats: true)
    }

    @objc private static func timerFired(_ timer: Timer) {
        guard let weakBox = timer.userInfo as? WeakBox<ContentViewModel>, let self = weakBox.value else { return }
        Task { @MainActor in
            self.afterEffectsSync.refreshAfterEffectsConnectionStatus()
        }
    }

    func stopAfterEffectsConnectionMonitor() {
        afterEffectsConnectionTimer?.invalidate()
        afterEffectsConnectionTimer = nil
    }

    func handleDrop(
        _ providers: [NSItemProvider],
        importAudio: @escaping (URL) -> Void
    ) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data,
                  let url = URL(dataRepresentation: data, relativeTo: nil)
            else {
                return
            }

            DispatchQueue.main.async {
                importAudio(url)
            }
        }
        return true
    }

    func importAudio(
        _ url: URL,
        resetUI: () -> Void
    ) {
        do {
            let importURL = try prepareAudioForImport(from: url)
            resetUI()
            pendingStemSeparationURL = importURL
            analyzer.loadAudioFile(importURL)
        } catch {
            analyzer.reportImportFailure(error, fileName: url.lastPathComponent)
        }
    }

    func handleStemFilesChanged(
        previousStemFiles: [URL],
        stemFiles: [URL],
        inputMode: AnalysisInputMode,
        setSelectedStemURLs: (Set<URL>) -> Void,
        setStemMixReadyPopoverPresented: @escaping (Bool) -> Void,
        refreshAnalysisInput: @escaping () -> Void
    ) {
        setSelectedStemURLs(Set(stemFiles))
        if stemFiles.isEmpty {
            setStemMixReadyPopoverPresented(false)
        } else if previousStemFiles.isEmpty {
            setStemMixReadyPopoverPresented(true)
            let dismissPopover = setStemMixReadyPopoverPresented
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                dismissPopover(false)
            }

            if inputMode == .stems {
                refreshAnalysisInput()
            }
        }
    }

    func handleAnalysisRevisionChanged(
        resetMarkerUI: () -> Void,
        resetGlowState: () -> Void
    ) {
        playback.load(samples: analyzer.samples, sampleRate: analyzer.sampleRate)
        resetMarkerUI()
        resetGlowState()
        startPendingStemSeparationIfNeeded()
    }

    func startPendingStemSeparationIfNeeded() {
        guard let pendingURL = pendingStemSeparationURL,
              analyzer.audioURL == pendingURL,
              !analyzer.isLoading,
              !runner.isProcessing
        else {
            return
        }

        pendingStemSeparationURL = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.runner.runDemucs(inputFile: pendingURL)
        }
    }

    private func prepareAudioForImport(from sourceURL: URL) throws -> URL {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let importsFolder = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("Pulsar", isDirectory: true)
        .appendingPathComponent("Imported Audio", isDirectory: true)

        try FileManager.default.createDirectory(at: importsFolder, withIntermediateDirectories: true)

        let sanitizedName = sourceURL.lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")

        guard !sanitizedName.isEmpty else {
            throw ExportError.unableToResolveImportedFile
        }

        let destinationURL = importsFolder
            .appendingPathComponent(UUID().uuidString + "-" + sanitizedName)

        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    func canPublishAfterEffectsSync(selectedMarkerIndices: Set<Int>) -> Bool {
        !analyzer.beatTimestamps.isEmpty
        && (!afterEffectsSync.settings.includeSelectedMarkersOnly || !selectedMarkerIndices.isEmpty)
    }

    func publishAfterEffectsSyncIfNeeded(selectedMarkerIndices: Set<Int>) {
        guard afterEffectsSync.settings.autoPublish,
              canPublishAfterEffectsSync(selectedMarkerIndices: selectedMarkerIndices)
        else {
            return
        }
        publishAfterEffectsSync(selectedMarkerIndices: selectedMarkerIndices)
    }

    func publishAfterEffectsSync(selectedMarkerIndices: Set<Int>) {
        let audioFileURL = writeAfterEffectsPreviewAudioIfNeeded()

        afterEffectsSync.publish(
            markers: analyzer.beatTimestamps,
            selectedMarkerIndices: selectedMarkerIndices,
            audioDuration: analyzer.duration,
            sourceName: analyzer.audioURL?.lastPathComponent ?? "Pulsar Audio",
            audioFileURL: audioFileURL
        )
    }

    private func writeAfterEffectsPreviewAudioIfNeeded() -> URL? {
        guard afterEffectsSync.settings.addPreviewAudioToComp,
              !analyzer.samples.isEmpty,
              analyzer.sampleRate > 0
        else {
            return nil
        }

        do {
            try FileManager.default.createDirectory(
                at: afterEffectsSync.previewAudioFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try writeAfterEffectsPreviewWAV(
                samples: analyzer.samples,
                sampleRate: analyzer.sampleRate,
                to: afterEffectsSync.previewAudioFileURL
            )
            return afterEffectsSync.previewAudioFileURL
        } catch {
            afterEffectsSync.reportAudioExportFailure(error)
            return nil
        }
    }

    private func writeAfterEffectsPreviewWAV(
        samples: [Float],
        sampleRate: Double,
        to destinationURL: URL
    ) throws {
        let bytesPerSample = 2
        let dataByteCount = samples.count * bytesPerSample
        guard dataByteCount <= UInt32.max - 44 else {
            throw ExportError.audioFileTooLarge
        }

        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let fileHandle = try FileHandle(forWritingTo: destinationURL)
        defer {
            try? fileHandle.close()
        }

        var header = Data()
        appendASCII("RIFF", to: &header)
        appendUInt32LE(UInt32(36 + dataByteCount), to: &header)
        appendASCII("WAVE", to: &header)
        appendASCII("fmt ", to: &header)
        appendUInt32LE(16, to: &header)
        appendUInt16LE(1, to: &header)
        appendUInt16LE(1, to: &header)
        appendUInt32LE(UInt32(sampleRate.rounded()), to: &header)
        appendUInt32LE(UInt32(sampleRate.rounded()) * UInt32(bytesPerSample), to: &header)
        appendUInt16LE(UInt16(bytesPerSample), to: &header)
        appendUInt16LE(16, to: &header)
        appendASCII("data", to: &header)
        appendUInt32LE(UInt32(dataByteCount), to: &header)
        try fileHandle.write(contentsOf: header)

        let chunkSize = 16_384
        var chunk = Data()
        chunk.reserveCapacity(chunkSize * bytesPerSample)

        for startIndex in stride(from: 0, to: samples.count, by: chunkSize) {
            chunk.removeAll(keepingCapacity: true)
            let endIndex = min(startIndex + chunkSize, samples.count)

            for sample in samples[startIndex..<endIndex] {
                let clamped = min(max(sample, -1), 1)
                appendInt16LE(Int16(clamped * Float(Int16.max)), to: &chunk)
            }

            try fileHandle.write(contentsOf: chunk)
        }
    }

    private func appendASCII(_ string: String, to data: inout Data) {
        data.append(contentsOf: string.utf8)
    }

    private func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        var littleEndianValue = value.littleEndian
        withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var littleEndianValue = value.littleEndian
        withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
    }

    private func appendInt16LE(_ value: Int16, to data: inout Data) {
        var littleEndianValue = value.littleEndian
        withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
    }

    func revealAfterEffectsSyncFile() {
        let fileURL = afterEffectsSync.syncFileURL

        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(fileURL.deletingLastPathComponent())
        }
    }

    func revealInstalledAfterEffectsPluginFolder() {
        let installedURL = afterEffectsSync.installedPluginFolderURL

        if FileManager.default.fileExists(atPath: installedURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([installedURL])
        } else {
            NSWorkspace.shared.open(installedURL.deletingLastPathComponent())
        }
    }

    func refreshAnalysisInput(
        inputMode: AnalysisInputMode,
        selectedStemURLs: Set<URL>,
        clearMarkerSelection: () -> Void
    ) {
        playback.stop()
        clearMarkerSelection()

        switch inputMode {
        case .source:
            if let inputFile = runner.inputFile {
                analyzer.loadAudioFile(inputFile)
            }
        case .stems:
            let orderedStemURLs = runner.stemFiles.filter { selectedStemURLs.contains($0) }
            guard !orderedStemURLs.isEmpty else { return }
            analyzer.loadAudioFiles(orderedStemURLs, displayName: stemMixName(for: orderedStemURLs))
        }
    }

    func exportCurrentStemMix(
        inputMode: AnalysisInputMode,
        selectedStemURLs: Set<URL>
    ) {
        guard inputMode == .stems, !analyzer.samples.isEmpty, analyzer.sampleRate > 0 else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(stemMixName(for: orderedSelectedStemURLs(selectedStemURLs))) Mix.wav"

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        do {
            try writeWAV(samples: analyzer.samples, sampleRate: analyzer.sampleRate, to: destinationURL)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Export failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    private func orderedSelectedStemURLs(_ selectedStemURLs: Set<URL>) -> [URL] {
        runner.stemFiles.filter { selectedStemURLs.contains($0) }
    }

    private func writeWAV(samples: [Float], sampleRate: Double, to destinationURL: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ), let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            throw ExportError.unableToCreateBuffer
        }

        buffer.frameLength = AVAudioFrameCount(samples.count)

        if let destination = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let sourceBaseAddress = source.baseAddress {
                    destination.update(from: sourceBaseAddress, count: samples.count)
                }
            }
        }

        let audioFile = try AVAudioFile(forWriting: destinationURL, settings: format.settings)
        try audioFile.write(from: buffer)
    }

    func finishMarkerDrag(
        delta: Double,
        selectedMarkerIndices: Set<Int>,
        clearPendingDelta: () -> Void
    ) {
        clearPendingDelta()
        guard abs(delta) > 0.000_1 else { return }
        analyzer.moveMarkers(at: selectedMarkerIndices, by: delta)
    }

    func deleteMarkerNear(
        _ timestamp: Double,
        clearSelection: () -> Void
    ) {
        let tolerance = max(0.025, analyzer.duration / 500)
        analyzer.deleteMarker(near: timestamp, tolerance: tolerance)
        clearSelection()
    }

    func deleteMarkers(
        _ indices: Set<Int>,
        clearSelection: () -> Void
    ) {
        guard !indices.isEmpty else { return }
        analyzer.deleteMarkers(at: indices)
        clearSelection()
    }

    func handlePlaybackMarkerGlow(
        currentTime: Double,
        previousPlaybackTime: inout Double,
        previewBeatGlowEnabled: Bool,
        inputMode: AnalysisInputMode,
        selectedStemURLs: Set<URL>,
        triggerBeatGlow: (Double) -> Void,
        triggerStemGlow: (URL, Double) -> Void
    ) {
        if currentTime < previousPlaybackTime || !playback.isPlaying {
            previousPlaybackTime = currentTime
            return
        }

        if let marker = analyzer.beatTimestamps.first(where: {
            $0 > previousPlaybackTime && $0 <= currentTime
        }) {
            let glowDuration = beatGlowDuration(from: marker)
            if previewBeatGlowEnabled {
                triggerBeatGlow(glowDuration)
            }
        }

        if inputMode == .stems {
            let orderedSelectedStemURLs = runner.stemFiles.filter { selectedStemURLs.contains($0) }

            for stemURL in orderedSelectedStemURLs {
                guard let stemMarker = analyzer.beatTimestampsBySourceURL[stemURL]?.first(where: { timestamp in
                    timestamp > previousPlaybackTime
                    && timestamp <= currentTime
                    && hasEditableMarker(near: timestamp)
                }) else {
                    continue
                }

                triggerStemGlow(stemURL, beatGlowDuration(from: stemMarker))
            }
        }

        previousPlaybackTime = currentTime
    }

    func beatGlowDuration(from marker: Double) -> Double {
        let nextMarker = analyzer.beatTimestamps.first { $0 > marker + 0.000_1 }
        let duration = nextMarker.map { $0 - marker } ?? 2.0
        return min(max(duration, 0.05), 2.0)
    }

    private func hasEditableMarker(near timestamp: Double) -> Bool {
        let tolerance = max(0.025, analyzer.duration / 500)
        return analyzer.beatTimestamps.contains { abs($0 - timestamp) <= tolerance }
    }

    func stemMixName(for urls: [URL]) -> String {
        urls.map { $0.deletingPathExtension().lastPathComponent.capitalized }.joined(separator: " + ")
    }

    func iconName(for url: URL) -> String {
        switch url.deletingPathExtension().lastPathComponent.lowercased() {
        case "drums":
            "circle.grid.cross"
        case "bass":
            "speaker.wave.2"
        case "vocals":
            "music.mic"
        default:
            "waveform"
        }
    }

    func timecode(_ time: Double) -> String {
        guard time.isFinite else { return "00:00.00" }

        let minutes = Int(time / 60)
        let seconds = Int(time.truncatingRemainder(dividingBy: 60))
        return String(format: "%02d:%02d", minutes, seconds)
    }

    func markerLabelColorName(_ index: Int) -> String {
        switch index {
        case 0: "None"
        case 1: "Red"
        case 2: "Yellow"
        case 3: "Aqua"
        case 4: "Pink"
        case 5: "Lavender"
        case 6: "Peach"
        case 7: "Sea Foam"
        case 8: "Blue"
        case 9: "Green"
        case 10: "Purple"
        case 11: "Orange"
        case 12: "Brown"
        case 13: "Fuchsia"
        case 14: "Cyan"
        case 15: "Sandstone"
        case 16: "Dark Green"
        default: "Label \(index)"
        }
    }
}

final class WeakBox<T: AnyObject> {
    weak var value: T?
    init(_ value: T) { self.value = value }
}
