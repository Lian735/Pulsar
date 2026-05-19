import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    nonisolated static func estimateTempo(
        from values: [Float],
        frameRate: Double,
        allowDoubleTempoCorrection: Bool = true
    ) -> TempoEstimate? {
        guard values.count > 24, frameRate > 0 else { return nil }

        let minBPM = 60.0
        let maxBPM = 210.0
        let minLag = max(2, Int(floor(frameRate * 60.0 / maxBPM)))
        let maxLag = min(values.count / 2, Int(ceil(frameRate * 60.0 / minBPM)))
        guard maxLag > minLag else { return nil }

        var scores: [(lag: Int, score: Float, rawScore: Float)] = []
        scores.reserveCapacity(maxLag - minLag + 1)

        for lag in minLag...maxLag {
            let rawScore = autocorrelationScore(values, lag: lag)
            let bpm = 60.0 * frameRate / Double(lag)
            let prior: Float

            if (85.0...180.0).contains(bpm) {
                prior = 1.15
            } else if (70.0...200.0).contains(bpm) {
                prior = 1.0
            } else {
                prior = 0.88
            }

            scores.append((lag: lag, score: rawScore * prior, rawScore: rawScore))
        }

        guard var best = scores.max(by: { $0.score < $1.score }) else { return nil }

        var bpm = 60.0 * frameRate / Double(best.lag)
        if allowDoubleTempoCorrection && bpm < 105.0 {
            let doubleTempoLag = max(minLag, best.lag / 2)
            if let doubleTempoScore = scores
                .filter({ abs($0.lag - doubleTempoLag) <= 2 })
                .max(by: { $0.rawScore < $1.rawScore }),
               doubleTempoScore.rawScore >= best.rawScore * 0.25 {
                best = doubleTempoScore
                bpm = 60.0 * frameRate / Double(best.lag)
            }
        }

        let meanScore = scores.reduce(Float(0)) { $0 + $1.score } / Float(scores.count)
        let confidence = best.score / max(meanScore, 0.000_001)

        guard best.rawScore > 0.000_5, confidence >= 1.25 else { return nil }

        let refinedIntervalFrames = refinedTempoLag(around: best.lag, in: scores)
        bpm = 60.0 * frameRate / refinedIntervalFrames

        return TempoEstimate(
            bpm: bpm,
            intervalFrames: refinedIntervalFrames,
            confidence: confidence
        )
    }

    nonisolated static func makeBeatGridCandidates(
        from envelope: OnsetEnvelope,
        tempo: TempoEstimate,
        threshold: Float,
        minimumSpacing: Double,
        sourceIndex: Int,
        duration: Double
    ) -> [BeatCandidate] {
        let values = envelope.values
        guard !values.isEmpty, tempo.intervalFrames >= 2 else { return [] }

        let phaseFrame = bestPhaseFrame(
            values: values,
            intervalFrames: tempo.intervalFrames
        )
        let snapRadius = max(1, min(Int(envelope.frameRate * 0.055), Int(tempo.intervalFrames * 0.12)))
        let strongSupportThreshold = max(0.22, min(0.62, threshold * 0.16))
        let fillSupportThreshold = max(0.16, strongSupportThreshold * 0.58)
        var grid: [(gridFrame: Double, supportFrame: Int, support: Float)] = []

        var frame = phaseFrame
        while frame < Double(values.count) {
            let nearestFrame = min(max(Int(round(frame)), 0), values.count - 1)
            let peak = localPeak(values: values, center: nearestFrame, radius: snapRadius)
            grid.append((gridFrame: frame, supportFrame: peak.index, support: peak.value))
            frame += tempo.intervalFrames
        }

        let strongIndices = grid.indices.filter { grid[$0].support >= strongSupportThreshold }
        guard let firstSupported = strongIndices.first,
              let lastSupported = strongIndices.last,
              strongIndices.count >= 3
        else {
            return []
        }

        var candidates: [BeatCandidate] = []
        candidates.reserveCapacity(lastSupported - firstSupported + 1)

        for gridIndex in firstSupported...lastSupported {
            let entry = grid[gridIndex]
            let hasStrongContext = strongIndices.contains { abs($0 - gridIndex) <= 2 }
            let isStrong = entry.support >= strongSupportThreshold
            let canFill = hasStrongContext
                && (entry.support >= fillSupportThreshold || tempo.confidence >= 1.45)
            guard isStrong || canFill else { continue }

            let roundedGridFrame = min(max(Int(round(entry.gridFrame)), 0), values.count - 1)
            let localGridValue = values[roundedGridFrame]
            let shouldSnap = entry.support >= fillSupportThreshold &&
                entry.support >= max(localGridValue * 1.05, fillSupportThreshold)
            let outputFrame = shouldSnap ? Double(entry.supportFrame) : entry.gridFrame
            let timestamp = min(max(envelope.timestamp(forFrame: outputFrame), 0), duration)
            let confidence = isStrong
                ? entry.support
                : min(max(entry.support * 0.82, fillSupportThreshold * 0.86), strongSupportThreshold - 0.001)

            candidates.append(BeatCandidate(
                timestamp: timestamp,
                confidence: confidence,
                sourceIndex: sourceIndex
            ))
        }

        let effectiveMinimumSpacing = min(max(0, minimumSpacing), (60.0 / tempo.bpm) * 0.45)
        return enforceMinimumSpacing(
            candidates,
            minimumSpacing: effectiveMinimumSpacing,
            duration: duration
        )
    }

    nonisolated static func refinedTempoLag(
        around lag: Int,
        in scores: [(lag: Int, score: Float, rawScore: Float)]
    ) -> Double {
        guard let centerIndex = scores.firstIndex(where: { $0.lag == lag }),
              centerIndex > scores.startIndex,
              centerIndex < scores.index(before: scores.endIndex)
        else {
            return Double(lag)
        }

        let previous = Double(scores[scores.index(before: centerIndex)].rawScore)
        let center = Double(scores[centerIndex].rawScore)
        let next = Double(scores[scores.index(after: centerIndex)].rawScore)
        let denominator = previous - (2.0 * center) + next
        guard abs(denominator) > 0.000_001 else { return Double(lag) }

        let offset = clamp(0.5 * (previous - next) / denominator, lower: -0.45, upper: 0.45)
        return Double(lag) + offset
    }

}

