import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    struct LoadedAudio: Sendable {
        let samples: [Float]
        let sampleRate: Double

        nonisolated var duration: Double {
            guard sampleRate > 0 else { return 0 }
            return Double(samples.count) / sampleRate
        }
    }

    struct BeatCandidate: Sendable {
        let timestamp: Double
        let confidence: Float
        let sourceIndex: Int
    }

    struct BeatDetectionResult: Sendable {
        let candidates: [BeatCandidate]
        let estimatedBeatInterval: Double?
        let usedBeatGrid: Bool
        let confidence: Float

        nonisolated var timestamps: [Double] {
            candidates.map(\.timestamp).sorted()
        }
    }

    struct BeatSourceAnalysis: Sendable {
        let mergedResult: BeatDetectionResult
        let sourceResults: [BeatDetectionResult]
    }

    struct OnsetEnvelope: Sendable {
        let values: [Float]
        let adaptiveValues: [Float]
        let absoluteValues: [Float]
        let energyValues: [Float]
        let sampleRate: Double
        let hopSize: Int

        nonisolated var frameRate: Double {
            guard hopSize > 0 else { return 0 }
            return sampleRate / Double(hopSize)
        }

        nonisolated func timestamp(forFrame frame: Double) -> Double {
            guard sampleRate > 0 else { return 0 }
            return max(0, frame * Double(hopSize) / sampleRate)
        }
    }

    struct TempoEstimate: Sendable {
        let bpm: Double
        let intervalFrames: Double
        let confidence: Float
    }

    enum AnalyzerError: LocalizedError {
        case unsupportedFormat
        case fileTooLarge
        case emptyFile
        case mismatchedSampleRates

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat:
                "The audio format could not be decoded as 32-bit floating-point PCM."
            case .fileTooLarge:
                "The audio file is too large to load into a single PCM buffer."
            case .emptyFile:
                "The audio file contains no readable samples."
            case .mismatchedSampleRates:
                "Selected files use different sample rates and cannot be mixed safely."
            }
        }
    }
}

