import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    nonisolated static func describe(urls: [URL]) -> String {
        guard urls.count != 1 else { return urls[0].lastPathComponent }
        return "\(urls.count) selected files"
    }

    nonisolated static func statusMessage(
        markerCount: Int,
        sourceCount: Int,
        displayName: String,
        usedBeatGrid: Bool
    ) -> String {
        let detectionKind = usedBeatGrid ? "beat-grid" : "transient"

        if sourceCount > 1 {
            return "Detected \(markerCount) \(detectionKind) markers in the \(sourceCount)-stem mix."
        }

        return "Detected \(markerCount) \(detectionKind) markers in \(displayName)."
    }

    nonisolated static func sourceBeatMap(
        urls: [URL],
        sourceResults: [BeatDetectionResult]
    ) -> [URL: [Double]] {
        Dictionary(
            uniqueKeysWithValues: zip(urls, sourceResults).map { url, result in
                (url, result.timestamps)
            }
        )
    }

    nonisolated static func loadPCMBuffers(from urls: [URL]) throws -> [LoadedAudio] {
        let loadedFiles = try urls.map { try loadPCMBuffer(from: $0) }
        guard let firstFile = loadedFiles.first else { throw AnalyzerError.emptyFile }

        let sampleRate = firstFile.sampleRate
        guard loadedFiles.allSatisfy({ abs($0.sampleRate - sampleRate) < 0.5 }) else {
            throw AnalyzerError.mismatchedSampleRates
        }

        return loadedFiles
    }

    nonisolated static func loadAndMixPCMFiles(from urls: [URL]) throws -> LoadedAudio {
        try makePreviewAudio(from: loadPCMBuffers(from: urls))
    }

    nonisolated static func makePreviewAudio(from loadedFiles: [LoadedAudio]) throws -> LoadedAudio {
        guard let firstFile = loadedFiles.first else { throw AnalyzerError.emptyFile }
        guard loadedFiles.count > 1 else { return firstFile }

        let sampleRate = firstFile.sampleRate
        let maxSampleCount = loadedFiles.map(\.samples.count).max() ?? 0
        guard maxSampleCount > 0 else { throw AnalyzerError.emptyFile }

        var mixed = [Float](repeating: 0, count: maxSampleCount)

        for loadedFile in loadedFiles {
            let count = loadedFile.samples.count
            guard count > 0 else { continue }
            vDSP_vadd(mixed, 1, loadedFile.samples, 1, &mixed, 1, vDSP_Length(count))
        }

        return LoadedAudio(samples: mixed, sampleRate: sampleRate)
    }

    nonisolated static func loadPCMBuffer(from url: URL) throws -> LoadedAudio {
        let audioFile = try AVAudioFile(forReading: url)
        let frameLength = audioFile.length

        guard frameLength > 0 else { throw AnalyzerError.emptyFile }
        guard frameLength <= AVAudioFramePosition(AVAudioFrameCount.max) else {
            throw AnalyzerError.fileTooLarge
        }

        let format = audioFile.processingFormat
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameLength)
        ) else {
            throw AnalyzerError.unsupportedFormat
        }

        try audioFile.read(into: buffer)

        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0, let channelData = buffer.floatChannelData else {
            throw AnalyzerError.unsupportedFormat
        }

        let channelCount = Int(format.channelCount)
        guard channelCount > 0 else { throw AnalyzerError.unsupportedFormat }

        let monoSamples: [Float]

        if channelCount == 1 {
            monoSamples = Array(UnsafeBufferPointer(start: channelData[0], count: frameCount))
        } else {
            var mixed = [Float](repeating: 0, count: frameCount)
            let length = vDSP_Length(frameCount)

            vDSP_vadd(channelData[0], 1, channelData[1], 1, &mixed, 1, length)

            if channelCount > 2 {
                for channelIndex in 2..<channelCount {
                    vDSP_vadd(mixed, 1, channelData[channelIndex], 1, &mixed, 1, length)
                }
            }

            var scale = 1.0 / Float(channelCount)
            vDSP_vsmul(mixed, 1, &scale, &mixed, 1, length)
            monoSamples = mixed
        }

        return LoadedAudio(samples: monoSamples, sampleRate: format.sampleRate)
    }

    nonisolated static func makeWaveformPeaks(from samples: [Float], targetBinCount: Int) -> [Float] {
        guard !samples.isEmpty, targetBinCount > 0 else { return [] }

        let binCount = min(targetBinCount, samples.count)
        let samplesPerBin = max(1, samples.count / binCount)
        var peaks = [Float](repeating: 0, count: binCount)

        samples.withUnsafeBufferPointer { sampleBuffer in
            guard let baseAddress = sampleBuffer.baseAddress else { return }

            for binIndex in 0..<binCount {
                let start = binIndex * samplesPerBin
                let remaining = samples.count - start
                let length = min(samplesPerBin, remaining)

                guard length > 0 else { break }
                vDSP_maxmgv(baseAddress.advanced(by: start), 1, &peaks[binIndex], vDSP_Length(length))
            }
        }

        var peakMax: Float = 0
        vDSP_maxmgv(peaks, 1, &peakMax, vDSP_Length(peaks.count))

        guard peakMax > 0 else { return peaks }

        var scale = 1.0 / peakMax
        vDSP_vsmul(peaks, 1, &scale, &peaks, 1, vDSP_Length(peaks.count))
        return peaks
    }

    nonisolated static func analyzeLoadedSources(
        _ sources: [LoadedAudio],
        threshold: Float,
        minimumSpacing: Double,
        duration: Double
    ) -> BeatDetectionResult {
        analyzeLoadedSourcesDetailed(
            sources,
            threshold: threshold,
            minimumSpacing: minimumSpacing,
            duration: duration
        ).mergedResult
    }

    nonisolated static func analyzeLoadedSourcesDetailed(
        _ sources: [LoadedAudio],
        threshold: Float,
        minimumSpacing: Double,
        duration: Double
    ) -> BeatSourceAnalysis {
        guard !sources.isEmpty else {
            let emptyResult = BeatDetectionResult(
                candidates: [],
                estimatedBeatInterval: nil,
                usedBeatGrid: false,
                confidence: 0
            )
            return BeatSourceAnalysis(mergedResult: emptyResult, sourceResults: [])
        }

        guard sources.count > 1 else {
            let result = detectBeatGrid(
                in: sources[0].samples,
                sampleRate: sources[0].sampleRate,
                threshold: threshold,
                minimumSpacing: minimumSpacing,
                sourceIndex: 0,
                duration: duration
            )
            return BeatSourceAnalysis(mergedResult: result, sourceResults: [result])
        }

        let mixedSource = mixLoadedSourcesForAnalysis(sources)
        let mixedResult = detectBeatGrid(
            in: mixedSource.samples,
            sampleRate: mixedSource.sampleRate,
            threshold: threshold,
            minimumSpacing: minimumSpacing,
            sourceIndex: 0,
            duration: duration
        )

        let rawResults = sources.enumerated().map { sourceIndex, source in
            detectBeatGrid(
                in: source.samples,
                sampleRate: source.sampleRate,
                threshold: threshold,
                minimumSpacing: minimumSpacing,
                sourceIndex: sourceIndex,
                duration: min(duration, source.duration)
            )
        }
        let sourceWeights = relativeSourceLoudnessWeights(for: sources)
        let results = zip(rawResults, sourceWeights).map { result, weight in
            weight < 0.08 ? scaleCandidateConfidence(in: result, by: weight) : result
        }

        return BeatSourceAnalysis(
            mergedResult: reinforceBeatGrid(
                mixedResult,
                with: results,
                duration: duration,
                minimumSpacing: minimumSpacing
            ),
            sourceResults: alignSourceResults(
                results,
                to: mixedResult,
                duration: duration
            )
        )
    }
}

