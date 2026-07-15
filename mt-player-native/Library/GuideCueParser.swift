import Foundation

nonisolated enum GuideLanguage: String, CaseIterable, Identifiable, Sendable {
    case english
    case spanish

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english: "English"
        case .spanish: "Español"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .english: "en-US"
        case .spanish: "es-MX"
        }
    }
}

nonisolated enum GuideCountOffBars: Int, CaseIterable, Identifiable, Sendable {
    case one = 1
    case two = 2

    var id: Int { rawValue }
    var title: String { rawValue == 1 ? "1 bar" : "2 bars" }
}

nonisolated enum GuideSectionMeter {
    static let beatsPerBar = 4
}

nonisolated enum GuideSectionTiming {
    static func outputTime(
        forSourceTime sourceTime: TimeInterval,
        sourceBPM: Int,
        playbackBPM: Int
    ) -> TimeInterval {
        let tempoRate = Double(max(1, playbackBPM)) / Double(max(1, sourceBPM))
        return sourceTime / tempoRate
    }
}

nonisolated enum GuideAnalysisStage: String, Sendable {
    case preparingAssets = "Preparing speech model..."
    case analyzing = "Analyzing Guide..."
    case parsing = "Finding sections..."
}

nonisolated struct GuideTranscriptToken: Equatable, Sendable {
    let text: String
    let startTime: TimeInterval
    let confidence: Double?
}

nonisolated struct GuideTranscriptPhrase: Equatable, Sendable {
    let text: String
    let tokens: [GuideTranscriptToken]

    var startTime: TimeInterval { tokens.first?.startTime ?? 0 }
}

nonisolated struct GuideCueParsingRequest: Sendable {
    let songID: UUID
    let guideTrackID: UUID
    let baselineSections: [SongSection]
    let language: GuideLanguage
    let countOffBars: GuideCountOffBars
    let customCueDefinitions: [GuideCueDefinition]
    let phrases: [GuideTranscriptPhrase]
    let bpm: Int
    let sourceDuration: TimeInterval
}

nonisolated struct GuideSectionCandidate: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let startBeat: Int
    let cueTime: TimeInterval
    let cueText: String
    let confidence: Double
    let isRecommended: Bool

    var startBar: Int { startBeat / GuideSectionMeter.beatsPerBar + 1 }
}

nonisolated struct GuideIgnoredPhrase: Equatable, Identifiable, Sendable {
    let id: String
    let time: TimeInterval
    let text: String
    let reason: String
}

nonisolated struct GuideSectionProposal: Equatable, Sendable {
    let songID: UUID
    let guideTrackID: UUID
    let baselineSections: [SongSection]
    let language: GuideLanguage
    let countOffBars: Int
    let musicalStartBeat: Int
    let totalBeats: Int
    let candidates: [GuideSectionCandidate]
    let ignoredPhrases: [GuideIgnoredPhrase]
    let warnings: [String]

    var musicalStartBar: Int { musicalStartBeat / GuideSectionMeter.beatsPerBar + 1 }

    func sections(including candidateIDs: Set<String>) -> [SongSection] {
        let selected = candidates
            .filter { candidateIDs.contains($0.id) }
            .sorted { $0.startBeat < $1.startBeat }

        let detectedSections: [SongSection] = selected.enumerated().compactMap { index, candidate in
            let endBeat = index + 1 < selected.count ? selected[index + 1].startBeat : totalBeats
            guard endBeat > candidate.startBeat else { return nil }
            return SongSection(
                title: candidate.title,
                startBeat: candidate.startBeat,
                lengthBeats: endBeat - candidate.startBeat
            )
        }
        let countOff = SongSection(
            title: "Count-Off",
            startBeat: 0,
            lengthBeats: musicalStartBeat
        )
        return [countOff] + detectedSections
    }
}

nonisolated enum GuideCueParserError: LocalizedError {
    case songTooShort

    var errorDescription: String? {
        switch self {
        case .songTooShort:
            "The song is too short to create sections."
        }
    }
}

nonisolated enum GuideCueParser {
    private enum Policy {
        static let beatsPerBar = GuideSectionMeter.beatsPerBar
        static let countdownTimingTolerance = 0.45
        static let cueBoundaryToleranceBeats = 0.2
        static let fallbackConfidence = 0.7
        static let recommendationConfidence = 0.82
    }

    private struct SectionAlias {
        let title: String
        let words: [String]
    }

    private static let aliases: [SectionAlias] = [
        SectionAlias(title: "Pre-Chorus", words: ["pre", "chorus"]),
        SectionAlias(title: "Pre-Chorus", words: ["pre", "coro"]),
        SectionAlias(title: "Pre-Chorus", words: ["prechorus"]),
        SectionAlias(title: "Pre-Chorus", words: ["precoro"]),
        SectionAlias(title: "Instrumental", words: ["instrumental"]),
        SectionAlias(title: "Interlude", words: ["interludio"]),
        SectionAlias(title: "Interlude", words: ["interlude"]),
        SectionAlias(title: "Intro", words: ["introduction"]),
        SectionAlias(title: "Intro", words: ["introduccion"]),
        SectionAlias(title: "Chorus", words: ["estribillo"]),
        SectionAlias(title: "Verse", words: ["estrofa"]),
        SectionAlias(title: "Bridge", words: ["bridge"]),
        SectionAlias(title: "Bridge", words: ["puente"]),
        SectionAlias(title: "Chorus", words: ["chorus"]),
        SectionAlias(title: "Chorus", words: ["coro"]),
        SectionAlias(title: "Verse", words: ["verse"]),
        SectionAlias(title: "Verse", words: ["verso"]),
        SectionAlias(title: "Intro", words: ["intro"]),
        SectionAlias(title: "Solo", words: ["solo"]),
        SectionAlias(title: "Tag", words: ["tag"]),
        SectionAlias(title: "Outro", words: ["outro"]),
        SectionAlias(title: "Outro", words: ["salida"]),
    ]

    private static let headOnlyAliases: [SectionAlias] = [
        SectionAlias(title: "Ending", words: ["ending"]),
        SectionAlias(title: "Ending", words: ["final"]),
    ]

    private static let builtInContextualPhrases = [
        "Intro", "Introduction", "Introducción", "Verse", "Verso", "Estrofa",
        "Pre-Chorus", "Pre-Coro", "Chorus", "Coro", "Estribillo", "Bridge",
        "Puente", "Solo", "Instrumental", "Interlude", "Interludio", "Tag",
        "Outro", "Salida", "Ending", "Final",
        "one two three four", "uno dos tres cuatro",
    ]

    static func parse(_ request: GuideCueParsingRequest) throws -> GuideSectionProposal {
        let secondsPerBeat = 60.0 / Double(max(1, request.bpm))
        let totalBeats = Int((request.sourceDuration / secondsPerBeat).rounded(.down))
        let musicalStartBeat = request.countOffBars.rawValue * Policy.beatsPerBar
        guard totalBeats >= musicalStartBeat else { throw GuideCueParserError.songTooShort }

        let sortedPhrases = request.phrases.sorted { $0.startTime < $1.startTime }
        let sectionAliases = resolvedAliases(customCueDefinitions: request.customCueDefinitions)
        let parsed = parseCandidates(
            from: sortedPhrases,
            musicalStartBeat: musicalStartBeat,
            secondsPerBeat: secondsPerBeat,
            totalBeats: totalBeats,
            sectionAliases: sectionAliases
        )

        var warnings = parsed.warnings
        if parsed.candidates.isEmpty {
            warnings.append("No structural section cues were recognized.")
        }
        if parsed.candidates.first.map({ $0.startBeat > musicalStartBeat }) == true {
            warnings.append("No named section covers the first musical bars.")
        }

        return GuideSectionProposal(
            songID: request.songID,
            guideTrackID: request.guideTrackID,
            baselineSections: request.baselineSections,
            language: request.language,
            countOffBars: request.countOffBars.rawValue,
            musicalStartBeat: musicalStartBeat,
            totalBeats: totalBeats,
            candidates: parsed.candidates,
            ignoredPhrases: parsed.ignored,
            warnings: warnings
        )
    }

    private static func parseCandidates(
        from phrases: [GuideTranscriptPhrase],
        musicalStartBeat: Int,
        secondsPerBeat: TimeInterval,
        totalBeats: Int,
        sectionAliases: [SectionAlias]
    ) -> (candidates: [GuideSectionCandidate], ignored: [GuideIgnoredPhrase], warnings: [String]) {
        let secondsPerBar = secondsPerBeat * Double(Policy.beatsPerBar)
        var candidates: [GuideSectionCandidate] = []
        var ignored: [GuideIgnoredPhrase] = []
        var warnings: [String] = []

        for (phraseIndex, phrase) in phrases.enumerated() {
            let normalizedTokens = phrase.tokens.map { normalize($0.text) }.filter { !$0.isEmpty }
            guard !normalizedTokens.isEmpty, !normalizedTokens.allSatisfy({ numberValue($0) != nil }) else { continue }

            guard let leadingAlias = alias(at: 0, in: normalizedTokens, aliases: sectionAliases) else {
                let referencesSection = normalizedTokens.indices.dropFirst().contains {
                    alias(at: $0, in: normalizedTokens, aliases: sectionAliases) != nil
                }
                ignored.append(GuideIgnoredPhrase(
                    id: "ignored-\(phraseIndex)",
                    time: phrase.startTime,
                    text: phrase.text,
                    reason: referencesSection
                        ? "References a section but does not announce one."
                        : "Performance direction or unrecognized cue."
                ))
                continue
            }

            let consumed = leadingAlias.words.count
            if leadingAlias.title == "Solo",
               normalizedTokens.dropFirst(consumed).contains(where: { numberValue($0) == nil }) {
                ignored.append(GuideIgnoredPhrase(
                    id: "ignored-\(phraseIndex)",
                    time: phrase.startTime,
                    text: phrase.text,
                    reason: "Ambiguous Solo direction; only standalone or numbered Solo cues are accepted."
                ))
                continue
            }
            if normalizedTokens.indices.dropFirst(consumed).contains(where: {
                alias(at: $0, in: normalizedTokens, aliases: sectionAliases) != nil
            }) {
                ignored.append(GuideIgnoredPhrase(
                    id: "ignored-\(phraseIndex)",
                    time: phrase.startTime,
                    text: phrase.text,
                    reason: "Contains conflicting section names."
                ))
                warnings.append("Conflicting section cue at \(formatTime(phrase.startTime)) was not selected.")
                continue
            }

            let cueTime = phrase.tokens.first?.startTime ?? phrase.startTime
            let startBeat = sectionStartBeat(
                for: cueTime,
                secondsPerBeat: secondsPerBeat,
                secondsPerBar: secondsPerBar
            )
            guard startBeat >= musicalStartBeat else {
                ignored.append(GuideIgnoredPhrase(
                    id: "ignored-\(phraseIndex)",
                    time: phrase.startTime,
                    text: phrase.text,
                    reason: "Targets a bar before the count-off ends."
                ))
                continue
            }
            guard startBeat < totalBeats else {
                ignored.append(GuideIgnoredPhrase(
                    id: "ignored-\(phraseIndex)",
                    time: phrase.startTime,
                    text: phrase.text,
                    reason: "Targets a bar beyond the song duration."
                ))
                continue
            }

            let occurrence = sectionOccurrence(
                after: consumed,
                normalizedTokens: normalizedTokens,
                tokens: phrase.tokens,
                secondsPerBeat: secondsPerBeat
            )
            let title = occurrence.map { "\(leadingAlias.title) \($0)" } ?? leadingAlias.title
            let cueConfidence = phrase.tokens.prefix(consumed)
                .map { $0.confidence ?? Policy.fallbackConfidence }
                .min() ?? Policy.fallbackConfidence
            let confidence = cueConfidence
            let id = "\(startBeat)-\(normalize(title).replacingOccurrences(of: " ", with: "-"))"

            candidates.append(GuideSectionCandidate(
                id: id,
                title: title,
                startBeat: startBeat,
                cueTime: cueTime,
                cueText: phrase.text,
                confidence: confidence,
                isRecommended: confidence >= Policy.recommendationConfidence
            ))
        }

        let grouped = Dictionary(grouping: candidates, by: \.startBeat)
        candidates = grouped.keys.sorted().compactMap { beat in
            guard let group = grouped[beat] else { return nil }
            let uniqueTitles = Set(group.map(\.title))
            guard uniqueTitles.count == 1 else {
                warnings.append("Multiple section names target Bar \(beat / Policy.beatsPerBar + 1); none were selected.")
                for candidate in group {
                    ignored.append(GuideIgnoredPhrase(
                        id: "conflict-\(candidate.id)",
                        time: candidate.cueTime,
                        text: candidate.cueText,
                        reason: "Conflicts with another section at the same bar."
                    ))
                }
                return nil
            }
            return group.max(by: { $0.confidence < $1.confidence })
        }

        return (candidates, ignored.sorted { $0.time < $1.time }, warnings)
    }

    private static func sectionOccurrence(
        after aliasLength: Int,
        normalizedTokens: [String],
        tokens: [GuideTranscriptToken],
        secondsPerBeat: TimeInterval
    ) -> Int? {
        guard normalizedTokens.indices.contains(aliasLength),
              let number = numberValue(normalizedTokens[aliasLength]),
              number > 0 else { return nil }

        if aliasLength + 2 < normalizedTokens.count,
           Array(normalizedTokens[aliasLength...(aliasLength + 2)]).compactMap(numberValue) == [2, 3, 4],
           aliasLength + 2 < tokens.count {
            let countdownTokens = Array(tokens[aliasLength...(aliasLength + 2)])
            let intervals = zip(countdownTokens, countdownTokens.dropFirst()).map { $1.startTime - $0.startTime }
            if intervals.allSatisfy({
                abs($0 - secondsPerBeat) <= secondsPerBeat * Policy.countdownTimingTolerance
            }) {
                return nil
            }
        }

        return number
    }

    static func contextualPhrases(customCueDefinitions: [GuideCueDefinition]) -> [String] {
        var seen = Set<String>()
        return (builtInContextualPhrases + customCueDefinitions.flatMap { [$0.title] + $0.aliases })
            .filter { phrase in
                let key = normalize(phrase)
                return !key.isEmpty && seen.insert(key).inserted
            }
    }

    static func builtInMatch(prefixing phrase: String) -> (title: String, isExact: Bool)? {
        let words = normalizedWords(phrase)
        guard let alias = (headOnlyAliases + aliases)
            .sorted(by: { $0.words.count > $1.words.count })
            .first(where: { alias in
                guard alias.words.count <= words.count else { return false }
                return Array(words.prefix(alias.words.count)) == alias.words
            }) else {
            return nil
        }
        return (alias.title, alias.words.count == words.count)
    }

    private static func resolvedAliases(
        customCueDefinitions: [GuideCueDefinition]
    ) -> [SectionAlias] {
        let customAliases = customCueDefinitions.flatMap { definition in
            ([definition.title] + definition.aliases).compactMap { phrase -> SectionAlias? in
                let words = normalizedWords(phrase)
                guard !words.isEmpty else { return nil }
                return SectionAlias(title: definition.title, words: words)
            }
        }

        var seen = Set<String>()
        return (aliases + customAliases)
            .filter { seen.insert($0.words.joined(separator: " ")).inserted }
            .sorted { lhs, rhs in lhs.words.count > rhs.words.count }
    }

    private static func alias(
        at index: Int,
        in words: [String],
        aliases: [SectionAlias]
    ) -> SectionAlias? {
        let candidates = index == 0 ? headOnlyAliases + aliases : aliases
        return candidates.first { alias in
            guard index + alias.words.count <= words.count else { return false }
            return Array(words[index..<(index + alias.words.count)]) == alias.words
        }
    }

    private static func sectionStartBeat(
        for cueTime: TimeInterval,
        secondsPerBeat: TimeInterval,
        secondsPerBar: TimeInterval
    ) -> Int {
        let rawBeat = cueTime / secondsPerBeat
        let nearestBoundaryBeat = (rawBeat / Double(Policy.beatsPerBar)).rounded() * Double(Policy.beatsPerBar)
        let alignedCueTime: TimeInterval
        if abs(rawBeat - nearestBoundaryBeat) <= Policy.cueBoundaryToleranceBeats {
            alignedCueTime = nearestBoundaryBeat * secondsPerBeat
        } else {
            alignedCueTime = cueTime
        }
        return (Int(floor(alignedCueTime / secondsPerBar)) + 1) * Policy.beatsPerBar
    }

    private static func normalize(_ text: String) -> String {
        normalizedWords(text).joined(separator: " ")
    }

    private static func normalizedWords(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func numberValue(_ text: String) -> Int? {
        switch normalize(text) {
        case "1", "one", "uno": 1
        case "2", "two", "dos": 2
        case "3", "three", "tres": 3
        case "4", "four", "cuatro": 4
        case "5", "five", "cinco": 5
        case "6", "six", "seis": 6
        case "7", "seven", "siete": 7
        case "8", "eight", "ocho": 8
        case "9", "nine", "nueve": 9
        case "10", "ten", "diez": 10
        default: nil
        }
    }

    private static func formatTime(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
