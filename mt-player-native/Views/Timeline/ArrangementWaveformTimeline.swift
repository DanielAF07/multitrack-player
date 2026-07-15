import Foundation
import AppKit
import SwiftUI

struct ArrangementWaveformTimeline: View {
    let peaks: [Float]
    let currentTime: TimeInterval
    let duration: TimeInterval
    let playbackState: LivePlaybackState
    let targetWindowDuration: TimeInterval
    let bpm: Int
    let sections: [SongSection]
    let store: LibraryStore
    let songID: UUID
    @Binding var editState: TimelineEditState
    let onSeek: (TimeInterval) -> Void
    let onCreateSelection: (BeatSelection) -> Void
    let onEditSection: (SongSection) -> Void

    @State private var dragState: SectionDragState? = nil
    @State private var isScrubbing: Bool = false
    @State private var scrubStartTime: TimeInterval = 0
    @State private var scrubPreview: TimeInterval? = nil
    @State private var lastSeekTime: TimeInterval? = nil
    @State private var manualWindowStart: TimeInterval? = nil
    @State private var autoFollowResumeTask: Task<Void, Never>? = nil
    @State private var snapPreviewClearTask: Task<Void, Never>? = nil
    private let playheadAnchor: Double = 0.2

    private enum SectionGestureMode {
        case move
        case resizeTrailing
    }

    private struct SectionDragState {
        let sectionID: UUID
        let originalSection: SongSection
        let pxPerBeat: CGFloat
        let mode: SectionGestureMode
        var deltaBeats: Int = 0
    }

    private let horizontalInset: CGFloat = 12
    private let waveformVerticalInset: CGFloat = 46
    private let beatsPerMeasure = 4
    private let minimumGridSpacing: CGFloat = 8
    private let resizeHitWidth: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(1, proxy.size.width - horizontalInset * 2)
            let waveformMaxBars = max(48, Int(contentWidth / 1.25))
            let sectionFrames = visibleSectionFrames(contentWidth: contentWidth, source: arrangementSections)
            let previewSectionFrames = visibleSectionFrames(contentWidth: contentWidth, source: previewArrangementSections)
            let timeTicks = visibleTimeTicks(contentWidth: contentWidth, totalWidth: proxy.size.width)
            let beatLines = visibleBeatLines(contentWidth: contentWidth)
            let playheadX = horizontalInset + playheadX(in: contentWidth)
            let beatsVisible = windowDuration / secondsPerBeat
            let pxPerBeat = beatsVisible > 0 ? contentWidth / CGFloat(beatsVisible) : 0

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.07, green: 0.09, blue: 0.11),
                                Color(red: 0.04, green: 0.05, blue: 0.065)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .contentShape(Rectangle())
                    .gesture(backgroundGesture(contentWidth: contentWidth))

                if let selection = editState.pendingSelection,
                   let frame = frameForSelection(selection, contentWidth: contentWidth) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.blue.opacity(0.16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.blue.opacity(0.8), style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
                        }
                        .frame(width: frame.width, height: proxy.size.height - 8)
                        .offset(x: horizontalInset + frame.x, y: 4)
                }

                 ForEach(sectionFrames) { section in
                     let previewSection = previewSectionFrames.first(where: { $0.sectionID == section.sectionID }) ?? section
                      let previewOffsetX = previewOffsetX(for: section, previewSection: previewSection)

                     ZStack(alignment: .topLeading) {
                         TimelineSectionBackground(section: previewSection)
                              .frame(width: previewSection.width, height: proxy.size.height - 8)
                              .simultaneousGesture(TapGesture().onEnded {
                                 guard editState.isEnabled,
                                       let songSection = sections.first(where: { $0.id == section.sectionID }) else { return }
                                 onEditSection(songSection)
                             })
                             // Keep the gesture container fixed; only the preview moves while dragging.
                             .offset(x: previewOffsetX)

                           if editState.isEnabled {
                               Rectangle()
                                   .fill(Color.clear)
                                   .contentShape(Rectangle())
                                   .frame(width: section.width, height: proxy.size.height - 8)
                                   .gesture(sectionDragGesture(frame: section, pxPerBeat: pxPerBeat))

                               trailingResizeHandle(color: previewSection.color)
                                   .frame(width: resizeHitWidth, height: proxy.size.height - 8, alignment: .trailing)
                                   .contentShape(Rectangle())
                                   .offset(x: previewOffsetX + previewSection.width - resizeHitWidth)
                                   .highPriorityGesture(sectionDragGesture(
                                       frame: section,
                                       pxPerBeat: pxPerBeat,
                                       forcedMode: .resizeTrailing
                                   ))
                                   .zIndex(1)
                           }
                    }
                     .frame(width: section.width, height: proxy.size.height - 8, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .offset(x: horizontalInset + section.x, y: 4)
                    .contextMenu {
                        if let songSection = sections.first(where: { $0.id == section.sectionID }) {
                            Button("Edit Section") {
                                onEditSection(songSection)
                            }
                            Button("Delete Section", role: .destructive) {
                                do {
                                    try store.updateSections(for: songID, sections: sections.filter { $0.id != songSection.id })
                                    editState.pendingSelection = nil
                                    editState.selectionAnchorBeat = nil
                                    editState.activeSectionID = nil
                                    editState.isKeyboardSelecting = false
                                } catch {
                                    // ponytail: delete failures stay silent here until we add a shared inline error surface for timeline actions.
                                }
                            }
                        }
                    }
                }

                ForEach(beatLines) { line in
                    Rectangle()
                        .fill(Color.white.opacity(line.isMeasure ? 0.14 : 0.06))
                        .frame(
                            width: line.isMeasure ? 1.2 : 1,
                            height: proxy.size.height - waveformVerticalInset
                        )
                        .offset(x: horizontalInset + line.x, y: waveformVerticalInset / 2)
                }

                centerLine(width: contentWidth, height: proxy.size.height - waveformVerticalInset)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    .offset(x: horizontalInset, y: waveformVerticalInset / 2)

                DenseWaveformShape(
                    peaks: peaks,
                    duration: duration,
                    windowStart: windowStart,
                    windowDuration: windowDuration,
                    maxBars: waveformMaxBars
                )
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.78),
                                Color.white.opacity(0.42),
                                Color.white.opacity(0.70)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: contentWidth, height: proxy.size.height - waveformVerticalInset)
                    .offset(x: horizontalInset, y: waveformVerticalInset / 2)

                if peaks.isEmpty || duration <= 0 {
                    Text("Waveform loading…")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: contentWidth, height: proxy.size.height - waveformVerticalInset)
                        .offset(x: horizontalInset, y: waveformVerticalInset / 2)
                }

                ForEach(timeTicks) { tick in
                    Text(formatTime(tick.time))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 58, alignment: tick.alignment)
                        .offset(x: tick.labelX, y: proxy.size.height - 28)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.96))
                    .frame(width: 2, height: proxy.size.height - 12)
                    .offset(x: playheadX)
                    .shadow(color: .black.opacity(0.55), radius: 4, x: 0, y: 0)

                Circle()
                    .fill(Color.white.opacity(0.96))
                    .frame(width: 7, height: 7)
                    .offset(x: playheadX - 2.5, y: 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            }
            .overlay {
                ScrollWheelView { delta, ended in
                    if playbackState == .playing {
                        moveManualViewport(by: delta, contentWidth: contentWidth)
                    } else {
                        snapPreviewClearTask?.cancel()
                        snapPreviewClearTask = nil
                        let deltaTime = Double(delta) / Double(contentWidth) * windowDuration
                        let base = scrubPreview ?? clampedCurrentTime
                        let moved = min(duration, max(0, base - deltaTime))
                        scrubPreview = moved
                        if ended {
                            snapToBar(from: moved)
                        }
                    }
                }
            }
        }
        .onDisappear {
            autoFollowResumeTask?.cancel()
            autoFollowResumeTask = nil
            snapPreviewClearTask?.cancel()
            snapPreviewClearTask = nil
        }
    }

    private func backgroundGesture(contentWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: editState.isEnabled ? 4 : 0)
            .onChanged { value in
                if editState.isEnabled {
                    let startBeat = snappedBarBeat(forX: value.startLocation.x, contentWidth: contentWidth)
                    let currentBeat = snappedBarBeat(forX: value.location.x, contentWidth: contentWidth)
                    if abs(value.translation.width) < 4 {
                        editState.cursorBeat = startBeat
                        editState.pendingSelection = nil
                        editState.selectionAnchorBeat = nil
                        editState.activeSectionID = nil
                    } else {
                        let selection = barSelection(anchorBeat: startBeat, cursorBeat: currentBeat)
                        editState.cursorBeat = currentBeat
                        editState.pendingSelection = selection
                        editState.selectionAnchorBeat = startBeat
                        editState.activeSectionID = nil
                    }
                    return
                }

                if !isScrubbing {
                    isScrubbing = true
                    scrubStartTime = clampedCurrentTime
                }
                let deltaTime = Double(value.translation.width) / Double(contentWidth) * windowDuration
                scrubPreview = min(duration, max(0, scrubStartTime - deltaTime))
            }
            .onEnded { value in
                if editState.isEnabled {
                    guard abs(value.translation.width) >= 4,
                          let selection = editState.pendingSelection,
                          selection.isValid else { return }
                    onCreateSelection(selection)
                    return
                }

                isScrubbing = false
                lastSeekTime = nil
                if abs(value.translation.width) < 4 {
                    seek(to: time(forX: value.startLocation.x, contentWidth: contentWidth))
                    scrubPreview = nil
                } else {
                    let preview = scrubPreview ?? clampedCurrentTime
                    let deltaBars = (preview - scrubStartTime) / secondsPerBar
                    let steps = deltaBars == 0 ? 0 : (deltaBars < 0 ? -1.0 : 1.0) * max(1, abs(deltaBars).rounded())
                    let startBar = (scrubStartTime / secondsPerBar).rounded()
                    snapToBar(from: max(0, min(duration, (startBar + steps) * secondsPerBar)))
                }
            }
    }

    private func sectionDragGesture(
        frame: TimelineSectionFrame,
        pxPerBeat: CGFloat,
        forcedMode: SectionGestureMode? = nil
    ) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let mode = forcedMode ?? sectionGestureMode(for: value.startLocation.x, sectionWidth: frame.width)
                handleSectionDragChanged(value: value, frame: frame, pxPerBeat: pxPerBeat, mode: mode)
            }
            .onEnded { _ in
                commitSectionDrag()
            }
    }

    private func sectionGestureMode(for startX: CGFloat, sectionWidth: CGFloat) -> SectionGestureMode {
        let handleWidth = min(resizeHitWidth, sectionWidth)
        guard handleWidth > 0 else { return .move }
        if startX >= sectionWidth - handleWidth { return .resizeTrailing }
        return .move
    }

    private var clampedCurrentTime: TimeInterval {
        guard duration > 0 else { return 0 }
        return min(duration, max(0, currentTime))
    }

    private var displayTime: TimeInterval {
        min(duration, max(0, scrubPreview ?? clampedCurrentTime))
    }

    private var windowDuration: TimeInterval {
        guard duration > 0 else { return max(1, targetWindowDuration) }
        return min(duration, max(8, targetWindowDuration))
    }

    private var windowStart: TimeInterval {
        guard duration > windowDuration else { return 0 }
        let maxStart = duration - windowDuration
        if let manualWindowStart {
            return max(0, min(manualWindowStart, maxStart))
        }
        let ideal = displayTime - windowDuration * playheadAnchor
        return max(0, min(ideal, maxStart))
    }

    private var windowEnd: TimeInterval {
        min(duration, windowStart + windowDuration)
    }

    private func playheadX(in width: CGFloat) -> CGFloat {
        guard windowDuration > 0 else { return 0 }
        let position = (displayTime - windowStart) / windowDuration
        return width * CGFloat(position)
    }

    private func time(forX x: CGFloat, contentWidth: CGFloat) -> TimeInterval {
        guard contentWidth > 0, windowDuration > 0 else { return 0 }
        let ratio = (x - horizontalInset) / contentWidth
        let t = windowStart + Double(ratio) * windowDuration
        return min(duration, max(0, t))
    }

    private var secondsPerBar: TimeInterval {
        secondsPerBeat * Double(beatsPerMeasure)
    }

    private func moveManualViewport(by delta: CGFloat, contentWidth: CGFloat) {
        guard contentWidth > 0, duration > windowDuration else {
            scheduleAutoFollowResume()
            return
        }

        let deltaTime = Double(delta) / Double(contentWidth) * windowDuration
        let maxStart = duration - windowDuration
        let base = manualWindowStart ?? windowStart
        manualWindowStart = max(0, min(base - deltaTime, maxStart))
        scheduleAutoFollowResume()
    }

    private func scheduleAutoFollowResume() {
        autoFollowResumeTask?.cancel()
        autoFollowResumeTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                manualWindowStart = nil
                autoFollowResumeTask = nil
            }
        }
    }

    @discardableResult
    private func seek(to rawTime: TimeInterval) -> TimeInterval {
        let snapped = (rawTime / secondsPerBar).rounded() * secondsPerBar
        let clamped = min(duration, max(0, snapped))
        if editState.isEnabled {
            editState.cursorBeat = max(0, Int((clamped / secondsPerBeat).rounded()))
            editState.pendingSelection = nil
            editState.selectionAnchorBeat = nil
            editState.activeSectionID = nil
            editState.isKeyboardSelecting = false
        }
        guard lastSeekTime == nil || abs(clamped - lastSeekTime!) > 0.0001 else { return clamped }
        lastSeekTime = clamped
        onSeek(clamped)
        return clamped
    }

    private func snapToBar(from rawTime: TimeInterval) {
        let snappedTime = seek(to: rawTime)
        withAnimation(.easeInOut(duration: 0.18)) {
            scrubPreview = snappedTime
        }
        snapPreviewClearTask?.cancel()
        snapPreviewClearTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                scrubPreview = nil
                snapPreviewClearTask = nil
            }
        }
    }

    private var clampedBPM: Int {
        min(300, max(1, bpm))
    }

    private var secondsPerBeat: TimeInterval {
        60.0 / Double(clampedBPM)
    }

    private func visibleBeatLines(contentWidth: CGFloat) -> [TimelineBeatLine] {
        guard duration > 0, windowDuration > 0, contentWidth > 0 else { return [] }

        let beatDuration = secondsPerBeat
        let firstBeatIndex = max(0, Int(floor(windowStart / beatDuration)))
        let lastBeatIndex = max(firstBeatIndex, Int(ceil(windowEnd / beatDuration)))
        let beatSpacing = CGFloat(beatDuration / windowDuration) * contentWidth
        let measureSpacing = beatSpacing * CGFloat(beatsPerMeasure)

        guard measureSpacing >= minimumGridSpacing else { return [] }

        let shouldShowEveryBeat = beatSpacing >= minimumGridSpacing

        return (firstBeatIndex...lastBeatIndex).compactMap { beatIndex in
            let isMeasure = beatIndex % beatsPerMeasure == 0
            guard shouldShowEveryBeat || isMeasure else { return nil }

            let time = Double(beatIndex) * beatDuration
            guard time >= windowStart - 0.001, time <= windowEnd + 0.001 else { return nil }

            let x = CGFloat((time - windowStart) / windowDuration) * contentWidth
            return TimelineBeatLine(id: "beat-\(beatIndex)", x: x, isMeasure: isMeasure)
        }
    }

    private func visibleSectionFrames(contentWidth: CGFloat, source: [TimelineSection]) -> [TimelineSectionFrame] {
        guard duration > 0, windowDuration > 0 else { return [] }

        return source.compactMap { section in
            let visibleStart = max(section.startTime, windowStart)
            let visibleEnd = min(section.endTime, windowEnd)
            guard visibleEnd > visibleStart else { return nil }

            let x = CGFloat((visibleStart - windowStart) / windowDuration) * contentWidth
            let width = max(1, CGFloat((visibleEnd - visibleStart) / windowDuration) * contentWidth)

            return TimelineSectionFrame(
                id: section.id,
                sectionID: section.sectionID,
                title: section.title,
                color: section.color,
                x: x,
                width: width,
                showsLabel: width >= 58,
                isBeingDragged: dragState?.sectionID == section.sectionID,
                isActive: editState.activeSectionID == section.sectionID
            )
        }
    }

    private func frameForSelection(_ selection: BeatSelection, contentWidth: CGFloat) -> (x: CGFloat, width: CGFloat)? {
        guard selection.isValid else { return nil }
        let startTime = Double(selection.startBeat) * secondsPerBeat
        let endTime = Double(selection.endBeat) * secondsPerBeat
        let visibleStart = max(startTime, windowStart)
        let visibleEnd = min(endTime, windowEnd)
        guard visibleEnd > visibleStart else { return nil }
        let x = CGFloat((visibleStart - windowStart) / windowDuration) * contentWidth
        let width = max(1, CGFloat((visibleEnd - visibleStart) / windowDuration) * contentWidth)
        return (x, width)
    }

    private func visibleTimeTicks(contentWidth: CGFloat, totalWidth: CGFloat) -> [TimelineTimeTick] {
        guard duration > 0, windowDuration > 0 else { return [] }

        let boundaryTimes = effectiveSections.map { Double($0.startBeat) * secondsPerBeat } + [duration]
        let rawTimes = ([windowStart, windowEnd] + boundaryTimes)
            .filter { $0 >= windowStart - 0.5 && $0 <= windowEnd + 0.5 }
            .sorted()

        let uniqueTimes = rawTimes.reduce(into: [TimeInterval]()) { result, time in
            guard result.last.map({ abs($0 - time) < 0.5 }) != true else { return }
            result.append(min(duration, max(0, time)))
        }

        return uniqueTimes.enumerated().map { index, time in
            let x = horizontalInset + CGFloat((time - windowStart) / windowDuration) * contentWidth
            let labelWidth: CGFloat = 58
            let labelX = min(max(0, x - labelWidth / 2), max(0, totalWidth - labelWidth))
            let alignment: Alignment = x < labelWidth / 2 ? .leading : (x > totalWidth - labelWidth / 2 ? .trailing : .center)

            return TimelineTimeTick(
                id: "\(index)-\(Int(time.rounded()))",
                time: time,
                labelX: labelX,
                alignment: alignment
            )
        }
    }

    private let sectionPalette: [Color] = [
        Color(red: 0.04, green: 0.72, blue: 0.70),
        Color(red: 0.44, green: 0.34, blue: 0.94),
        Color(red: 0.95, green: 0.43, blue: 0.05),
        Color(red: 0.52, green: 0.86, blue: 0.18),
        Color(red: 0.92, green: 0.22, blue: 0.49),
        Color(red: 0.20, green: 0.60, blue: 0.95),
    ]

    private var effectiveSections: [SongSection] {
        guard let drag = dragState else { return sections }
        return sections.map { section in
            guard section.id == drag.sectionID else { return section }
            let original = drag.originalSection
            switch drag.mode {
            case .move:
                var moved = original
                let unclampedStart = max(0, original.startBeat + drag.deltaBeats)
                if duration > 0 {
                    let totalBeats = Int((duration / secondsPerBeat).rounded(.down))
                    let maxStart = max(0, totalBeats - original.lengthBeats)
                    moved.startBeat = min(maxStart, unclampedStart)
                } else {
                    moved.startBeat = unclampedStart
                }
                return moved
            case .resizeTrailing:
                var resized = original
                resized.startBeat = original.startBeat
                let unclampedLength = max(1, original.lengthBeats + drag.deltaBeats)
                if duration > 0 {
                    let totalBeats = Int((duration / secondsPerBeat).rounded(.down))
                    let maxLength = max(1, totalBeats - original.startBeat)
                    resized.lengthBeats = min(maxLength, unclampedLength)
                } else {
                    resized.lengthBeats = unclampedLength
                }
                return resized
            }
        }
    }

    private var arrangementSections: [TimelineSection] {
        timelineSections(from: sections)
    }

    private var previewArrangementSections: [TimelineSection] {
        timelineSections(from: effectiveSections)
    }

    private func timelineSections(from sourceSections: [SongSection]) -> [TimelineSection] {
        guard duration > 0 else { return [] }
        let spb = secondsPerBeat
        return sourceSections.enumerated().map { index, section in
            TimelineSection(
                id: section.id.uuidString,
                sectionID: section.id,
                title: section.title.uppercased(),
                startTime: Double(section.startBeat) * spb,
                endTime: min(Double(section.startBeat + section.lengthBeats) * spb, duration),
                color: sectionPalette[index % sectionPalette.count]
            )
        }
    }

    private func trailingResizeHandle(color: Color) -> some View {
        Capsule()
            .fill(Color.white.opacity(0.95))
            .frame(width: 4, height: 24)
            .overlay {
                Capsule()
                    .stroke(color.opacity(0.95), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 2)
    }

    private func previewOffsetX(for section: TimelineSectionFrame, previewSection: TimelineSectionFrame) -> CGFloat {
        guard let drag = dragState, drag.sectionID == section.sectionID else {
            return previewSection.x - section.x
        }
        if case .resizeTrailing = drag.mode {
            return 0
        }
        return previewSection.x - section.x
    }

    private func snappedBarBeat(forX x: CGFloat, contentWidth: CGFloat) -> Int {
        let rawBeat = time(forX: x, contentWidth: contentWidth) / secondsPerBeat
        return max(0, Int((rawBeat / 4).rounded()) * 4)
    }

    private func barSelection(anchorBeat: Int, cursorBeat: Int) -> BeatSelection {
        if cursorBeat >= anchorBeat {
            return BeatSelection(startBeat: anchorBeat, endBeat: cursorBeat)
        }
        return BeatSelection(startBeat: cursorBeat, endBeat: anchorBeat)
    }

    private func handleSectionDragChanged(value: DragGesture.Value, frame: TimelineSectionFrame, pxPerBeat: CGFloat, mode: SectionGestureMode) {
        if dragState == nil {
            guard let original = sections.first(where: { $0.id == frame.sectionID }) else { return }
            dragState = SectionDragState(sectionID: frame.sectionID, originalSection: original, pxPerBeat: pxPerBeat, mode: mode)
        }
        guard let drag = dragState, drag.pxPerBeat > 0 else { return }
        let rawBeats = value.translation.width / drag.pxPerBeat
        let snapBeats = NSEvent.modifierFlags.contains(.shift) ? 1 : beatsPerMeasure
        dragState!.deltaBeats = Int((rawBeats / CGFloat(snapBeats)).rounded()) * snapBeats
        editState.activeSectionID = frame.sectionID
    }

    private func commitSectionDrag() {
        guard dragState != nil else { return }
        let snapshot = effectiveSections
        do {
            try store.updateSections(for: songID, sections: snapshot)
            if let moved = snapshot.first(where: { $0.id == dragState?.sectionID }) {
                editState.activeSectionID = moved.id
                editState.cursorBeat = moved.startBeat
                editState.pendingSelection = BeatSelection(startBeat: moved.startBeat, endBeat: moved.startBeat + moved.lengthBeats)
            }
        } catch {
            // ponytail: invalid drags revert to persisted state; no extra recovery graph until UX proves it necessary.
        }
        dragState = nil
    }

    private func centerLine(width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: height / 2))
            path.addLine(to: CGPoint(x: width, y: height / 2))
        }
    }
}
