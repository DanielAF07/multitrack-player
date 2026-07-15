import Foundation
import Observation

@MainActor
@Observable
final class LibraryStore {
    private(set) var songs: [SongMetadata] = []
    private(set) var sets: [LiveSet] = []
    private(set) var guideCueDefinitions: [GuideCueDefinition] = []
    var selectedSetID: UUID?
    var selectedSongID: UUID?
    var errorMessage: String?
    var isCreatingSong = false
    var creationStatus: String?

    let rootURL: URL

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private let decoder = JSONDecoder()
    private var guideCuePersistenceAvailable = true

    init(rootURL: URL = LibraryStore.defaultRootURL()) {
        self.rootURL = rootURL
        bootstrapLibrary()
        loadGuideCueDefinitions()
        loadLibrary()
    }

    nonisolated static func defaultRootURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("MT Player Library", isDirectory: true)
    }

    var selectedSet: LiveSet? {
        guard let selectedSetID else { return sets.first }
        return sets.first { $0.id == selectedSetID }
    }

    var orderedSongs: [SongMetadata] {
        guard let selectedSet else { return songs }
        return selectedSet.songs.compactMap { songID in
            songs.first { $0.id == songID }
        }
    }

    var selectedSong: SongMetadata? {
        guard let selectedSongID else { return orderedSongs.first }
        return songs.first { $0.id == selectedSongID }
    }

    func selectSong(_ song: SongMetadata) {
        selectedSongID = song.id
    }

    func deleteSong(_ song: SongMetadata) {
        do {
            try FileManager.default.removeItem(at: songFolderURL(for: song.id))

            songs.removeAll { $0.id == song.id }
            for index in sets.indices {
                sets[index].songs.removeAll { $0 == song.id }
                try saveSet(sets[index])
            }

            if selectedSongID == song.id {
                selectedSongID = orderedSongs.first?.id
            }
            errorMessage = nil
        } catch {
            errorMessage = "Could not delete \(song.name): \(error.localizedDescription)"
        }
    }

    func createSong(name: String, author: String, bpm: Int, key: String, trackFiles: [URL]) async {
        isCreatingSong = true
        creationStatus = "Copying audio and preparing waveform…"
        errorMessage = nil

        let request = SongImportRequest(name: name,
                                        author: author,
                                        bpm: bpm,
                                        key: key,
                                        trackFiles: trackFiles,
                                        rootURL: rootURL)

        do {
            let song = try await Task.detached(priority: .userInitiated) {
                try SongImporter.importSong(request)
            }.value

            songs.append(song)
            appendSongToDefaultSet(song.id)
            selectedSongID = song.id
            creationStatus = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            creationStatus = nil
        }

        isCreatingSong = false
    }

    func loadWaveform(for song: SongMetadata) -> WaveformPeaks? {
        guard let waveform = song.waveform else { return nil }
        let url = songFolderURL(for: song.id).appendingPathComponent(waveform)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WaveformPeaks.self, from: data)
    }

    func fileURL(for track: SongTrack, in song: SongMetadata) -> URL {
        songFolderURL(for: song.id).appendingPathComponent(track.file)
    }

    func songFolderURL(for songID: UUID) -> URL {
        rootURL.appendingPathComponent("Songs", isDirectory: true).appendingPathComponent(songID.uuidString, isDirectory: true)
    }

    private func bootstrapLibrary() {
        try? FileManager.default.createDirectory(at: rootURL.appendingPathComponent("Songs", isDirectory: true), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: rootURL.appendingPathComponent("Sets", isDirectory: true), withIntermediateDirectories: true)
    }

    private func loadLibrary() {
        let songsURL = rootURL.appendingPathComponent("Songs", isDirectory: true)
        let songFolders = (try? FileManager.default.contentsOfDirectory(at: songsURL, includingPropertiesForKeys: nil)) ?? []
        songs = songFolders.compactMap { folder in
            let songURL = folder.appendingPathComponent("song.json")
            guard let data = try? Data(contentsOf: songURL) else { return nil }
            return try? decoder.decode(SongMetadata.self, from: data)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        loadSets()
        ensureDefaultSetContainsSongs()
        selectedSetID = sets.first?.id
        selectedSongID = orderedSongs.first?.id
    }

    private func loadGuideCueDefinitions() {
        let url = rootURL.appendingPathComponent("guide-cues.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            guideCueDefinitions = []
            guideCuePersistenceAvailable = true
            return
        }

        do {
            let data = try Data(contentsOf: url)
            let decoded = try decoder.decode([GuideCueDefinition].self, from: data)
            guard Set(decoded.map(\.id)).count == decoded.count else {
                throw GuideCueDefinitionError.duplicateID
            }
            var validated: [GuideCueDefinition] = []
            for definition in decoded {
                validated.append(try validatedGuideCueDefinition(definition, against: validated))
            }
            guideCueDefinitions = validated.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            guideCuePersistenceAvailable = true
        } catch {
            guideCueDefinitions = []
            guideCuePersistenceAvailable = false
            errorMessage = "Could not load custom Guide cues: \(error.localizedDescription)"
        }
    }

    func saveGuideCueDefinition(_ definition: GuideCueDefinition) throws {
        guard guideCuePersistenceAvailable else {
            throw GuideCueDefinitionError.persistenceUnavailable
        }
        let existing = guideCueDefinitions.filter { $0.id != definition.id }
        let normalized = try validatedGuideCueDefinition(definition, against: existing)
        var updated = existing
        updated.append(normalized)
        updated.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        try saveGuideCueDefinitions(updated)
        guideCueDefinitions = updated
    }

    private func validatedGuideCueDefinition(
        _ definition: GuideCueDefinition,
        against existingDefinitions: [GuideCueDefinition]
    ) throws -> GuideCueDefinition {
        let title = definition.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleKey = normalizedGuideCueText(title)
        guard !titleKey.isEmpty else { throw GuideCueDefinitionError.emptyTitle }

        var seenAliases = Set<String>()
        let aliases = definition.aliases.compactMap { alias -> String? in
            let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalizedGuideCueText(trimmed)
            guard !key.isEmpty else { return nil }
            guard seenAliases.insert(key).inserted else { return nil }
            return trimmed
        }
        guard !aliases.isEmpty else { throw GuideCueDefinitionError.emptyAliases }

        guard !existingDefinitions.contains(where: {
            normalizedGuideCueText($0.title) == titleKey
        }) else {
            throw GuideCueDefinitionError.duplicateTitle(title)
        }

        if let builtIn = GuideCueParser.builtInMatch(prefixing: title),
           !builtIn.isExact || normalizedGuideCueText(builtIn.title) != titleKey {
            throw GuideCueDefinitionError.builtInAliasConflict(title, builtIn.title)
        }

        let otherCustomPhrases = existingDefinitions
            .flatMap { [$0.title] + $0.aliases }
            .map(normalizedGuideCueText)
        guard !otherCustomPhrases.contains(titleKey) else {
            throw GuideCueDefinitionError.duplicateAlias(title)
        }

        for alias in aliases {
            let aliasKey = normalizedGuideCueText(alias)
            if let builtIn = GuideCueParser.builtInMatch(prefixing: alias),
               !builtIn.isExact || normalizedGuideCueText(builtIn.title) != titleKey {
                throw GuideCueDefinitionError.builtInAliasConflict(alias, builtIn.title)
            }
            guard !otherCustomPhrases.contains(aliasKey) else {
                throw GuideCueDefinitionError.duplicateAlias(alias)
            }
        }

        return GuideCueDefinition(id: definition.id, title: title, aliases: aliases)
    }

    func deleteGuideCueDefinition(_ definition: GuideCueDefinition) throws {
        guard guideCuePersistenceAvailable else {
            throw GuideCueDefinitionError.persistenceUnavailable
        }
        let updated = guideCueDefinitions.filter { $0.id != definition.id }
        try saveGuideCueDefinitions(updated)
        guideCueDefinitions = updated
    }

    private func saveGuideCueDefinitions(_ definitions: [GuideCueDefinition]) throws {
        let data = try encoder.encode(definitions)
        try data.write(to: rootURL.appendingPathComponent("guide-cues.json"), options: .atomic)
    }

    private func normalizedGuideCueText(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    }

    private func loadSets() {
        let setsURL = rootURL.appendingPathComponent("Sets", isDirectory: true)
        let setFolders = (try? FileManager.default.contentsOfDirectory(at: setsURL, includingPropertiesForKeys: nil)) ?? []
        sets = setFolders.compactMap { folder in
            let setURL = folder.appendingPathComponent("set.json")
            guard let data = try? Data(contentsOf: setURL) else { return nil }
            return try? decoder.decode(LiveSet.self, from: data)
        }

        if sets.isEmpty {
            let defaultSet = LiveSet(name: "Live Set", songs: songs.map(\.id))
            sets = [defaultSet]
            try? saveSet(defaultSet)
        }
    }

    private func appendSongToDefaultSet(_ songID: UUID) {
        if sets.isEmpty {
            sets = [LiveSet(name: "Live Set")]
        }
        guard var set = sets.first else { return }
        if !set.songs.contains(songID) {
            set.songs.append(songID)
        }
        sets[0] = set
        selectedSetID = set.id
        try? saveSet(set)
    }

    private func ensureDefaultSetContainsSongs() {
        guard !sets.isEmpty else { return }
        var set = sets[0]
        var changed = false
        for song in songs where !set.songs.contains(song.id) {
            set.songs.append(song.id)
            changed = true
        }
        sets[0] = set
        if changed {
            try? saveSet(set)
        }
    }

    func updateSections(for songID: UUID, sections: [SongSection]) throws {
        guard let index = songs.firstIndex(where: { $0.id == songID }) else {
            throw SectionValidationError.songNotFound
        }

        let song = songs[index]
        let secondsPerBeat = 60.0 / Double(max(1, song.bpm))
        let sourceDuration = song.tracks.map(\.duration).max() ?? 0
        let totalBeats = Int((sourceDuration / secondsPerBeat).rounded(.down))
        var sectionIDs = Set<UUID>()

        for section in sections {
            guard sectionIDs.insert(section.id).inserted else { throw SectionValidationError.duplicateID }
            guard !section.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SectionValidationError.emptyTitle
            }
            guard section.startBeat >= 0 else { throw SectionValidationError.invalidStart(section.title) }
            guard section.lengthBeats > 0 else { throw SectionValidationError.invalidLength(section.title) }
            let (endBeat, overflow) = section.startBeat.addingReportingOverflow(section.lengthBeats)
            guard !overflow, endBeat <= totalBeats else {
                throw SectionValidationError.exceedsSongDuration(section.title)
            }
        }

        let sorted = sections.sorted { $0.startBeat < $1.startBeat }
        if sorted.count > 1 {
            for i in 1..<sorted.count {
                let prev = sorted[i - 1]
                let curr = sorted[i]
                guard curr.startBeat >= prev.startBeat + prev.lengthBeats else {
                    throw SectionValidationError.overlap(prev.title, curr.title)
                }
            }
        }

        var updatedSong = songs[index]
        updatedSong.sections = sorted
        try saveSong(updatedSong)
        songs[index] = updatedSong
    }

    func proposeSectionsFromGuide(
        for songID: UUID,
        guideTrackID: UUID,
        language: GuideLanguage,
        countOffBars: GuideCountOffBars,
        progress: @escaping @Sendable (GuideAnalysisStage) async -> Void
    ) async throws -> GuideSectionProposal {
        guard let song = songs.first(where: { $0.id == songID }) else {
            throw GuideSectionWorkflowError.songNotFound
        }
        guard let guideTrack = song.tracks.first(where: { $0.id == guideTrackID }) else {
            throw GuideSectionWorkflowError.trackNotFound
        }

        let request = GuideSectionAnalysisRequest(
            songID: song.id,
            guideTrackID: guideTrack.id,
            baselineSections: song.sections,
            audioURL: fileURL(for: guideTrack, in: song),
            bpm: song.bpm,
            sourceDuration: song.tracks.map(\.duration).max() ?? guideTrack.duration,
            language: language,
            countOffBars: countOffBars,
            customCueDefinitions: guideCueDefinitions
        )
        return try await GuideSectionAnalyzer.analyze(request, progress: progress)
    }

    func applyGuideSectionProposal(
        _ proposal: GuideSectionProposal,
        including candidateIDs: Set<String>,
        mode: GuideSectionApplyMode
    ) throws {
        guard let song = songs.first(where: { $0.id == proposal.songID }) else {
            throw GuideSectionWorkflowError.songNotFound
        }
        guard song.tracks.contains(where: { $0.id == proposal.guideTrackID }) else {
            throw GuideSectionWorkflowError.trackNotFound
        }
        guard song.sections == proposal.baselineSections else {
            throw GuideSectionWorkflowError.staleProposal
        }
        if !song.sections.isEmpty, mode != .replaceExisting {
            throw GuideSectionWorkflowError.replacementConfirmationRequired
        }

        let sections = proposal.sections(including: candidateIDs)
        guard !sections.isEmpty else { throw GuideSectionWorkflowError.noSelectedSections }
        try updateSections(for: proposal.songID, sections: sections)
    }

    func updatePlaybackSettings(for songID: UUID, playbackBPM: Int, transposeSemitones: Int) throws {
        guard (1...300).contains(playbackBPM) else {
            throw PlaybackSettingsValidationError.invalidBPM
        }
        guard (-12...12).contains(transposeSemitones) else {
            throw PlaybackSettingsValidationError.invalidTranspose
        }
        guard let index = songs.firstIndex(where: { $0.id == songID }) else {
            throw PlaybackSettingsValidationError.songNotFound
        }

        var updatedSong = songs[index]
        updatedSong.playbackBPM = playbackBPM == updatedSong.bpm ? nil : playbackBPM
        updatedSong.transposeSemitones = transposeSemitones == 0 ? nil : transposeSemitones
        try saveSong(updatedSong)
        songs[index] = updatedSong
    }

    func updateTrackGroups(for songID: UUID, groups: [TrackGroup]) throws {
        guard let index = songs.firstIndex(where: { $0.id == songID }) else {
            throw TrackGroupValidationError.songNotFound
        }

        let trackIDs = Set(songs[index].tracks.map(\.id))
        var assignedTrackIDs = Set<UUID>()
        var groupIDs = Set<UUID>()
        for group in groups {
            guard groupIDs.insert(group.id).inserted else {
                throw TrackGroupValidationError.duplicateGroupID
            }
            guard !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TrackGroupValidationError.emptyName
            }
            guard group.output.isStructurallyValid else {
                throw TrackGroupValidationError.invalidOutput
            }
            for trackID in group.trackIDs {
                guard trackIDs.contains(trackID) else { throw TrackGroupValidationError.unknownTrack }
                guard assignedTrackIDs.insert(trackID).inserted else {
                    throw TrackGroupValidationError.trackInMultipleGroups
                }
            }
        }

        var updatedSong = songs[index]
        updatedSong.trackGroups = groups
        try saveSong(updatedSong)
        songs[index] = updatedSong
    }

    func updateTrackFamilyOverride(for songID: UUID, trackID: UUID, family: TrackFamily?) throws {
        guard let index = songs.firstIndex(where: { $0.id == songID }) else {
            throw TrackFamilyOverrideValidationError.songNotFound
        }
        guard songs[index].tracks.contains(where: { $0.id == trackID }) else {
            throw TrackFamilyOverrideValidationError.unknownTrack
        }

        var updatedSong = songs[index]
        updatedSong.trackFamilyOverrides.removeAll { $0.trackID == trackID }
        if let family {
            updatedSong.trackFamilyOverrides.append(TrackFamilyOverride(trackID: trackID, family: family))
        }
        try saveSong(updatedSong)
        songs[index] = updatedSong
    }

    private func saveSong(_ song: SongMetadata) throws {
        let data = try encoder.encode(song)
        try data.write(to: songFolderURL(for: song.id).appendingPathComponent("song.json"), options: .atomic)
    }

    private func saveSet(_ set: LiveSet) throws {
        let setURL = rootURL.appendingPathComponent("Sets", isDirectory: true).appendingPathComponent(set.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: setURL, withIntermediateDirectories: true)
        let data = try encoder.encode(set)
        try data.write(to: setURL.appendingPathComponent("set.json"), options: .atomic)
    }

}

enum SectionValidationError: LocalizedError {
    case invalidStart(String)
    case invalidLength(String)
    case duplicateID
    case emptyTitle
    case exceedsSongDuration(String)
    case overlap(String, String)
    case songNotFound

    var errorDescription: String? {
        switch self {
        case .invalidStart(let t): return "Section \"\(t)\" start must be ≥ 0."
        case .invalidLength(let t): return "Section \"\(t)\" must have a positive length."
        case .duplicateID: return "Section IDs must be unique."
        case .emptyTitle: return "Section titles cannot be empty."
        case .exceedsSongDuration(let t): return "Section \"\(t)\" exceeds the song duration."
        case .overlap(let a, let b): return "Sections \"\(a)\" and \"\(b)\" overlap."
        case .songNotFound: return "Song not found."
        }
    }
}

enum GuideSectionWorkflowError: LocalizedError {
    case songNotFound
    case trackNotFound
    case staleProposal
    case noSelectedSections
    case replacementConfirmationRequired

    var errorDescription: String? {
        switch self {
        case .songNotFound: "Song not found."
        case .trackNotFound: "The selected Guide track is no longer available."
        case .staleProposal: "Sections changed during analysis. Analyze the Guide again before replacing them."
        case .noSelectedSections: "Select at least one proposed section."
        case .replacementConfirmationRequired: "Confirm replacement before overwriting existing sections."
        }
    }
}

enum GuideCueDefinitionError: LocalizedError {
    case persistenceUnavailable
    case duplicateID
    case emptyTitle
    case emptyAliases
    case duplicateTitle(String)
    case duplicateAlias(String)
    case builtInAliasConflict(String, String)

    var errorDescription: String? {
        switch self {
        case .persistenceUnavailable:
            "Custom cues cannot be changed until guide-cues.json is repaired or removed and the app is restarted."
        case .duplicateID: "Custom cue IDs must be unique."
        case .emptyTitle: "Enter a section name."
        case .emptyAliases: "Enter at least one spoken alias."
        case .duplicateTitle(let title): "A custom cue named \"\(title)\" already exists."
        case .duplicateAlias(let alias): "The alias \"\(alias)\" is already assigned to another custom cue."
        case .builtInAliasConflict(let alias, let title):
            "The alias \"\(alias)\" already identifies the built-in \"\(title)\" section."
        }
    }
}

enum GuideSectionApplyMode {
    case onlyIfEmpty
    case replaceExisting
}

enum PlaybackSettingsValidationError: LocalizedError {
    case invalidBPM
    case invalidTranspose
    case songNotFound

    var errorDescription: String? {
        switch self {
        case .invalidBPM: return "Tempo must be between 1 and 300 BPM."
        case .invalidTranspose: return "Key transposition must be between -12 and +12 semitones."
        case .songNotFound: return "Song not found."
        }
    }
}

enum TrackGroupValidationError: LocalizedError {
    case duplicateGroupID
    case emptyName
    case invalidOutput
    case unknownTrack
    case trackInMultipleGroups
    case songNotFound

    var errorDescription: String? {
        switch self {
        case .duplicateGroupID: return "Track group IDs must be unique."
        case .emptyName: return "Group name cannot be empty."
        case .invalidOutput: return "Output must be Main, a positive mono channel, or a complete stereo pair such as 1/2 or 3/4."
        case .unknownTrack: return "A group contains a track that is not part of this song."
        case .trackInMultipleGroups: return "A track can belong to only one group."
        case .songNotFound: return "Song not found."
        }
    }
}

enum TrackFamilyOverrideValidationError: LocalizedError {
    case unknownTrack
    case songNotFound

    var errorDescription: String? {
        switch self {
        case .unknownTrack: return "The track is not part of this song."
        case .songNotFound: return "Song not found."
        }
    }
}
