import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    nonisolated static func detectTransients(
        in samples: [Float],
        sampleRate: Double,
        threshold: Float,
        minimumSpacing: Double
    ) -> [Double] {
        detectBeatGrid(
            in: samples,
            sampleRate: sampleRate,
            threshold: threshold,
            minimumSpacing: minimumSpacing,
            sourceIndex: 0,
            duration: sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        ).timestamps
    }

    nonisolated static func detectBeatGrid(
        in samples: [Float],
        sampleRate: Double,
        threshold: Float,
        minimumSpacing: Double,
        sourceIndex: Int,
        duration: Double
    ) -> BeatDetectionResult {
        guard !samples.isEmpty, sampleRate > 0 else {
            return BeatDetectionResult(
                candidates: [],
                estimatedBeatInterval: nil,
                usedBeatGrid: false,
                confidence: 0
            )
        }

        let envelope = makeOnsetEnvelope(from: samples, sampleRate: sampleRate)
        guard envelope.values.count >= 8, envelope.frameRate > 0 else {
            return BeatDetectionResult(
                candidates: [],
                estimatedBeatInterval: nil,
                usedBeatGrid: false,
                confidence: 0
            )
        }

        let prefersSustainedBassSuppression = isSustainedLowFrequencyMaterial(samples, sampleRate: sampleRate)
        let tempo = estimateTempo(
            from: envelope.values,
            frameRate: envelope.frameRate,
            allowDoubleTempoCorrection: !prefersSustainedBassSuppression
        )
        let attackCandidates = makeAttackCandidates(
            from: envelope,
            tempo: tempo,
            threshold: threshold,
            minimumSpacing: minimumSpacing,
            sourceIndex: sourceIndex,
            duration: duration,
            prefersSustainedBassSuppression: prefersSustainedBassSuppression
        )
        let gridCandidates = tempo.map {
            makeBeatGridCandidates(
                from: envelope,
                tempo: $0,
                threshold: threshold,
                minimumSpacing: minimumSpacing,
                sourceIndex: sourceIndex,
                duration: duration
            )
        } ?? []
        let resolvedCandidates = reconcileBeatCandidates(
            attackCandidates: attackCandidates,
            gridCandidates: gridCandidates,
            tempo: tempo,
            duration: duration,
            prefersSustainedBassSuppression: prefersSustainedBassSuppression,
            firstSustainedAttackTimestamp: prefersSustainedBassSuppression
                ? firstSignificantEnergyOnset(in: samples, sampleRate: sampleRate)
                : nil
        )

        guard !resolvedCandidates.isEmpty else {
            let fallback = fallbackTransientCandidates(
                from: envelope,
                threshold: threshold,
                minimumSpacing: minimumSpacing,
                sourceIndex: sourceIndex,
                duration: duration
            )
            return BeatDetectionResult(
                candidates: fallback,
                estimatedBeatInterval: nil,
                usedBeatGrid: false,
                confidence: fallback.map(\.confidence).max() ?? 0
            )
        }

        return BeatDetectionResult(
            candidates: resolvedCandidates,
            estimatedBeatInterval: tempo.map { 60.0 / $0.bpm },
            usedBeatGrid: tempo != nil && resolvedCandidates.count >= 3,
            confidence: max(resolvedCandidates.map(\.confidence).max() ?? 0, tempo.map { min(1, $0.confidence / 5) } ?? 0)
        )
    }
    nonisolated static func mixLoadedSourcesForAnalysis(_ sources: [LoadedAudio]) -> LoadedAudio {
        guard let firstSource = sources.first else {
            return LoadedAudio(samples: [], sampleRate: 44_100)
        }
        guard sources.count > 1 else { return firstSource }

        let sampleRate = firstSource.sampleRate
        let maxSampleCount = sources.map(\.samples.count).max() ?? 0
        guard maxSampleCount > 0 else {
            return LoadedAudio(samples: [], sampleRate: sampleRate)
        }

        var mixed = [Float](repeating: 0, count: maxSampleCount)
        for source in sources {
            let count = min(source.samples.count, mixed.count)
            guard count > 0 else { continue }
            vDSP_vadd(mixed, 1, source.samples, 1, &mixed, 1, vDSP_Length(count))
        }

        return LoadedAudio(samples: mixed, sampleRate: sampleRate)
    }

    nonisolated static func reinforceBeatGrid(
        _ mixedResult: BeatDetectionResult,
        with sourceResults: [BeatDetectionResult],
        duration: Double,
        minimumSpacing: Double
    ) -> BeatDetectionResult {
        let mixedCandidates = mixedResult.candidates
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }
        guard !mixedCandidates.isEmpty else {
            return mergeBeatDetectionResults(
                sourceResults,
                duration: duration,
                minimumSpacing: minimumSpacing
            )
        }

        let interval = mixedResult.estimatedBeatInterval
            ?? median(sourceResults.compactMap(\.estimatedBeatInterval))
        let supportTolerance = interval.map {
            clamp($0 * 0.16, lower: 0.045, upper: 0.110)
        } ?? 0.075
        let promotedCandidates = mixedCandidates.map { mixedCandidate in
            let supportingConfidence = sourceResults
                .flatMap(\.candidates)
                .filter { abs($0.timestamp - mixedCandidate.timestamp) <= supportTolerance }
                .map(\.confidence)
                .max() ?? 0

            return BeatCandidate(
                timestamp: mixedCandidate.timestamp,
                confidence: min(1, max(mixedCandidate.confidence, supportingConfidence * 0.92)),
                sourceIndex: mixedCandidate.sourceIndex
            )
        }

        let effectiveMinimumSpacing = interval.map {
            min(max(0, minimumSpacing), $0 * 0.45)
        } ?? minimumSpacing

        return BeatDetectionResult(
            candidates: enforceMinimumSpacing(
                promotedCandidates,
                minimumSpacing: effectiveMinimumSpacing,
                duration: duration
            ),
            estimatedBeatInterval: interval,
            usedBeatGrid: mixedResult.usedBeatGrid,
            confidence: max(mixedResult.confidence, sourceResults.map(\.confidence).max() ?? 0)
        )
    }

    nonisolated static func alignSourceResults(
        _ sourceResults: [BeatDetectionResult],
        to mixedResult: BeatDetectionResult,
        duration: Double
    ) -> [BeatDetectionResult] {
        let mixedCandidates = mixedResult.candidates
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp <= duration }
            .sorted { $0.timestamp < $1.timestamp }
        guard !mixedCandidates.isEmpty else { return sourceResults }

        let supportTolerance = mixedResult.estimatedBeatInterval.map {
            clamp($0 * 0.18, lower: 0.050, upper: 0.130)
        } ?? 0.080

        return sourceResults.map { result in
            let alignedCandidates = mixedCandidates.compactMap { mixedCandidate -> BeatCandidate? in
                let nearbyCandidates = result.candidates.filter {
                    abs($0.timestamp - mixedCandidate.timestamp) <= supportTolerance
                }
                guard let strongest = nearbyCandidates.max(by: { $0.confidence < $1.confidence }) else {
                    return nil
                }

                return BeatCandidate(
                    timestamp: mixedCandidate.timestamp,
                    confidence: strongest.confidence,
                    sourceIndex: strongest.sourceIndex
                )
            }

            return BeatDetectionResult(
                candidates: alignedCandidates,
                estimatedBeatInterval: mixedResult.estimatedBeatInterval ?? result.estimatedBeatInterval,
                usedBeatGrid: mixedResult.usedBeatGrid && alignedCandidates.count >= 3,
                confidence: alignedCandidates.map(\.confidence).max() ?? 0
            )
        }
    }

    nonisolated static func scaleCandidateConfidence(
        in result: BeatDetectionResult,
        by scale: Float
    ) -> BeatDetectionResult {
        BeatDetectionResult(
            candidates: result.candidates.map {
                BeatCandidate(
                    timestamp: $0.timestamp,
                    confidence: $0.confidence * scale,
                    sourceIndex: $0.sourceIndex
                )
            },
            estimatedBeatInterval: result.estimatedBeatInterval,
            usedBeatGrid: result.usedBeatGrid,
            confidence: result.confidence * scale
        )
    }

    nonisolated static func relativeSourceLoudnessWeights(for sources: [LoadedAudio]) -> [Float] {
        guard sources.count > 1 else { return [Float](repeating: 1, count: sources.count) }

        let scores = sources.map { sourceLoudnessScore($0.samples) }
        let maxScore = scores.max() ?? 0
        guard maxScore > 0 else { return [Float](repeating: 1, count: sources.count) }

        return scores.map { min(1, max(0, $0 / maxScore)) }
    }

    nonisolated static func sourceLoudnessScore(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }

        var rms: Float = 0
        var peak: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
        return (rms * 0.35) + (peak * 0.65)
    }

    nonisolated static func isSustainedLowFrequencyMaterial(_ samples: [Float], sampleRate: Double) -> Bool {
        guard samples.count > 8, sampleRate > 0 else { return false }

        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
        guard peak > 0 else { return false }

        let activeThreshold = peak * 0.04
        var activeCount = 0
        var zeroCrossings = 0
        var previousSign: Int?

        for sample in samples {
            guard abs(sample) >= activeThreshold else { continue }

            activeCount += 1
            let sign = sample >= 0 ? 1 : -1
            if let previousSign, previousSign != sign {
                zeroCrossings += 1
            }
            previousSign = sign
        }

        guard activeCount > 0 else { return false }

        let activeRatio = Double(activeCount) / Double(samples.count)
        let zeroCrossingRate = Double(zeroCrossings) / max(0.001, Double(samples.count) / sampleRate)
        return activeRatio >= 0.38 && zeroCrossingRate <= 190
    }

    nonisolated static func firstSignificantEnergyOnset(in samples: [Float], sampleRate: Double) -> Double? {
        guard samples.count > 8, sampleRate > 0 else { return nil }

        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
        guard peak > 0 else { return nil }

        let windowSize = max(32, Int(sampleRate * 0.006))
        let hopSize = max(8, windowSize / 4)
        let activeThreshold = peak * 0.055
        let sustainedThreshold = peak * 0.035

        var index = 0
        while index + windowSize <= samples.count {
            var localPeak: Float = 0
            samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                vDSP_maxmgv(base.advanced(by: index), 1, &localPeak, vDSP_Length(windowSize))
            }

            if localPeak >= activeThreshold {
                let confirmationEnd = min(samples.count, index + windowSize * 3)
                var confirmationPeak: Float = 0
                samples.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress else { return }
                    vDSP_maxmgv(
                        base.advanced(by: index),
                        1,
                        &confirmationPeak,
                        vDSP_Length(max(1, confirmationEnd - index))
                    )
                }

                if confirmationPeak >= sustainedThreshold {
                    return Double(index) / sampleRate
                }
            }

            index += hopSize
        }

        return nil
    }

    nonisolated static func makeAttackCandidates(
        from envelope: OnsetEnvelope,
        tempo: TempoEstimate?,
        threshold: Float,
        minimumSpacing: Double,
        sourceIndex: Int,
        duration: Double,
        prefersSustainedBassSuppression: Bool = false
    ) -> [BeatCandidate] {
        let values = envelope.values
        guard values.count > 2, envelope.frameRate > 0 else { return [] }

        let localPeakIndices = attackPeakIndices(in: values)
        guard !localPeakIndices.isEmpty else { return [] }

        let peakValues = localPeakIndices.map { values[$0] }
        let robustPeak = percentile(peakValues, percentile: 0.72) ?? (peakValues.max() ?? 0)
        let baseCutoff = max(0.18, min(0.62, threshold * 0.145))
        let cutoff = max(baseCutoff, robustPeak * 0.32)
        let relaxedCutoff = cutoff * 0.72
        let neighborhoodRadius = max(2, Int(envelope.frameRate * 0.075))
        let preAttackRadius = max(2, Int(envelope.frameRate * 0.10))
        let gridSnapRadius = tempo.map { max(1, min(Int(envelope.frameRate * 0.035), Int($0.intervalFrames * 0.10))) } ?? 0
        let phaseFrame = tempo.map { bestPhaseFrame(values: values, intervalFrames: $0.intervalFrames) }

        var candidates: [BeatCandidate] = []
        candidates.reserveCapacity(localPeakIndices.count)

        for index in localPeakIndices {
            let value = values[index]
            let absoluteSupport = envelope.absoluteValues.indices.contains(index) ? envelope.absoluteValues[index] : value
            let energySupport = envelope.energyValues.indices.contains(index) ? envelope.energyValues[index] : 0
            let energyRise = localRise(values: envelope.energyValues, index: index, radius: preAttackRadius)
            let onsetRise = localRise(values: values, index: index, radius: preAttackRadius)
            let prominence = localProminence(values: values, index: index, radius: neighborhoodRadius)
            let gridBonus = gridSupportBonus(
                frameIndex: index,
                phaseFrame: phaseFrame,
                tempo: tempo,
                snapRadius: gridSnapRadius
            )

            let isGridAligned = gridBonus > 0
            let hasStrongOnset = value >= cutoff
                && prominence >= 0.020
                && absoluteSupport >= 0.075
                && (energyRise >= 0.045 || absoluteSupport >= 0.18 || isGridAligned)
            let hasSmoothBassAttack = value >= relaxedCutoff && energyRise >= 0.13 && onsetRise >= 0.08 && energySupport >= 0.10
            guard hasStrongOnset || hasSmoothBassAttack else { continue }

            if tempo != nil,
               !isGridAligned,
               !((absoluteSupport >= 0.32 && energySupport >= 0.16) || energyRise >= 0.24) {
                continue
            }

            let confidence = min(
                1,
                (value * 0.56)
                + (absoluteSupport * 0.20)
                + (energyRise * 0.16)
                + (prominence * 0.22)
                + gridBonus
            )
            let timestamp = min(max(envelope.timestamp(forFrame: Double(index)), 0), duration)

            candidates.append(BeatCandidate(
                timestamp: timestamp,
                confidence: confidence,
                sourceIndex: sourceIndex
            ))
        }

        let interval = tempo.map { 60.0 / $0.bpm }
        var effectiveMinimumSpacing = interval.map {
            min(max(0.075, minimumSpacing), $0 * 0.42)
        } ?? max(0.075, minimumSpacing)
        var clusterTolerance = interval.map {
            clamp($0 * 0.18, lower: 0.075, upper: 0.160)
        } ?? max(0.080, effectiveMinimumSpacing * 0.90)

        if prefersSustainedBassSuppression {
            let bassSpacing = interval.map { min(0.36, $0 * 0.48) } ?? 0.26
            let bassClusterTolerance = interval.map { min(0.42, $0 * 0.68) } ?? 0.34
            effectiveMinimumSpacing = max(effectiveMinimumSpacing, bassSpacing)
            clusterTolerance = max(clusterTolerance, bassClusterTolerance)
        }

        let clustered = clusterAttackCandidates(
            candidates,
            tolerance: clusterTolerance,
            duration: duration
        )
        let echoPruned = pruneDecayEchoes(
            clustered,
            envelope: envelope,
            tempo: tempo,
            duration: duration,
            prefersSustainedBassSuppression: prefersSustainedBassSuppression
        )

        return enforceMinimumSpacing(
            echoPruned,
            minimumSpacing: effectiveMinimumSpacing,
            duration: duration
        )
    }
}

