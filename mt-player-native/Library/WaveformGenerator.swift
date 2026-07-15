import AVFoundation
import Foundation

nonisolated struct WaveformAnalysis: Sendable {
    let duration: TimeInterval
    let peaks: WaveformPeaks
}

enum WaveformGenerator {
    nonisolated static let visualMixVersion = 1

    nonisolated static func audioDuration(at url: URL) throws -> TimeInterval {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.processingFormat.sampleRate
    }

    nonisolated static func analyzeAudioFile(at url: URL, targetPeakCount: Int = 1_200) throws -> WaveformAnalysis {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let duration = Double(file.length) / format.sampleRate
        let totalFrames = max(0, Int(file.length))

        guard totalFrames > 0 else {
            return WaveformAnalysis(duration: duration, peaks: WaveformPeaks(samplesPerPeak: 1, peaks: []))
        }

        let peakCount = min(targetPeakCount, totalFrames)
        let framesPerPeak = max(1, totalFrames / peakCount)
        let probeFramesPerPeak = min(max(512, framesPerPeak / 6), min(framesPerPeak, 4_096))

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(probeFramesPerPeak)) else {
            return WaveformAnalysis(duration: duration, peaks: WaveformPeaks(samplesPerPeak: framesPerPeak, peaks: []))
        }

        var peaks: [Float] = []
        peaks.reserveCapacity(peakCount)

        for peakIndex in 0..<peakCount {
            try Task.checkCancellation()

            let startFrame = min(totalFrames - 1, peakIndex * framesPerPeak)
            file.framePosition = AVAudioFramePosition(startFrame)
            let framesToRead = min(probeFramesPerPeak, totalFrames - startFrame)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(framesToRead))
            peaks.append(maxPeak(in: buffer, channelCount: Int(format.channelCount)))
        }

        return WaveformAnalysis(duration: duration, peaks: WaveformPeaks(samplesPerPeak: framesPerPeak, peaks: peaks))
    }

    nonisolated static func mixWaveforms(_ waveforms: [WaveformPeaks]) -> WaveformPeaks {
        guard let first = waveforms.first else {
            return WaveformPeaks(samplesPerPeak: 1, peaks: [], visualMixVersion: visualMixVersion)
        }

        let peakCount = waveforms.map(\.peaks.count).max() ?? 0
        guard peakCount > 0 else {
            return WaveformPeaks(samplesPerPeak: first.samplesPerPeak, peaks: [], visualMixVersion: visualMixVersion)
        }

        let mixed = (0..<peakCount).map { index -> Float in
            let values = waveforms.compactMap { waveform -> Float? in
                guard waveform.peaks.indices.contains(index) else { return nil }
                return waveform.peaks[index]
            }
            guard !values.isEmpty else { return 0 }

            let sumOfSquares = values.reduce(Float(0)) { partialResult, peak in
                partialResult + (peak * peak)
            }
            let rms = Float(sqrt(Double(sumOfSquares / Float(values.count))))
            return min(max(rms * 0.82, 0), 1)
        }

        return WaveformPeaks(
            samplesPerPeak: first.samplesPerPeak,
            peaks: mixed,
            visualMixVersion: visualMixVersion
        )
    }

    nonisolated private static func maxPeak(in buffer: AVAudioPCMBuffer, channelCount: Int) -> Float {
        guard let channels = buffer.floatChannelData else { return 0 }
        let framesRead = Int(buffer.frameLength)
        guard framesRead > 0 else { return 0 }

        var peak: Float = 0
        for frame in 0..<framesRead {
            var framePeak: Float = 0
            for channel in 0..<channelCount {
                framePeak = max(framePeak, abs(channels[channel][frame]))
            }
            peak = max(peak, framePeak)
        }

        return min(max(peak, 0), 1)
    }
}
