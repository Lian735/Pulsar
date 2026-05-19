import AVFoundation
import Accelerate
import Foundation

extension AudioAnalyzer {

    nonisolated static func makeOnsetEnvelope(from samples: [Float], sampleRate: Double) -> OnsetEnvelope {
        let fftSize = 2_048
        let hopSize = max(128, Int(sampleRate * 0.01))
        let frameCount = max(1, Int(ceil(Double(samples.count) / Double(hopSize))) + 1)
        let binCount = fftSize / 2
        let log2n = vDSP_Length(log2(Double(fftSize)))

        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return makeRMSTransientEnvelope(from: samples, sampleRate: sampleRate, hopSize: hopSize)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let nyquist = sampleRate * 0.5
        let binFrequency = sampleRate / Double(fftSize)
        var bandForBin = [Int](repeating: -1, count: binCount)

        for bin in 1..<binCount {
            let frequency = Double(bin) * binFrequency

            switch frequency {
            case 20..<150:
                bandForBin[bin] = 0
            case 150..<800:
                bandForBin[bin] = 1
            case 800..<4_000:
                bandForBin[bin] = 2
            case 4_000...min(10_000, nyquist):
                bandForBin[bin] = 3
            default:
                break
            }
        }

        let bandWeights: [Float] = [1.45, 1.15, 0.9, 0.45]
        let window = hannWindow(count: fftSize)
        var frame = [Float](repeating: 0, count: fftSize)
        var real = [Float](repeating: 0, count: binCount)
        var imaginary = [Float](repeating: 0, count: binCount)
        var previousMagnitudes = [Float](repeating: 0, count: binCount)
        var previousRMS: Float = 0
        var rmsFrames = [Float](repeating: 0, count: frameCount)
        var rawOnsets = [Float](repeating: 0, count: frameCount)

        samples.withUnsafeBufferPointer { sampleBuffer in
            guard let sampleBase = sampleBuffer.baseAddress else { return }

            window.withUnsafeBufferPointer { windowBuffer in
                guard let windowBase = windowBuffer.baseAddress else { return }

                for frameIndex in 0..<frameCount {
                    frame.withUnsafeMutableBufferPointer { frameBuffer in
                        guard let frameBase = frameBuffer.baseAddress else { return }

                        for index in 0..<fftSize {
                            frameBase[index] = 0
                        }

                        let centerSample = frameIndex * hopSize
                        let startSample = centerSample - fftSize / 2
                        let sourceStart = max(0, startSample)
                        let windowStart = max(0, -startSample)
                        let validCount = min(fftSize - windowStart, samples.count - sourceStart)

                        if validCount > 0 {
                            vDSP_vmul(
                                sampleBase.advanced(by: sourceStart),
                                1,
                                windowBase.advanced(by: windowStart),
                                1,
                                frameBase.advanced(by: windowStart),
                                1,
                                vDSP_Length(validCount)
                            )
                        }
                    }

                    var rms: Float = 0
                    vDSP_rmsqv(frame, 1, &rms, vDSP_Length(fftSize))
                    rmsFrames[frameIndex] = rms

                    real.withUnsafeMutableBufferPointer { realBuffer in
                        imaginary.withUnsafeMutableBufferPointer { imaginaryBuffer in
                            guard let realBase = realBuffer.baseAddress,
                                  let imaginaryBase = imaginaryBuffer.baseAddress
                            else { return }

                            var splitComplex = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)

                            frame.withUnsafeBufferPointer { frameBuffer in
                                guard let frameBase = frameBuffer.baseAddress else { return }

                                frameBase.withMemoryRebound(to: DSPComplex.self, capacity: binCount) { complexBuffer in
                                    vDSP_ctoz(complexBuffer, 2, &splitComplex, 1, vDSP_Length(binCount))
                                }
                            }

                            vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))
                        }
                    }

                    var bandFlux = [Float](repeating: 0, count: bandWeights.count)

                    for bin in 1..<binCount {
                        let bandIndex = bandForBin[bin]
                        guard bandIndex >= 0 else { continue }

                        let magnitude = hypot(real[bin], imaginary[bin])
                        let compressedMagnitude = log1p(magnitude)
                        let positiveDifference = max(0, compressedMagnitude - previousMagnitudes[bin])
                        bandFlux[bandIndex] += positiveDifference
                        previousMagnitudes[bin] = compressedMagnitude
                    }

                    var spectralFlux: Float = 0
                    for bandIndex in bandFlux.indices {
                        spectralFlux += sqrt(bandFlux[bandIndex]) * bandWeights[bandIndex]
                    }

                    let rmsFlux = max(0, log1p(rms * 120) - log1p(previousRMS * 120))
                    rawOnsets[frameIndex] = spectralFlux + rmsFlux * 2.0
                    previousRMS = rms
                }
            }
        }

        let adaptive = adaptiveNormalize(rawOnsets, radius: max(8, Int((sampleRate / Double(hopSize)) * 1.2)))
        let absolute = normalizeByPeak(rawOnsets)
        let energy = normalizeByPeak(rmsFrames)

        return OnsetEnvelope(
            values: weightedOnsetScores(adaptive: adaptive, absolute: absolute, energy: energy),
            adaptiveValues: adaptive,
            absoluteValues: absolute,
            energyValues: energy,
            sampleRate: sampleRate,
            hopSize: hopSize
        )
    }

    nonisolated static func makeRMSTransientEnvelope(
        from samples: [Float],
        sampleRate: Double,
        hopSize: Int
    ) -> OnsetEnvelope {
        let frameSize = max(hopSize * 4, 512)
        let frameCount = max(1, Int(ceil(Double(samples.count) / Double(hopSize))) + 1)
        var energy = [Float](repeating: 0, count: frameCount)

        samples.withUnsafeBufferPointer { sampleBuffer in
            guard let base = sampleBuffer.baseAddress else { return }

            for frameIndex in 0..<frameCount {
                let centerSample = frameIndex * hopSize
                let startSample = max(0, centerSample - frameSize / 2)
                let count = min(frameSize, samples.count - startSample)
                guard count > 0 else { continue }
                vDSP_rmsqv(base.advanced(by: startSample), 1, &energy[frameIndex], vDSP_Length(count))
            }
        }

        var flux = [Float](repeating: 0, count: frameCount)
        for index in 1..<frameCount {
            flux[index] = max(0, log1p(energy[index] * 120) - log1p(energy[index - 1] * 120))
        }

        let adaptive = adaptiveNormalize(flux, radius: max(8, Int((sampleRate / Double(hopSize)) * 1.2)))
        let absolute = normalizeByPeak(flux)
        let normalizedEnergy = normalizeByPeak(energy)

        return OnsetEnvelope(
            values: weightedOnsetScores(adaptive: adaptive, absolute: absolute, energy: normalizedEnergy),
            adaptiveValues: adaptive,
            absoluteValues: absolute,
            energyValues: normalizedEnergy,
            sampleRate: sampleRate,
            hopSize: hopSize
        )
    }
}

