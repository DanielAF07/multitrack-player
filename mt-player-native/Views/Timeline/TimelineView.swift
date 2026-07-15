import Foundation
import SwiftUI

struct TimelineView: View {
    let song: SongMetadata
    let store: LibraryStore
    let tempoBPM: Int
    let playbackKey: String
    let currentTime: TimeInterval
    let duration: TimeInterval
    let playbackState: LivePlaybackState
    @Binding var editState: TimelineEditState
    let onSeek: (TimeInterval) -> Void

    @State private var targetWindowDuration: TimeInterval = 60
    @State private var waveformPeaks: [Float] = []
    @State private var sectionDraft: SectionPopoverDraft?
    @State private var sectionDraftError: String?
    @State private var showsGuideSectionReview = false

    var body: some View {
        let resolvedWaveformURL = waveformURL(for: song)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.green)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(tempoBPM) BPM · \(playbackKey)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                autoSectionsButton
                editSectionsButton
                timelineControls
            }

            ArrangementWaveformTimeline(
                peaks: waveformPeaks,
                currentTime: currentTime,
                duration: duration,
                playbackState: playbackState,
                targetWindowDuration: targetWindowDuration,
                bpm: tempoBPM,
                sections: song.sections,
                store: store,
                songID: song.id,
                editState: $editState,
                onSeek: onSeek,
                onCreateSelection: presentCreatePopover,
                onEditSection: presentEditPopover
            )
            .frame(height: 190)
        }
        .padding(14)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.055), lineWidth: 1)
        }
        .popover(item: $sectionDraft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draftItem in
            SectionPopoverView(
                draft: Binding(get: { sectionDraft ?? draftItem }, set: { sectionDraft = $0 }),
                errorMessage: sectionDraftError,
                onSave: saveSectionDraft,
                onDelete: deleteSectionDraft,
                onCancel: dismissSectionPopover
            )
            .frame(width: 280)
            .padding(12)
        }
        .sheet(isPresented: $showsGuideSectionReview) {
            GuideSectionReviewView(
                song: song,
                store: store,
                playbackState: playbackState,
                onLocateCue: { sourceTime in
                    onSeek(GuideSectionTiming.outputTime(
                        forSourceTime: sourceTime,
                        sourceBPM: song.bpm,
                        playbackBPM: tempoBPM
                    ))
                },
                onApplied: resetSectionEditingState
            )
        }
        .task(id: song.id) {
            targetWindowDuration = defaultWindowDuration
            await loadWaveform(for: song, from: resolvedWaveformURL)
            dismissSectionPopover()
            editState.pendingSelection = nil
            editState.activeSectionID = nil
        }
        .onChange(of: editState.selectionPresentationToken) { _, _ in
            guard editState.isEnabled, let selection = editState.pendingSelection, selection.isValid else { return }
            presentCreatePopover(selection)
        }
        .onChange(of: editState.isEnabled) { _, isEnabled in
            if isEnabled {
                syncCursorWithPlayheadIfNeeded()
            } else {
                dismissSectionPopover()
                editState.pendingSelection = nil
                editState.selectionAnchorBeat = nil
                editState.activeSectionID = nil
                editState.isKeyboardSelecting = false
            }
        }
        .onChange(of: playbackState) { _, newState in
            if newState == .playing {
                dismissSectionPopover()
            }
        }
    }

    private var defaultWindowDuration: TimeInterval {
        let baseline: TimeInterval = 60 * 1.35
        guard duration > 0 else { return baseline }
        return min(baseline, max(8, duration))
    }

    private var editSectionsButton: some View {
        Button {
            editState.isEnabled.toggle()
            if editState.isEnabled {
                syncCursorWithPlayheadIfNeeded()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: editState.isEnabled ? "pencil.slash" : "pencil")
                Text("Edit Mode")
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(editState.isEnabled ? Color.blue : .primary)
            .frame(height: 34)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.white.opacity(editState.isEnabled ? 0.10 : 0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(editState.isEnabled ? Color.blue.opacity(0.4) : Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    private var autoSectionsButton: some View {
        Button {
            dismissSectionPopover()
            showsGuideSectionReview = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "wand.and.stars")
                Text("Auto Sections")
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(height: 34)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        }
        .disabled(song.tracks.isEmpty || playbackState == .playing || playbackState == .loading)
        .help("Create section proposals from a spoken Guide track")
    }

    private var timelineControls: some View {
        HStack(spacing: 0) {
            Button {
                targetWindowDuration = min(maxZoomOutDuration, max(8, targetWindowDuration / 1.35))
            } label: {
                timelineControlIcon("plus.magnifyingglass")
            }
            .disabled(targetWindowDuration <= 8.1)

            Divider()
                .frame(height: 28)

            Button {
                targetWindowDuration = min(maxZoomOutDuration, max(8, targetWindowDuration * 1.35))
            } label: {
                timelineControlIcon("minus.magnifyingglass")
            }
            .disabled(targetWindowDuration >= maxZoomOutDuration - 0.1)

            Divider()
                .frame(height: 28)

            Button {
                targetWindowDuration = defaultWindowDuration
            } label: {
                timelineControlIcon("arrow.up.left.and.arrow.down.right")
            }
            .disabled(abs(targetWindowDuration - defaultWindowDuration) < 0.1)
        }
        .buttonStyle(.plain)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    private var maxZoomOutDuration: TimeInterval {
        max(defaultWindowDuration, duration > 0 ? duration : 60)
    }

    private func timelineControlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 34)
            .contentShape(Rectangle())
    }

    private func syncCursorWithPlayheadIfNeeded() {
        guard editState.cursorBeat == nil else { return }
        let alignedBeat = max(0, Int((currentTime / secondsPerBar).rounded()) * 4)
        editState.cursorBeat = alignedBeat
    }

    private var secondsPerBeat: Double {
        60.0 / Double(max(1, tempoBPM))
    }

    private var secondsPerBar: Double {
        secondsPerBeat * 4
    }

    private func presentCreatePopover(_ selection: BeatSelection) {
        guard selection.isValid else { return }
        editState.pendingSelection = selection
        editState.activeSectionID = nil
        sectionDraft = SectionPopoverDraft(mode: .create, title: "Verse", startBeat: selection.startBeat, lengthBeats: selection.lengthBeats)
        sectionDraftError = nil
    }

    private func presentEditPopover(_ section: SongSection) {
        editState.activeSectionID = section.id
        editState.pendingSelection = BeatSelection(startBeat: section.startBeat, endBeat: section.startBeat + section.lengthBeats)
        sectionDraft = SectionPopoverDraft(mode: .edit(section.id), title: section.title, startBeat: section.startBeat, lengthBeats: section.lengthBeats)
        sectionDraftError = nil
    }

    private func dismissSectionPopover() {
        sectionDraft = nil
        sectionDraftError = nil
    }

    private func resetSectionEditingState() {
        dismissSectionPopover()
        editState.pendingSelection = nil
        editState.selectionAnchorBeat = nil
        editState.activeSectionID = nil
        editState.isKeyboardSelecting = false
        editState.cursorBeat = nil
    }

    private func saveSectionDraft() {
        guard let draft = sectionDraft else { return }
        var updated = song.sections
        let section = SongSection(
            id: {
                if case .edit(let id) = draft.mode { return id }
                return UUID()
            }(),
            title: draft.title,
            startBeat: draft.resolvedStartBeat,
            lengthBeats: draft.resolvedLengthBeats
        )

        if duration > 0 {
            let totalBeats = Int((duration / secondsPerBeat).rounded(.down))
            if section.startBeat + section.lengthBeats > totalBeats {
                sectionDraftError = "Section exceeds song duration."
                return
            }
        }

        switch draft.mode {
        case .create:
            updated.append(section)
        case .edit(let id):
            guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
            updated[index] = section
        }

        do {
            try store.updateSections(for: song.id, sections: updated)
            editState.cursorBeat = section.startBeat
            editState.pendingSelection = nil
            editState.selectionAnchorBeat = nil
            editState.activeSectionID = section.id
            editState.isKeyboardSelecting = false
            dismissSectionPopover()
        } catch {
            sectionDraftError = error.localizedDescription
        }
    }

    private func deleteSectionDraft() {
        guard let draft = sectionDraft else { return }
        guard case .edit(let id) = draft.mode else { return }
        do {
            try store.updateSections(for: song.id, sections: song.sections.filter { $0.id != id })
            editState.pendingSelection = nil
            editState.selectionAnchorBeat = nil
            editState.activeSectionID = nil
            editState.isKeyboardSelecting = false
            editState.isKeyboardSelecting = false
            dismissSectionPopover()
        } catch {
            sectionDraftError = error.localizedDescription
        }
    }

    @MainActor
    private func waveformURL(for song: SongMetadata) -> URL? {
        guard let waveform = song.waveform else { return nil }
        return store.rootURL
            .appendingPathComponent("Songs", isDirectory: true)
            .appendingPathComponent(song.id.uuidString, isDirectory: true)
            .appendingPathComponent(waveform)
    }

    @MainActor
    private func loadWaveform(for song: SongMetadata, from url: URL?) async {
        guard let url else {
            waveformPeaks = []
            return
        }

        let peaks = await Task.detached(priority: .utility) { () -> [Float] in
            guard let data = try? Data(contentsOf: url),
                  var waveform = try? JSONDecoder().decode(WaveformPeaks.self, from: data) else {
                return []
            }

            let visualTracks = song.tracks.filter { TrackFamily.classify($0.name) != .guides }
            let excludedGuide = visualTracks.count < song.tracks.count
            if waveform.visualMixVersion != WaveformGenerator.visualMixVersion,
               excludedGuide,
               !visualTracks.isEmpty {
                do {
                    let songURL = url.deletingLastPathComponent().deletingLastPathComponent()
                    var trackWaveforms: [WaveformPeaks] = []
                    trackWaveforms.reserveCapacity(visualTracks.count)
                    for track in visualTracks {
                        try Task.checkCancellation()
                        let trackURL = songURL.appendingPathComponent(track.file)
                        trackWaveforms.append(try WaveformGenerator.analyzeAudioFile(at: trackURL).peaks)
                    }
                    waveform = WaveformGenerator.mixWaveforms(trackWaveforms)
                    let updatedData = try JSONEncoder().encode(waveform)
                    try updatedData.write(to: url, options: .atomic)
                } catch is CancellationError {
                    return []
                } catch {
                    // Fall back to the existing waveform if a legacy mix cannot be regenerated.
                }
            }

            let maxPeak = waveform.peaks.reduce(Float(0)) { currentMax, peak in
                max(currentMax, min(1, max(0, peak)))
            }
            guard maxPeak > 0 else { return waveform.peaks }
            return waveform.peaks.map { peak in
                min(1, max(0, peak / maxPeak))
            }
        }.value

        guard !Task.isCancelled else { return }
        waveformPeaks = peaks
    }
}
