import Foundation
import SwiftUI

struct DenseWaveformShape: Shape {
    let peaks: [Float]
    let duration: TimeInterval
    var windowStart: TimeInterval
    let windowDuration: TimeInterval
    let maxBars: Int

    var animatableData: TimeInterval {
        get { windowStart }
        set { windowStart = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let bars = visibleBars(in: rect)
        guard !bars.isEmpty else { return Path() }

        var path = Path()
        let centerY = rect.midY

        for bar in bars {
            let normalizedPeak = min(1, max(0.02, CGFloat(bar.peak)))
            let x = rect.minX + bar.x
            let halfHeight = max(1, normalizedPeak * rect.height * 0.47)
            path.addRect(CGRect(x: x, y: centerY - halfHeight, width: bar.width, height: halfHeight * 2))
        }

        return path
    }

    private func visibleBars(in rect: CGRect) -> [WaveformBar] {
        guard !peaks.isEmpty,
              duration > 0,
              windowDuration > 0,
              rect.width > 0,
              maxBars > 0 else { return [] }

        let peakCount = peaks.count
        let peakCountDouble = Double(peakCount)
        let windowStartPeak = peakCountDouble * windowStart / duration
        let windowEndPeak = peakCountDouble * (windowStart + windowDuration) / duration
        let visiblePeakCount = max(1, windowEndPeak - windowStartPeak)
        let peaksPerBar = max(1, Int(ceil(visiblePeakCount / Double(maxBars))))
        let firstBucket = max(0, ((Int(floor(windowStartPeak)) / peaksPerBar) - 1) * peaksPerBar)
        let lastVisibleIndex = min(peakCount - 1, Int(ceil(windowEndPeak)) + peaksPerBar)

        var bars: [WaveformBar] = []
        bars.reserveCapacity(min(maxBars + 4, peakCount))

        var index = firstBucket
        while index < peakCount, index <= lastVisibleIndex {
            let endIndex = min(peakCount, index + peaksPerBar)
            let peak = peaks[index..<endIndex].max() ?? 0
            let startTime = Double(index) / peakCountDouble * duration
            let endTime = Double(endIndex) / peakCountDouble * duration
            let x = CGFloat((startTime - windowStart) / windowDuration) * rect.width
            let width = min(2, max(1, CGFloat((endTime - startTime) / windowDuration) * rect.width * 0.48))

            if x + width >= -2, x <= rect.width + 2 {
                bars.append(WaveformBar(x: x, width: width, peak: peak))
            }

            index += peaksPerBar
        }

        return bars
    }
}

private struct WaveformBar {
    let x: CGFloat
    let width: CGFloat
    let peak: Float
}
