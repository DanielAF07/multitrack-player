import AVFoundation
import CoreMedia
import Foundation
import Speech

nonisolated struct GuideSectionAnalysisRequest: Sendable {
    let songID: UUID
    let guideTrackID: UUID
    let baselineSections: [SongSection]
    let audioURL: URL
    let bpm: Int
    let sourceDuration: TimeInterval
    let language: GuideLanguage
    let countOffBars: GuideCountOffBars
    let customCueDefinitions: [GuideCueDefinition]
}

nonisolated enum GuideSectionAnalyzerError: LocalizedError {
    case unsupportedLocale(String)
    case unavailableAssets
    case emptyTranscript

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let locale):
            "Speech recognition is unavailable for \(locale)."
        case .unavailableAssets:
            "The speech model required for this Guide is unavailable."
        case .emptyTranscript:
            "No speech was recognized in the selected Guide track."
        }
    }
}

nonisolated enum GuideSectionAnalyzer {
    static func analyze(
        _ request: GuideSectionAnalysisRequest,
        progress: @escaping @Sendable (GuideAnalysisStage) async -> Void
    ) async throws -> GuideSectionProposal {
        try Task.checkCancellation()
        await progress(.preparingAssets)

        let requestedLocale = Locale(identifier: request.language.localeIdentifier)
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            throw GuideSectionAnalyzerError.unsupportedLocale(request.language.title)
        }
        try Task.checkCancellation()

        let transcriber = DictationTranscriber(
            locale: locale,
            contentHints: [.shortForm],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.alternativeTranscriptions, .frequentFinalization],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        let modules: [any SpeechModule] = [transcriber]

        guard await AssetInventory.status(forModules: modules) != .unsupported else {
            throw GuideSectionAnalyzerError.unavailableAssets
        }
        try Task.checkCancellation()
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await installation.downloadAndInstall()
        }

        try Task.checkCancellation()
        let audioFile = try AVAudioFile(forReading: request.audioURL)
        let context = AnalysisContext()
        context.contextualStrings[.general] = GuideCueParser.contextualPhrases(
            customCueDefinitions: request.customCueDefinitions
        )
        let analyzer = SpeechAnalyzer(
            modules: modules,
            options: SpeechAnalyzer.Options(priority: .utility, modelRetention: .whileInUse)
        )
        try await analyzer.setContext(context)

        let resultTask = Task<[GuideTranscriptPhrase], Error> {
            var phrases: [GuideTranscriptPhrase] = []
            for try await result in transcriber.results where result.isFinal {
                try Task.checkCancellation()
                if let phrase = transcriptPhrase(from: result) {
                    phrases.append(phrase)
                }
            }
            return phrases
        }

        return try await withTaskCancellationHandler {
            do {
                await progress(.analyzing)
                try await analyzer.start(inputAudioFile: audioFile, finishAfterFile: true)
                let phrases = try await resultTask.value
                guard !phrases.isEmpty else { throw GuideSectionAnalyzerError.emptyTranscript }

                await progress(.parsing)
                return try GuideCueParser.parse(GuideCueParsingRequest(
                    songID: request.songID,
                    guideTrackID: request.guideTrackID,
                    baselineSections: request.baselineSections,
                    language: request.language,
                    countOffBars: request.countOffBars,
                    customCueDefinitions: request.customCueDefinitions,
                    phrases: phrases,
                    bpm: request.bpm,
                    sourceDuration: request.sourceDuration
                ))
            } catch {
                resultTask.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            resultTask.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func transcriptPhrase(
        from result: DictationTranscriber.Result
    ) -> GuideTranscriptPhrase? {
        let attributedText = result.text
        let phraseText = String(attributedText.characters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phraseText.isEmpty else { return nil }

        var tokens: [GuideTranscriptToken] = []
        for run in attributedText.runs {
            let text = String(attributedText[run.range].characters)
            let words = text
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            guard !words.isEmpty else { continue }

            let timeRange = run.audioTimeRange ?? result.range
            let rawStart = CMTimeGetSeconds(timeRange.start)
            let rawDuration = CMTimeGetSeconds(timeRange.duration)
            let start = rawStart.isFinite ? max(0, rawStart) : 0
            let duration = rawDuration.isFinite ? max(0, rawDuration) : 0
            let wordDuration = words.isEmpty ? 0 : duration / Double(words.count)

            for (index, word) in words.enumerated() {
                tokens.append(GuideTranscriptToken(
                    text: word,
                    startTime: start + Double(index) * wordDuration,
                    confidence: run.transcriptionConfidence
                ))
            }
        }

        if tokens.isEmpty {
            let words = phraseText
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            let rawStart = CMTimeGetSeconds(result.range.start)
            let rawDuration = CMTimeGetSeconds(result.range.duration)
            let start = rawStart.isFinite ? max(0, rawStart) : 0
            let duration = rawDuration.isFinite ? max(0, rawDuration) : 0
            let wordDuration = words.isEmpty ? 0 : duration / Double(words.count)
            tokens = words.enumerated().map { index, word in
                GuideTranscriptToken(
                    text: word,
                    startTime: start + Double(index) * wordDuration,
                    confidence: nil
                )
            }
        }

        guard !tokens.isEmpty else { return nil }
        return GuideTranscriptPhrase(text: phraseText, tokens: tokens)
    }
}
