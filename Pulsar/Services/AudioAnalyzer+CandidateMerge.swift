import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    nonisolated static func mergeBeatDetectionResults(
        _ results: [BeatDetectionResult],
        duration: Double,
        minimumSpacing: Double
    ) -> BeatDetectionResult {
        let candidates = results
            .flatMap { result -> [BeatCandidate] in
                let confidenceFloor: Float = result.usedBeatGrid ? 0.155 : 0.20
                return result.candidates.filter { $0.confidence >= confidenceFloor }
            }
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }

        guard !candidates.isEmpty else {
            return BeatDetectionResult(
                candidates: [],
                estimatedBeatInterval: nil,
                usedBeatGrid: false,
                confidence: 0
            )
        }

        let interval = median(results.compactMap(\.estimatedBeatInterval))
        let duplicateTolerance = interval.map { clamp($0 * 0.08, lower: 0.025, upper: 0.045) } ?? 0.035
        var merged: [BeatCandidate] = []
        var cluster: [BeatCandidate] = []

        func resolvedCluster(_ cluster: [BeatCandidate]) -> BeatCandidate? {
            guard !cluster.isEmpty else { return nil }
            guard cluster.count > 1 else { return cluster[0] }

            let byConfidence = cluster.sorted { $0.confidence > $1.confidence }
            let strongest = byConfidence[0]
            let runnerUp = byConfidence.dropFirst().first
            let nearTie = runnerUp.map {
                strongest.confidence - $0.confidence <= max(0.05, strongest.confidence * 0.08)
            } ?? false

            if nearTie {
                return BeatCandidate(
                    timestamp: median(cluster.map(\.timestamp)) ?? strongest.timestamp,
                    confidence: strongest.confidence,
                    sourceIndex: strongest.sourceIndex
                )
            }

            return strongest
        }

        for candidate in candidates {
            if let last = cluster.last, candidate.timestamp - last.timestamp > duplicateTolerance {
                if let resolved = resolvedCluster(cluster) {
                    merged.append(resolved)
                }
                cluster = [candidate]
            } else {
                cluster.append(candidate)
            }
        }

        if let resolved = resolvedCluster(cluster) {
            merged.append(resolved)
        }

        let effectiveMinimumSpacing = interval.map {
            min(max(0, minimumSpacing), $0 * 0.45)
        } ?? minimumSpacing

        return BeatDetectionResult(
            candidates: enforceMinimumSpacing(
                merged,
                minimumSpacing: effectiveMinimumSpacing,
                duration: duration
            ),
            estimatedBeatInterval: interval,
            usedBeatGrid: results.contains { $0.usedBeatGrid },
            confidence: results.map(\.confidence).max() ?? 0
        )
    }

    nonisolated static func reconcileBeatCandidates(
        attackCandidates: [BeatCandidate],
        gridCandidates: [BeatCandidate],
        tempo: TempoEstimate?,
        duration: Double,
        prefersSustainedBassSuppression: Bool,
        firstSustainedAttackTimestamp: Double? = nil
    ) -> [BeatCandidate] {
        guard let tempo,
              gridCandidates.count >= 3
        else {
            return attackCandidates
        }

        let beatInterval = 60.0 / tempo.bpm
        let gridTolerance = clamp(beatInterval * 0.18, lower: 0.055, upper: 0.125)

        if prefersSustainedBassSuppression {
            let firstAttackTimestamp = firstSustainedAttackTimestamp
                ?? attackCandidates.first?.timestamp
                ?? gridCandidates[0].timestamp
            let lastSupportedTimestamp = max(
                attackCandidates.last?.timestamp ?? firstAttackTimestamp,
                gridCandidates.last?.timestamp ?? firstAttackTimestamp
            )
            var phaseTimestamp = firstAttackTimestamp
            while phaseTimestamp - beatInterval >= 0 {
                phaseTimestamp -= beatInterval
            }

            var resolved: [BeatCandidate] = []
            var gridTimestamp = phaseTimestamp
            while gridTimestamp <= min(duration, lastSupportedTimestamp + beatInterval * 0.35) {
                if gridTimestamp >= 0 {
                    let nearestConfidence = (attackCandidates + gridCandidates)
                        .filter { abs($0.timestamp - gridTimestamp) <= gridTolerance }
                        .map(\.confidence)
                        .max() ?? 0.45
                    resolved.append(BeatCandidate(
                        timestamp: gridTimestamp,
                        confidence: min(1, max(0.50, nearestConfidence + 0.08)),
                        sourceIndex: gridCandidates[0].sourceIndex
                    ))
                }
                gridTimestamp += beatInterval
            }

            return enforceMinimumSpacing(
                resolved.sorted { $0.timestamp < $1.timestamp },
                minimumSpacing: min(0.45 * beatInterval, 0.24),
                duration: duration
            )
        }

        let promotedGridCandidates = gridCandidates.map {
            BeatCandidate(
                timestamp: $0.timestamp,
                confidence: min(1, $0.confidence + 0.10),
                sourceIndex: $0.sourceIndex
            )
        }
        let clustered = clusterAttackCandidates(
            attackCandidates + promotedGridCandidates,
            tolerance: clamp(beatInterval * 0.11, lower: 0.035, upper: 0.080),
            duration: duration
        )

        return enforceMinimumSpacing(
            clustered,
            minimumSpacing: min(0.42 * beatInterval, 0.24),
            duration: duration
        )
    }

    nonisolated static func fallbackTransientCandidates(
        from envelope: OnsetEnvelope,
        threshold: Float,
        minimumSpacing: Double,
        sourceIndex: Int,
        duration: Double
    ) -> [BeatCandidate] {
        let values = envelope.values
        guard values.count > 2 else { return [] }

        let cutoff = max(0.20, min(0.7, threshold * 0.16))
        var candidates: [BeatCandidate] = []

        for index in 1..<(values.count - 1) {
            let value = values[index]
            let localProminence = value - max(values[index - 1], values[index + 1])
            guard value >= cutoff,
                  localProminence >= 0.018,
                  value >= values[index - 1],
                  value > values[index + 1]
            else { continue }

            let timestamp = min(max(envelope.timestamp(forFrame: Double(index)), 0), duration)
            candidates.append(BeatCandidate(
                timestamp: timestamp,
                confidence: value,
                sourceIndex: sourceIndex
            ))
        }

        return enforceMinimumSpacing(
            candidates,
            minimumSpacing: minimumSpacing,
            duration: duration
        )
    }

    nonisolated static func attackPeakIndices(in values: [Float]) -> [Int] {
        guard values.count > 2 else { return [] }

        var indices: [Int] = []
        indices.reserveCapacity(values.count / 4)

        for index in 1..<(values.count - 1) {
            let value = values[index]
            guard value >= values[index - 1],
                  value > values[index + 1]
            else { continue }

            indices.append(index)
        }

        return indices
    }

    nonisolated static func localRise(values: [Float], index: Int, radius: Int) -> Float {
        guard values.indices.contains(index) else { return 0 }

        let start = max(0, index - max(1, radius))
        guard start < index else { return values[index] }

        var floor = values[start]
        for candidateIndex in start..<index where values[candidateIndex] < floor {
            floor = values[candidateIndex]
        }

        return max(0, values[index] - floor)
    }

    nonisolated static func localProminence(values: [Float], index: Int, radius: Int) -> Float {
        guard values.indices.contains(index) else { return 0 }

        let radius = max(1, radius)
        let leftStart = max(0, index - radius)
        let rightEnd = min(values.count - 1, index + radius)
        var leftFloor = values[index]
        var rightFloor = values[index]

        if leftStart < index {
            for candidateIndex in leftStart..<index where values[candidateIndex] < leftFloor {
                leftFloor = values[candidateIndex]
            }
        }

        if index < rightEnd {
            for candidateIndex in (index + 1)...rightEnd where values[candidateIndex] < rightFloor {
                rightFloor = values[candidateIndex]
            }
        }

        return max(0, values[index] - max(leftFloor, rightFloor))
    }

    nonisolated static func gridSupportBonus(
        frameIndex: Int,
        phaseFrame: Double?,
        tempo: TempoEstimate?,
        snapRadius: Int
    ) -> Float {
        guard let phaseFrame,
              let tempo,
              tempo.intervalFrames > 1,
              snapRadius > 0
        else {
            return 0
        }

        let relativeFrame = (Double(frameIndex) - phaseFrame) / tempo.intervalFrames
        let nearestGridIndex = round(relativeFrame)
        let nearestGridFrame = phaseFrame + (nearestGridIndex * tempo.intervalFrames)
        let distance = abs(Double(frameIndex) - nearestGridFrame)
        guard distance <= Double(snapRadius) else { return 0 }

        return Float(1.0 - (distance / max(1, Double(snapRadius)))) * min(0.08, tempo.confidence * 0.012)
    }

    nonisolated static func clusterAttackCandidates(
        _ candidates: [BeatCandidate],
        tolerance: Double,
        duration: Double
    ) -> [BeatCandidate] {
        let sortedCandidates = candidates
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }
        guard !sortedCandidates.isEmpty else { return [] }

        var clusters: [[BeatCandidate]] = []
        var cluster: [BeatCandidate] = []

        for candidate in sortedCandidates {
            if let last = cluster.last, candidate.timestamp - last.timestamp > tolerance {
                clusters.append(cluster)
                cluster = [candidate]
            } else {
                cluster.append(candidate)
            }
        }

        if !cluster.isEmpty {
            clusters.append(cluster)
        }

        return clusters.compactMap { cluster in
            guard let strongest = cluster.max(by: { $0.confidence < $1.confidence }) else { return nil }
            return cluster.first { $0.confidence >= strongest.confidence * 0.72 } ?? strongest
        }
    }

    nonisolated static func pruneDecayEchoes(
        _ candidates: [BeatCandidate],
        envelope: OnsetEnvelope,
        tempo: TempoEstimate?,
        duration: Double,
        prefersSustainedBassSuppression: Bool = false
    ) -> [BeatCandidate] {
        let sortedCandidates = candidates
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }
        guard !sortedCandidates.isEmpty, envelope.frameRate > 0 else { return sortedCandidates }

        let beatInterval = tempo.map { 60.0 / $0.bpm }
        var echoWindow = beatInterval.map {
            clamp($0 * 0.46, lower: 0.15, upper: 0.24)
        } ?? 0.22
        if prefersSustainedBassSuppression {
            echoWindow = max(echoWindow, beatInterval.map { min(0.50, $0 * 0.82) } ?? 0.42)
        }
        var accepted: [BeatCandidate] = []
        accepted.reserveCapacity(sortedCandidates.count)

        for candidate in sortedCandidates {
            guard let previous = accepted.last else {
                accepted.append(candidate)
                continue
            }

            let gap = candidate.timestamp - previous.timestamp
            guard gap < echoWindow else {
                accepted.append(candidate)
                continue
            }

            let previousFrame = frameIndex(for: previous.timestamp, envelope: envelope)
            let candidateFrame = frameIndex(for: candidate.timestamp, envelope: envelope)
            let valleyEnergy = localMinimum(values: envelope.energyValues, start: previousFrame, end: candidateFrame)
            let previousEnergy = envelope.energyValues.indices.contains(previousFrame) ? envelope.energyValues[previousFrame] : 0
            let candidateEnergy = envelope.energyValues.indices.contains(candidateFrame) ? envelope.energyValues[candidateFrame] : 0
            let referenceEnergy = max(0.000_1, max(previousEnergy, candidateEnergy))
            let valleyStayedHigh = valleyEnergy > referenceEnergy * 0.38
            let candidateClearlyStronger = candidate.confidence > previous.confidence * 1.24

            if valleyStayedHigh {
                if candidateClearlyStronger && gap < echoWindow * 0.35 {
                    accepted[accepted.count - 1] = candidate
                }
                continue
            }

            if candidateClearlyStronger && gap < echoWindow * 0.50 {
                accepted[accepted.count - 1] = candidate
            } else {
                accepted.append(candidate)
            }
        }

        return accepted
    }

    nonisolated static func frameIndex(for timestamp: Double, envelope: OnsetEnvelope) -> Int {
        guard envelope.hopSize > 0, envelope.sampleRate > 0 else { return 0 }

        let frame = Int(round(timestamp * envelope.sampleRate / Double(envelope.hopSize)))
        return min(max(frame, 0), max(0, envelope.values.count - 1))
    }

    nonisolated static func localMinimum(values: [Float], start: Int, end: Int) -> Float {
        guard !values.isEmpty else { return 0 }

        let lowerBound = min(max(0, start), values.count - 1)
        let upperBound = min(max(0, end), values.count - 1)
        guard lowerBound <= upperBound else { return values[lowerBound] }

        var minimum = values[lowerBound]
        for index in lowerBound...upperBound where values[index] < minimum {
            minimum = values[index]
        }

        return minimum
    }

    nonisolated static func enforceMinimumSpacing(
        _ candidates: [BeatCandidate],
        minimumSpacing: Double,
        duration: Double
    ) -> [BeatCandidate] {
        let sortedCandidates = candidates
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }

        guard minimumSpacing > 0 else { return sortedCandidates }

        var accepted: [BeatCandidate] = []
        accepted.reserveCapacity(sortedCandidates.count)

        for candidate in sortedCandidates {
            if let last = accepted.last,
               candidate.timestamp - last.timestamp < minimumSpacing {
                if candidate.confidence > last.confidence {
                    accepted[accepted.count - 1] = candidate
                }
            } else {
                accepted.append(candidate)
            }
        }

        return accepted
    }

    nonisolated static func bestPhaseFrame(values: [Float], intervalFrames: Double) -> Double {
        let phaseCount = max(1, min(values.count, Int(round(intervalFrames))))
        var bestPhase = 0
        var bestScore = -Double.greatestFiniteMagnitude
        let radius = 2

        for phase in 0..<phaseCount {
            var frame = Double(phase)
            var score = 0.0
            var beatCount = 0

            while frame < Double(values.count) {
                let center = min(max(Int(round(frame)), 0), values.count - 1)
                score += Double(localPeak(values: values, center: center, radius: radius).value)
                beatCount += 1
                frame += intervalFrames
            }

            if beatCount > 0 {
                score /= sqrt(Double(beatCount))
            }

            if score > bestScore {
                bestScore = score
                bestPhase = phase
            }
        }

        return Double(bestPhase)
    }

    nonisolated static func autocorrelationScore(_ values: [Float], lag: Int) -> Float {
        guard lag > 1, lag < values.count else { return 0 }

        func score(forLag lag: Int) -> Float {
            guard lag > 1, lag < values.count else { return 0 }

            var score: Float = 0
            for index in lag..<values.count {
                score += values[index] * values[index - lag]
            }

            return score / Float(values.count - lag)
        }

        var total = score(forLag: lag)
        total += score(forLag: lag * 2) * 0.35
        if lag > 4 {
            total += score(forLag: lag / 2) * 0.18
        }

        return total
    }

    nonisolated static func adaptiveNormalize(_ values: [Float], radius: Int) -> [Float] {
        guard !values.isEmpty else { return [] }

        let stats = localAdaptiveStats(for: values, radius: max(1, radius))
        var normalized = [Float](repeating: 0, count: values.count)

        for index in values.indices {
            let deviation = max(stats.standardDeviation[index], 0.000_01)
            normalized[index] = max(0, (values[index] - stats.mean[index]) / deviation)
        }

        var peak: Float = 0
        vDSP_maxv(normalized, 1, &peak, vDSP_Length(normalized.count))
        guard peak > 0 else { return normalized }

        var scale = 1.0 / peak
        vDSP_vsmul(normalized, 1, &scale, &normalized, 1, vDSP_Length(normalized.count))
        return normalized
    }

    nonisolated static func normalizeByPeak(_ values: [Float]) -> [Float] {
        guard !values.isEmpty else { return [] }

        var peak: Float = 0
        vDSP_maxv(values, 1, &peak, vDSP_Length(values.count))
        guard peak > 0 else { return [Float](repeating: 0, count: values.count) }

        var normalized = values
        var scale = 1.0 / peak
        vDSP_vsmul(normalized, 1, &scale, &normalized, 1, vDSP_Length(normalized.count))
        return normalized
    }

    nonisolated static func weightedOnsetScores(
        adaptive: [Float],
        absolute: [Float],
        energy: [Float]
    ) -> [Float] {
        let count = min(adaptive.count, absolute.count, energy.count)
        guard count > 0 else { return [] }

        var scores = [Float](repeating: 0, count: count)

        for index in 0..<count {
            let absoluteSupport = sqrt(max(absolute[index], energy[index] * 0.72))
            let adaptiveContribution = adaptive[index] * (0.18 + 0.82 * absoluteSupport)
            let absoluteContribution = absolute[index] * 0.26
            let energyContribution = energy[index] * 0.08
            scores[index] = min(1, adaptiveContribution + absoluteContribution + energyContribution)
        }

        return scores
    }

    nonisolated static func localAdaptiveStats(
        for values: [Float],
        radius: Int
    ) -> (mean: [Float], standardDeviation: [Float]) {
        guard !values.isEmpty else { return ([], []) }

        var prefix = [Double](repeating: 0, count: values.count + 1)
        var squaredPrefix = [Double](repeating: 0, count: values.count + 1)

        for index in values.indices {
            let value = Double(values[index])
            prefix[index + 1] = prefix[index] + value
            squaredPrefix[index + 1] = squaredPrefix[index] + value * value
        }

        var localMean = [Float](repeating: 0, count: values.count)
        var localStandardDeviation = [Float](repeating: 0, count: values.count)

        for index in values.indices {
            let start = max(0, index - radius)
            let end = min(values.count, index + radius + 1)
            let count = Double(end - start)
            let sum = prefix[end] - prefix[start]
            let squaredSum = squaredPrefix[end] - squaredPrefix[start]
            let mean = sum / count
            let variance = max(0, squaredSum / count - mean * mean)

            localMean[index] = Float(mean)
            localStandardDeviation[index] = Float(sqrt(variance))
        }

        return (localMean, localStandardDeviation)
    }

    nonisolated static func localAdaptiveStats(
        for values: [Float],
        sampleRate: Double,
        hopSize: Int
    ) -> (mean: [Float], standardDeviation: [Float]) {
        let windowDuration = 0.15
        let radius = max(4, Int((windowDuration * sampleRate) / Double(hopSize * 2)))
        return localAdaptiveStats(for: values, radius: radius)
    }

    nonisolated static func localPeak(values: [Float], center: Int, radius: Int) -> (index: Int, value: Float) {
        guard !values.isEmpty else { return (0, 0) }

        let start = max(0, center - radius)
        let end = min(values.count - 1, center + radius)
        var bestIndex = center
        var bestValue = values[center]

        if start <= end {
            for index in start...end where values[index] > bestValue {
                bestIndex = index
                bestValue = values[index]
            }
        }

        return (bestIndex, bestValue)
    }

    nonisolated static func hannWindow(count: Int) -> [Float] {
        guard count > 1 else { return [Float](repeating: 1, count: max(0, count)) }

        let denominator = Float(count - 1)
        return (0..<count).map { index in
            0.5 - 0.5 * cos((2.0 * Float.pi * Float(index)) / denominator)
        }
    }

    nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }

        let sortedValues = values.sorted()
        let middle = sortedValues.count / 2

        if sortedValues.count.isMultiple(of: 2) {
            return (sortedValues[middle - 1] + sortedValues[middle]) * 0.5
        }

        return sortedValues[middle]
    }

    nonisolated static func percentile(_ values: [Float], percentile: Double) -> Float? {
        guard !values.isEmpty else { return nil }

        let sortedValues = values.sorted()
        let clampedPercentile = min(max(percentile, 0), 1)
        let position = clampedPercentile * Double(sortedValues.count - 1)
        let lowerIndex = Int(floor(position))
        let upperIndex = Int(ceil(position))
        guard lowerIndex != upperIndex else { return sortedValues[lowerIndex] }

        let blend = Float(position - Double(lowerIndex))
        return sortedValues[lowerIndex] + ((sortedValues[upperIndex] - sortedValues[lowerIndex]) * blend)
    }

    nonisolated static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}

