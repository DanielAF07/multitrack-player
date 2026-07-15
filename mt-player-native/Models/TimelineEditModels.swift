import Foundation

struct BeatSelection: Equatable {
    var startBeat: Int
    var endBeat: Int

    init(startBeat: Int, endBeat: Int) {
        self.startBeat = min(startBeat, endBeat)
        self.endBeat = max(startBeat, endBeat)
    }

    var lengthBeats: Int { max(0, endBeat - startBeat) }
    var isValid: Bool { lengthBeats > 0 }
}

struct TimelineEditState {
    var isEnabled = false
    var resumeAfterPause = false
    var isKeyboardSelecting = false
    var cursorBeat: Int?
    var selectionAnchorBeat: Int?
    var pendingSelection: BeatSelection?
    var selectionPresentationToken = UUID()
    var activeSectionID: UUID?
}

enum SectionTitlePreset: String, CaseIterable, Identifiable {
    case countOff = "Count-Off"
    case intro = "Intro"
    case verse = "Verse"
    case preChorus = "Pre-Chorus"
    case chorus = "Chorus"
    case bridge = "Bridge"
    case solo = "Solo"
    case instrumental = "Instrumental"
    case interlude = "Interlude"
    case tag = "Tag"
    case ending = "Ending"
    case outro = "Outro"
    case custom = "Custom"

    var id: String { rawValue }

    static func resolve(title: String) -> SectionTitlePreset {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allCases.first(where: { $0 != .custom && $0.rawValue.lowercased() == normalized }) ?? .custom
    }
}

struct SectionPopoverDraft: Identifiable {
    enum Mode {
        case create
        case edit(UUID)
    }

    let id = UUID()
    var mode: Mode
    var preset: SectionTitlePreset
    var customTitle: String
    var startBar: Int
    var startBeatInBar: Int
    var lengthBars: Int
    var extraBeats: Int

    init(mode: Mode, title: String, startBeat: Int, lengthBeats: Int) {
        self.mode = mode
        let resolvedPreset = SectionTitlePreset.resolve(title: title)
        self.preset = resolvedPreset
        self.customTitle = resolvedPreset == .custom ? title : ""
        self.startBar = max(1, startBeat / 4 + 1)
        self.startBeatInBar = max(1, min(4, startBeat % 4 + 1))
        self.lengthBars = max(1, lengthBeats / 4)
        self.extraBeats = max(0, lengthBeats % 4)
    }

    var title: String {
        let resolved = preset == .custom ? customTitle.trimmingCharacters(in: .whitespacesAndNewlines) : preset.rawValue
        return resolved.isEmpty ? "Section" : resolved
    }

    var resolvedStartBeat: Int {
        max(0, (startBar - 1) * 4 + (startBeatInBar - 1))
    }

    var resolvedLengthBeats: Int {
        max(1, lengthBars * 4 + extraBeats)
    }
}
