import XCTest
@testable import Pulsar

final class AudioAnalyzerBeatDetectionTests: XCTestCase {
    private let sampleRate = 44_100.0

    func testBeatGridDetectionAcrossCommonTempos() {
        for bpm in [90.0, 128.0, 174.0] {
            let fixture = makeKickTrack(bpm: bpm, duration: 6.5, leadIn: 0.25)
            let result = AudioAnalyzer.detectBeatGrid(
                in: fixture.samples,
                sampleRate: sampleRate,
                threshold: 1.45,
                minimumSpacing: 0.10,
                sourceIndex: 0,
                duration: fixture.duration
            )

            XCTAssertTrue(result.usedBeatGrid, "Expected beat-grid mode for \(bpm) BPM")
            XCTAssertEqual(result.estimatedBeatInterval ?? 0, 60.0 / bpm, accuracy: 0.035)
            assertMarkers(result.timestamps, contain: fixture.expectedBeats, tolerance: 0.02)
        }
    }

    func testBeatGridFillsWeakInteriorBeats() {
        let fixture = makeKickTrack(
            bpm: 128,
            duration: 6.0,
            leadIn: 0.25,
            weakEveryOtherBeat: true
        )
        let result = AudioAnalyzer.detectBeatGrid(
            in: fixture.samples,
            sampleRate: sampleRate,
            threshold: 1.45,
            minimumSpacing: 0.10,
            sourceIndex: 0,
            duration: fixture.duration
        )

        XCTAssertTrue(result.usedBeatGrid)
        assertMarkers(result.timestamps, contain: fixture.expectedBeats, tolerance: 0.02)
    }

    func testTinyOffbeatArtifactsAreNotPromotedToBeats() {
        var fixture = makeKickTrack(bpm: 120, duration: 6.0, leadIn: 0.25)
        let offbeats = fixture.expectedBeats.map { $0 + 0.25 }.filter { $0 < fixture.duration - 0.1 }

        for offbeat in offbeats {
            addTinyClick(to: &fixture.samples, at: offbeat, amplitude: 0.045)
        }

        let result = AudioAnalyzer.detectBeatGrid(
            in: fixture.samples,
            sampleRate: sampleRate,
            threshold: 1.45,
            minimumSpacing: 0.10,
            sourceIndex: 0,
            duration: fixture.duration
        )

        assertMarkers(result.timestamps, contain: fixture.expectedBeats, tolerance: 0.02)

        for offbeat in offbeats {
            let nearestDistance = result.timestamps.map { abs($0 - offbeat) }.min() ?? .greatestFiniteMagnitude
            XCTAssertGreaterThan(nearestDistance, 0.055, "Tiny offbeat click was promoted near \(offbeat)")
        }
    }

    func testSustainedBassHitDoesNotCreateDecayEchoes() {
        let fixture = makeBassTrack(bpm: 120, duration: 5.0, leadIn: 0.25)
        let result = AudioAnalyzer.detectBeatGrid(
            in: fixture.samples,
            sampleRate: sampleRate,
            threshold: 1.45,
            minimumSpacing: 0.08,
            sourceIndex: 0,
            duration: fixture.duration
        )

        assertMarkers(result.timestamps, contain: fixture.expectedBeats, tolerance: 0.025)
        XCTAssertLessThanOrEqual(result.timestamps.count, fixture.expectedBeats.count + 1)

        for expectedBeat in fixture.expectedBeats {
            let nearby = result.timestamps.filter { abs($0 - expectedBeat) <= 0.24 }
            XCTAssertLessThanOrEqual(nearby.count, 1, "Detected decay echoes around \(expectedBeat): \(nearby)")
        }
    }

    func testSmoothBassAttacksWithoutClickAreDetected() {
        let fixture = makeBassTrack(
            bpm: 96,
            duration: 6.0,
            leadIn: 0.32,
            clickAmount: 0
        )
        let result = AudioAnalyzer.detectBeatGrid(
            in: fixture.samples,
            sampleRate: sampleRate,
            threshold: 1.45,
            minimumSpacing: 0.08,
            sourceIndex: 0,
            duration: fixture.duration
        )

        assertMarkers(result.timestamps, contain: fixture.expectedBeats, tolerance: 0.035)
        XCTAssertLessThanOrEqual(result.timestamps.count, fixture.expectedBeats.count + 1)
    }

    func testStemMergeDeduplicatesCloseBeats() {
        let first = AudioAnalyzer.BeatDetectionResult(
            candidates: [
                .init(timestamp: 0.50, confidence: 0.90, sourceIndex: 0),
                .init(timestamp: 1.00, confidence: 0.88, sourceIndex: 0)
            ],
            estimatedBeatInterval: 0.50,
            usedBeatGrid: true,
            confidence: 0.9
        )
        let second = AudioAnalyzer.BeatDetectionResult(
            candidates: [
                .init(timestamp: 0.532, confidence: 0.87, sourceIndex: 1),
                .init(timestamp: 1.038, confidence: 0.91, sourceIndex: 1)
            ],
            estimatedBeatInterval: 0.50,
            usedBeatGrid: true,
            confidence: 0.9
        )

        let merged = AudioAnalyzer.mergeBeatDetectionResults(
            [first, second],
            duration: 2,
            minimumSpacing: 0.04
        )

        XCTAssertEqual(merged.timestamps.count, 2)
        XCTAssertEqual(merged.timestamps[0], 0.516, accuracy: 0.001)
        XCTAssertEqual(merged.timestamps[1], 1.019, accuracy: 0.001)
    }

    func testStemMergeKeepsSeparatedHits() {
        let first = AudioAnalyzer.BeatDetectionResult(
            candidates: [.init(timestamp: 0.50, confidence: 0.90, sourceIndex: 0)],
            estimatedBeatInterval: 0.50,
            usedBeatGrid: true,
            confidence: 0.9
        )
        let second = AudioAnalyzer.BeatDetectionResult(
            candidates: [.init(timestamp: 0.552, confidence: 0.87, sourceIndex: 1)],
            estimatedBeatInterval: 0.50,
            usedBeatGrid: true,
            confidence: 0.9
        )

        let merged = AudioAnalyzer.mergeBeatDetectionResults(
            [first, second],
            duration: 1,
            minimumSpacing: 0.01
        )

        XCTAssertEqual(merged.timestamps.count, 2)
    }

    func testPreviewMixSumsStemsWithoutReducingLevel() throws {
        let first = AudioAnalyzer.LoadedAudio(samples: [1.0, 0.5, -0.5], sampleRate: sampleRate)
        let second = AudioAnalyzer.LoadedAudio(samples: [-1.0, 0.5, 0.5], sampleRate: sampleRate)
        let third = AudioAnalyzer.LoadedAudio(samples: [0.5, -0.5, 1.0], sampleRate: sampleRate)

        let preview = try AudioAnalyzer.makePreviewAudio(from: [first, second, third])

        XCTAssertEqual(preview.samples.count, 3)
        XCTAssertEqual(preview.samples[0], 0.5, accuracy: 0.000_01)
        XCTAssertEqual(preview.samples[1], 0.5, accuracy: 0.000_01)
        XCTAssertEqual(preview.samples[2], 1.0, accuracy: 0.000_01)
    }

    func testStemMixUsesAudibleMixGridInsteadOfUnionedStemGrids() {
        let drums = makeKickTrack(bpm: 120, duration: 4.5, leadIn: 0.25)
        var offbeatStem = [Float](repeating: 0, count: drums.samples.count)

        let offbeats = drums.expectedBeats
            .map { $0 + 0.25 }
            .filter { $0 < drums.duration - 0.1 }

        for offbeat in offbeats {
            addTinyClick(to: &offbeatStem, at: offbeat, amplitude: 0.16)
        }

        let result = AudioAnalyzer.analyzeLoadedSources(
            [
                .init(samples: drums.samples, sampleRate: sampleRate),
                .init(samples: offbeatStem, sampleRate: sampleRate)
            ],
            threshold: 1.45,
            minimumSpacing: 0.05,
            duration: drums.duration
        )

        XCTAssertTrue(result.usedBeatGrid)
        assertMarkers(result.timestamps, contain: drums.expectedBeats, tolerance: 0.02)
        XCTAssertLessThanOrEqual(result.timestamps.count, drums.expectedBeats.count + 1)

        for offbeat in offbeats {
            let nearestDistance = result.timestamps.map { abs($0 - offbeat) }.min() ?? .greatestFiniteMagnitude
            XCTAssertGreaterThan(nearestDistance, 0.09, "Offbeat stem transient leaked into mix grid near \(offbeat)")
        }
    }

    func testWeakArtifactStemDoesNotPolluteMergedMarkers() {
        let drums = makeKickTrack(bpm: 120, duration: 5.0, leadIn: 0.25)
        var artifactStem = [Float](repeating: 0, count: drums.samples.count)

        for time in stride(from: 0.38, to: drums.duration - 0.1, by: 0.25) {
            addTinyClick(to: &artifactStem, at: time, amplitude: 0.035)
        }

        let result = AudioAnalyzer.analyzeLoadedSources(
            [
                .init(samples: drums.samples, sampleRate: sampleRate),
                .init(samples: artifactStem, sampleRate: sampleRate)
            ],
            threshold: 1.45,
            minimumSpacing: 0.05,
            duration: drums.duration
        )

        assertMarkers(result.timestamps, contain: drums.expectedBeats, tolerance: 0.02)
        XCTAssertLessThanOrEqual(result.timestamps.count, drums.expectedBeats.count + 1)
    }

    func testDetailedAnalysisExposesPerStemBeatTimes() {
        let first = makeKickTrack(bpm: 120, duration: 4.0, leadIn: 0.25)
        let second = makeKickTrack(bpm: 120, duration: 4.0, leadIn: 0.25, weakEveryOtherBeat: true)
        let analysis = AudioAnalyzer.analyzeLoadedSourcesDetailed(
            [
                .init(samples: first.samples, sampleRate: sampleRate),
                .init(samples: second.samples, sampleRate: sampleRate)
            ],
            threshold: 1.45,
            minimumSpacing: 0.05,
            duration: first.duration
        )

        XCTAssertEqual(analysis.sourceResults.count, 2)
        assertMarkers(analysis.sourceResults[0].timestamps, contain: first.expectedBeats, tolerance: 0.02)
        assertMarkers(analysis.sourceResults[1].timestamps, contain: second.expectedBeats, tolerance: 0.02)
        XCTAssertEqual(analysis.sourceResults[0].timestamps, analysis.mergedResult.timestamps)
    }

    private func makeKickTrack(
        bpm: Double,
        duration: Double,
        leadIn: Double,
        weakEveryOtherBeat: Bool = false
    ) -> (samples: [Float], expectedBeats: [Double], duration: Double) {
        var samples = [Float](repeating: 0, count: Int(duration * sampleRate))
        let interval = 60.0 / bpm
        var expectedBeats: [Double] = []
        var beatTime = leadIn
        var beatIndex = 0

        while beatTime < duration - 0.15 {
            let amplitude: Float = weakEveryOtherBeat && beatIndex % 2 == 1 ? 0.22 : 1.0
            addKick(to: &samples, at: beatTime, amplitude: amplitude)
            expectedBeats.append(beatTime)
            beatTime += interval
            beatIndex += 1
        }

        return (samples, expectedBeats, duration)
    }

    private func addKick(to samples: inout [Float], at time: Double, amplitude: Float) {
        let start = Int(time * sampleRate)
        let length = min(Int(sampleRate * 0.055), samples.count - start)
        guard start >= 0, length > 0 else { return }

        for offset in 0..<length {
            let sampleIndex = start + offset
            let t = Double(offset) / sampleRate
            let envelope = exp(-t / 0.012)
            let body = sin(2.0 * Double.pi * 58.0 * t) * envelope
            let click = offset < 16 ? (1.0 - Double(offset) / 16.0) : 0.0
            samples[sampleIndex] += Float(body + click * 0.75) * amplitude
        }
    }

    private func makeBassTrack(
        bpm: Double,
        duration: Double,
        leadIn: Double,
        clickAmount: Double = 0.18
    ) -> (samples: [Float], expectedBeats: [Double], duration: Double) {
        var samples = [Float](repeating: 0, count: Int(duration * sampleRate))
        let interval = 60.0 / bpm
        var expectedBeats: [Double] = []
        var beatTime = leadIn

        while beatTime < duration - 0.35 {
            addSustainedBass(to: &samples, at: beatTime, amplitude: 1.0, clickAmount: clickAmount)
            expectedBeats.append(beatTime)
            beatTime += interval
        }

        return (samples, expectedBeats, duration)
    }

    private func addSustainedBass(
        to samples: inout [Float],
        at time: Double,
        amplitude: Float,
        clickAmount: Double
    ) {
        let start = Int(time * sampleRate)
        let length = min(Int(sampleRate * 0.36), samples.count - start)
        guard start >= 0, length > 0 else { return }

        for offset in 0..<length {
            let sampleIndex = start + offset
            let t = Double(offset) / sampleRate
            let attack = min(1.0, t / 0.014)
            let decay = exp(-t / 0.22)
            let body = sin(2.0 * Double.pi * 52.0 * t)
            let harmonic = sin(2.0 * Double.pi * 104.0 * t) * 0.28
            let internalResonance = 1.0
                + 0.22 * exp(-pow((t - 0.11) / 0.024, 2.0))
                + 0.16 * exp(-pow((t - 0.20) / 0.030, 2.0))
            let click = offset < 14 ? (1.0 - Double(offset) / 14.0) * clickAmount : 0.0
            samples[sampleIndex] += Float(((body + harmonic) * attack * decay * internalResonance) + click) * amplitude
        }
    }

    private func addTinyClick(to samples: inout [Float], at time: Double, amplitude: Float) {
        let start = Int(time * sampleRate)
        let length = min(24, samples.count - start)
        guard start >= 0, length > 0 else { return }

        for offset in 0..<length {
            let sampleIndex = start + offset
            let envelope = 1.0 - (Double(offset) / Double(length))
            samples[sampleIndex] += Float(envelope) * amplitude
        }
    }

    private func assertMarkers(
        _ markers: [Double],
        contain expectedBeats: [Double],
        tolerance: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for expectedBeat in expectedBeats {
            let nearestDistance = markers
                .map { abs($0 - expectedBeat) }
                .min() ?? .greatestFiniteMagnitude
            XCTAssertLessThanOrEqual(
                nearestDistance,
                tolerance,
                "Missing marker near \(expectedBeat); nearest distance was \(nearestDistance); markers: \(markers)",
                file: file,
                line: line
            )
        }
    }
}
