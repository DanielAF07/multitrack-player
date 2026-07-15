import AppKit
import SwiftUI

extension ContentView {
    func handleLeftArrow(_ press: KeyPress) -> KeyPress.Result {
        handleHorizontalKey(direction: -1, press: press)
    }

    func handleRightArrow(_ press: KeyPress) -> KeyPress.Result {
        handleHorizontalKey(direction: 1, press: press)
    }

    func handleHomeKey(_ press: KeyPress) -> KeyPress.Result {
        guard !showingCreateSong, !isTextInputFocused else { return .ignored }
        guard press.phase == .down else { return .ignored }
        if timelineEditState.isEnabled {
            timelineEditState.cursorBeat = 0
            timelineEditState.pendingSelection = nil
            timelineEditState.selectionAnchorBeat = nil
            timelineEditState.activeSectionID = nil
        }
        engine.seek(to: 0)
        return .handled
    }

    private func handleHorizontalKey(direction: Int, press: KeyPress) -> KeyPress.Result {
        guard !showingCreateSong, !isTextInputFocused else { return .ignored }

        let isShiftSelection = press.modifiers.contains(.shift) && timelineEditState.isEnabled

        if press.phase == .up {
            return isShiftSelection ? .handled : .ignored
        }

        if timelineEditState.isEnabled {
            let step = direction * 4
            let currentBeat = timelineEditState.cursorBeat ?? alignedCurrentBeat
            let newBeat = max(0, currentBeat + step)

            withAnimation(.easeInOut(duration: 0.18)) {
                if isShiftSelection {
                    let anchor = timelineEditState.selectionAnchorBeat ?? currentBeat
                    timelineEditState.selectionAnchorBeat = anchor
                    timelineEditState.cursorBeat = newBeat
                    timelineEditState.pendingSelection = barSelection(anchorBeat: anchor, cursorBeat: newBeat)
                    timelineEditState.isKeyboardSelecting = true
                } else {
                    timelineEditState.cursorBeat = newBeat
                    timelineEditState.pendingSelection = nil
                    timelineEditState.selectionAnchorBeat = nil
                    timelineEditState.activeSectionID = nil
                    timelineEditState.isKeyboardSelecting = false
                }

                engine.seek(to: timeForBeat(newBeat))
            }
            return .handled
        }

        withAnimation(.easeInOut(duration: 0.18)) {
            engine.seek(to: steppedBar(direction: direction))
        }
        return .handled
    }

    func handlePlaybackStateChange(_ newState: LivePlaybackState) {
        switch newState {
        case .playing:
            if timelineEditState.isEnabled {
                timelineEditState.isEnabled = false
                timelineEditState.resumeAfterPause = true
            }
        case .paused:
            if timelineEditState.resumeAfterPause {
                timelineEditState.isEnabled = true
                timelineEditState.resumeAfterPause = false
                if timelineEditState.cursorBeat == nil {
                    timelineEditState.cursorBeat = alignedCurrentBeat
                }
            }
        case .finished, .empty, .error:
            timelineEditState.resumeAfterPause = false
            timelineEditState.isKeyboardSelecting = false
        default:
            break
        }
    }

    private var alignedCurrentBeat: Int {
        let bpm = engine.tempoBPM
        let secondsPerBar = 60.0 / Double(max(1, bpm)) * 4
        return max(0, Int((engine.currentTime / secondsPerBar).rounded()) * 4)
    }

    private func timeForBeat(_ beat: Int) -> TimeInterval {
        let bpm = engine.tempoBPM
        let secondsPerBeat = 60.0 / Double(max(1, bpm))
        return max(0, Double(beat) * secondsPerBeat)
    }

    private func barSelection(anchorBeat: Int, cursorBeat: Int) -> BeatSelection {
        if cursorBeat >= anchorBeat {
            return BeatSelection(startBeat: anchorBeat, endBeat: cursorBeat)
        }
        return BeatSelection(startBeat: cursorBeat, endBeat: anchorBeat)
    }

    func installModifierMonitorIfNeeded() {
        guard modifierMonitor == nil else { return }
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            if timelineEditState.isKeyboardSelecting,
               !event.modifierFlags.contains(.shift),
               let selection = timelineEditState.pendingSelection,
               selection.isValid {
                timelineEditState.isKeyboardSelecting = false
                timelineEditState.selectionPresentationToken = UUID()
            }
            return event
        }
    }

    func removeModifierMonitor() {
        if let modifierMonitor {
            NSEvent.removeMonitor(modifierMonitor)
            self.modifierMonitor = nil
        }
    }

    // Avanza/retrocede exactamente un compás, alineado a la grilla del bar
    private func steppedBar(direction: Int) -> TimeInterval {
        let bpm = engine.tempoBPM
        let secondsPerBar = 60.0 / Double(max(1, bpm)) * 4
        let currentBar = (engine.currentTime / secondsPerBar).rounded()
        return max(0, (currentBar + Double(direction)) * secondsPerBar)
    }
}
