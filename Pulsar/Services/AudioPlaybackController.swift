import AVFoundation
import Combine
import Foundation

@MainActor
final class AudioPlaybackController: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var samples: [Float] = []
    private var sampleRate: Double = 44_100
    private var playbackStartDate: Date?
    private var playbackStartOffset: Double = 0
    private var timer: Timer?
    private var playbackGeneration = 0
    private var isEngineConfigured = false

    func load(samples: [Float], sampleRate: Double) {
        stop()
        self.samples = samples
        self.sampleRate = sampleRate
        duration = sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        currentTime = 0
        format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        )
        configureEngineIfNeeded()
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard !samples.isEmpty, duration > 0 else { return }

        configureEngineIfNeeded()

        do {
            if !engine.isRunning {
                try engine.start()
            }
        } catch {
            isPlaying = false
            return
        }

        if currentTime >= duration {
            currentTime = 0
        }

        scheduleFromCurrentTime()
        player.play()
        playbackStartOffset = currentTime
        playbackStartDate = Date()
        isPlaying = true
        startTimer()
    }

    func pause() {
        guard isPlaying else { return }
        updateCurrentTimeFromClock()
        playbackGeneration += 1
        player.stop()
        isPlaying = false
        stopTimer()
    }

    func stop() {
        player.stop()
        isPlaying = false
        currentTime = 0
        playbackStartDate = nil
        playbackStartOffset = 0
        playbackGeneration += 1
        stopTimer()
    }

    func seek(to time: Double) {
        currentTime = min(max(time, 0), duration)

        if isPlaying {
            playbackGeneration += 1
            player.stop()
            scheduleFromCurrentTime()
            player.play()
            playbackStartOffset = currentTime
            playbackStartDate = Date()
        }
    }

    private func configureEngineIfNeeded() {
        guard let format else { return }

        if !isEngineConfigured {
            engine.attach(player)
            isEngineConfigured = true
        }

        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    private func scheduleFromCurrentTime() {
        guard let format else { return }

        let startFrame = min(max(Int(currentTime * sampleRate), 0), samples.count)
        let remainingFrames = samples.count - startFrame

        guard remainingFrames > 0,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(remainingFrames)
              )
        else {
            isPlaying = false
            currentTime = duration
            return
        }

        buffer.frameLength = AVAudioFrameCount(remainingFrames)

        if let destination = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let sourceBaseAddress = source.baseAddress {
                    destination.update(from: sourceBaseAddress.advanced(by: startFrame), count: remainingFrames)
                }
            }
        }

        playbackGeneration += 1
        let generation = playbackGeneration

        player.scheduleBuffer(buffer) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.playbackGeneration == generation else { return }
                self.currentTime = self.duration
                self.isPlaying = false
                self.stopTimer()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateCurrentTimeFromClock()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func updateCurrentTimeFromClock() {
        guard isPlaying, let playbackStartDate else { return }

        let elapsed = Date().timeIntervalSince(playbackStartDate)
        currentTime = min(duration, playbackStartOffset + elapsed)

        if currentTime >= duration {
            playbackGeneration += 1
            player.stop()
            isPlaying = false
            stopTimer()
        }
    }
}
