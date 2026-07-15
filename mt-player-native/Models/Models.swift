import Foundation

nonisolated struct SongSection: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var startBeat: Int
    var lengthBeats: Int

    init(id: UUID = UUID(), title: String, startBeat: Int, lengthBeats: Int) {
        self.id = id
        self.title = title
        self.startBeat = startBeat
        self.lengthBeats = lengthBeats
    }
}

nonisolated struct GuideCueDefinition: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var aliases: [String]

    init(id: UUID = UUID(), title: String, aliases: [String]) {
        self.id = id
        self.title = title
        self.aliases = aliases
    }
}

nonisolated struct SongMetadata: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var author: String
    var bpm: Int
    var key: String
    var playbackBPM: Int?
    var transposeSemitones: Int?
    var waveform: String?
    var tracks: [SongTrack]
    var trackGroups: [TrackGroup]
    var trackFamilyOverrides: [TrackFamilyOverride]
    var sections: [SongSection]

    init(id: UUID = UUID(), name: String, author: String, bpm: Int, key: String, playbackBPM: Int? = nil, transposeSemitones: Int? = nil, waveform: String? = nil, tracks: [SongTrack] = [], trackGroups: [TrackGroup] = [], trackFamilyOverrides: [TrackFamilyOverride] = [], sections: [SongSection] = []) {
        self.id = id
        self.name = name
        self.author = author
        self.bpm = bpm
        self.key = key
        self.playbackBPM = playbackBPM
        self.transposeSemitones = transposeSemitones
        self.waveform = waveform
        self.tracks = tracks
        self.trackGroups = trackGroups
        self.trackFamilyOverrides = trackFamilyOverrides
        self.sections = sections
    }

    // Custom decoder keeps older song.json files compatible with new playback settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        author = try c.decode(String.self, forKey: .author)
        bpm = try c.decode(Int.self, forKey: .bpm)
        key = try c.decode(String.self, forKey: .key)
        playbackBPM = try c.decodeIfPresent(Int.self, forKey: .playbackBPM)
        transposeSemitones = try c.decodeIfPresent(Int.self, forKey: .transposeSemitones)
        waveform = try c.decodeIfPresent(String.self, forKey: .waveform)
        tracks = try c.decode([SongTrack].self, forKey: .tracks)
        if c.contains(.trackGroups) {
            trackGroups = try c.decode([TrackGroup].self, forKey: .trackGroups)
            guard Set(trackGroups.map(\.id)).count == trackGroups.count else {
                throw DecodingError.dataCorruptedError(
                    forKey: .trackGroups,
                    in: c,
                    debugDescription: "Track group IDs must be unique."
                )
            }
        } else {
            trackGroups = []
        }
        trackFamilyOverrides = try c.decodeIfPresent([TrackFamilyOverride].self, forKey: .trackFamilyOverrides) ?? []
        sections = (try? c.decode([SongSection].self, forKey: .sections)) ?? []
    }
}

nonisolated struct TrackGroupOutput: Codable, Equatable, Hashable, Sendable {
    enum Mode: String, Codable, Hashable, Sendable {
        case main
        case mono
        case stereo
    }

    var mode: Mode
    var firstChannel: Int

    static let main = TrackGroupOutput(mode: .main, firstChannel: 1)

    static func mono(_ channel: Int) -> TrackGroupOutput {
        TrackGroupOutput(mode: .mono, firstChannel: channel)
    }

    static func stereo(_ firstChannel: Int) -> TrackGroupOutput {
        TrackGroupOutput(mode: .stereo, firstChannel: firstChannel)
    }

    func isAvailable(channelCount: Int) -> Bool {
        guard channelCount > 0, isStructurallyValid else { return false }
        switch mode {
        case .main:
            return channelCount > 0
        case .mono:
            return (1...channelCount).contains(firstChannel)
        case .stereo:
            return firstChannel + 1 <= channelCount
        }
    }

    var isStructurallyValid: Bool {
        switch mode {
        case .main:
            return self == .main
        case .mono:
            return firstChannel > 0
        case .stereo:
            return firstChannel > 0 && firstChannel < Int.max && firstChannel.isMultiple(of: 2) == false
        }
    }

    func label(channelCount: Int) -> String {
        switch mode {
        case .main:
            return channelCount > 1 ? "Main (1/2)" : "Main (1)"
        case .mono:
            if channelCount == 2, firstChannel == 1 { return "Mono 1 (L)" }
            if channelCount == 2, firstChannel == 2 { return "Mono 2 (R)" }
            return "Mono \(firstChannel)"
        case .stereo:
            return "Stereo \(firstChannel)/\(firstChannel + 1)"
        }
    }
}

nonisolated struct TrackGroup: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var trackIDs: [UUID]
    var output: TrackGroupOutput
    var keepsOriginalKey: Bool

    init(id: UUID = UUID(), name: String, trackIDs: [UUID] = [], output: TrackGroupOutput = .main, keepsOriginalKey: Bool = false) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.output = output
        self.keepsOriginalKey = keepsOriginalKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        trackIDs = try c.decode([UUID].self, forKey: .trackIDs)
        output = try c.decode(TrackGroupOutput.self, forKey: .output)
        keepsOriginalKey = try c.decodeIfPresent(Bool.self, forKey: .keepsOriginalKey) ?? false
    }
}

nonisolated enum TrackFamily: String, Codable, CaseIterable, Hashable, Sendable {
    case guides
    case drumsAndPercussion
    case bass
    case guitars
    case keys
    case strings
    case windsAndBrass
    case vocals
    case other
}

nonisolated struct TrackFamilyOverride: Codable, Equatable, Sendable {
    var trackID: UUID
    var family: TrackFamily
}

nonisolated enum MusicKey {
    private struct ParsedKey {
        let pitchClass: Int
        let prefersFlats: Bool
        let suffix: String
    }

    private static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    static func shifted(_ key: String, by semitones: Int) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = parse(trimmed) else {
            guard semitones != 0, !trimmed.isEmpty else { return trimmed }
            let absolute = abs(semitones)
            let unit = absolute == 1 ? "semitone" : "semitones"
            let sign = semitones > 0 ? "+" : "-"
            return "\(trimmed) \(sign)\(absolute) \(unit)"
        }

        let names = parsed.prefersFlats ? flatNames : sharpNames
        let shiftedPitchClass = (parsed.pitchClass + semitones % 12 + 12) % 12
        return names[shiftedPitchClass] + parsed.suffix
    }

    private static func parse(_ key: String) -> ParsedKey? {
        let normalized = key
            .replacingOccurrences(of: "♯", with: "#")
            .replacingOccurrences(of: "♭", with: "b")
        let characters = Array(normalized)
        guard let first = characters.first else { return nil }

        let letter = String(first).uppercased()
        guard let normalizedFirst = letter.first, "ABCDEFG".contains(normalizedFirst) else { return nil }

        var rootLength = 1
        var root = letter
        if characters.count > 1, characters[1] == "#" || characters[1] == "b" {
            rootLength = 2
            root.append(characters[1])
        }

        let pitchClass: Int
        switch root {
        case "C", "B#": pitchClass = 0
        case "C#", "Db": pitchClass = 1
        case "D": pitchClass = 2
        case "D#", "Eb": pitchClass = 3
        case "E", "Fb": pitchClass = 4
        case "F", "E#": pitchClass = 5
        case "F#", "Gb": pitchClass = 6
        case "G": pitchClass = 7
        case "G#", "Ab": pitchClass = 8
        case "A": pitchClass = 9
        case "A#", "Bb": pitchClass = 10
        case "B", "Cb": pitchClass = 11
        default: return nil
        }

        return ParsedKey(
            pitchClass: pitchClass,
            prefersFlats: root.contains("b"),
            suffix: String(characters.dropFirst(rootLength))
        )
    }
}

nonisolated struct SongTrack: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var file: String
    var duration: TimeInterval

    init(id: UUID = UUID(), name: String, file: String, duration: TimeInterval = 0) {
        self.id = id
        self.name = name
        self.file = file
        self.duration = duration
    }
}

nonisolated struct LiveSet: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var songs: [UUID]

    init(id: UUID = UUID(), name: String, songs: [UUID] = []) {
        self.id = id
        self.name = name
        self.songs = songs
    }
}

nonisolated struct WaveformPeaks: Codable, Equatable, Sendable {
    var samplesPerPeak: Int
    var peaks: [Float]
    var visualMixVersion: Int? = nil
}

nonisolated enum LivePlaybackState: String, Equatable {
    case empty = "Empty"
    case loading = "Loading"
    case ready = "Ready"
    case playing = "Playing"
    case paused = "Paused"
    case finished = "Finished"
    case error = "Error"
}

nonisolated struct TrackMixState: Equatable, Identifiable, Sendable {
    let id: UUID
    var volume: Float = 1.0
    var isMuted = false
    var isSoloed = false
}
