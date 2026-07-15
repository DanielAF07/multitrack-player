import Foundation
import XCTest
@testable import mt_player_native

final class GuideCueParserTests: XCTestCase {
    private let songID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let trackID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    func testShortCountOffStartsMusicAtBarTwo() throws {
        let proposal = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus", at: [2.1]),
        ])

        XCTAssertEqual(proposal.countOffBars, 1)
        XCTAssertEqual(proposal.musicalStartBeat, 4)
        XCTAssertEqual(proposal.candidates.map(\.startBeat), [8])
    }

    func testSparsePrepCountOffStartsMusicAtBarThree() throws {
        let proposal = try parse([
            phrase("one two one two three four", at: [0, 1, 2, 2.5, 3, 3.5]),
            phrase("Coro", at: [4.1]),
        ], countOffBars: .two)

        XCTAssertEqual(proposal.countOffBars, 2)
        XCTAssertEqual(proposal.musicalStartBeat, 8)
        XCTAssertEqual(proposal.candidates.first?.title, "Chorus")
        XCTAssertEqual(proposal.candidates.first?.startBeat, 12)
    }

    func testDirectionOnlyPhrasesDoNotCreateSections() throws {
        let proposal = try parse([
            phrase("uno dos tres cuatro", at: [0, 0.5, 1, 1.5]),
            phrase("Bajar intensidad", at: [2.1, 2.2]),
            phrase("Bajar intensidad en el coro", at: [4.1, 4.2, 4.3, 4.4, 4.5]),
        ])

        XCTAssertTrue(proposal.candidates.isEmpty)
        XCTAssertEqual(proposal.ignoredPhrases.count, 2)
    }

    func testStructuralPhraseHeadSurvivesTrailingDirection() throws {
        let proposal = try parse([
            phrase("uno dos tres cuatro", at: [0, 0.5, 1, 1.5]),
            phrase("Coro bajar intensidad", at: [2.1, 2.2, 2.3]),
        ])

        XCTAssertEqual(proposal.candidates.first?.title, "Chorus")
        XCTAssertEqual(proposal.candidates.first?.startBeat, 8)
    }

    func testMetricalCountdownIsNotAnOccurrenceNumber() throws {
        let proposal = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus two three four", at: [2, 2.5, 3, 3.5]),
            phrase("Verse two", at: [4, 4.1]),
        ])

        XCTAssertEqual(proposal.candidates.map(\.title), ["Chorus", "Verse 2"])
        XCTAssertEqual(proposal.candidates.map(\.startBeat), [8, 12])
    }

    func testConflictingLabelsAtOneBoundaryAreRejected() throws {
        let proposal = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus", at: [2.1]),
            phrase("Verse", at: [2.3]),
        ])

        XCTAssertTrue(proposal.candidates.isEmpty)
        XCTAssertTrue(proposal.warnings.contains { $0.contains("Multiple section names") })
    }

    func testOnlyHighConfidenceCuesAreRecommended() throws {
        let proposal = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5], confidence: 0.95),
            phrase("Chorus", at: [2.1], confidence: 0.7),
            phrase("Verse", at: [4.1], confidence: 0.9),
        ])

        XCTAssertEqual(proposal.candidates.map(\.isRecommended), [false, true])
    }

    func testSoloDirectionIsIgnoredButStandaloneSoloIsAccepted() throws {
        let proposal = try parse([
            phrase("uno dos tres cuatro", at: [0, 0.5, 1, 1.5]),
            phrase("Solo voces", at: [2.1, 2.2]),
            phrase("Solo", at: [4.1]),
        ])

        XCTAssertEqual(proposal.candidates.map(\.title), ["Solo"])
        XCTAssertEqual(proposal.candidates.map(\.startBeat), [12])
        XCTAssertTrue(proposal.ignoredPhrases.contains { $0.text == "Solo voces" })
    }

    func testInterludeTagAndFinalAreStructuralCues() throws {
        let proposal = try parse([
            phrase("Interludio", at: [2.1]),
            phrase("Tag", at: [4.1]),
            phrase("Final", at: [6.1]),
        ])

        XCTAssertEqual(proposal.candidates.map(\.title), ["Interlude", "Tag", "Ending"])
        XCTAssertEqual(proposal.candidates.map(\.startBeat), [8, 12, 16])
    }

    func testFinalAfterAnotherSectionNameDoesNotCreateAConflict() throws {
        let proposal = try parse([
            phrase("Coro final", at: [2.1, 2.2]),
        ])

        XCTAssertEqual(proposal.candidates.map(\.title), ["Chorus"])
    }

    func testCustomCueTitleAndAliasesAreDetected() throws {
        let customCue = GuideCueDefinition(
            title: "Vamp",
            aliases: ["Subida libre", "Open vamp"]
        )
        let proposal = try parse([
            phrase("Subida libre", at: [2.1, 2.2]),
            phrase("Open vamp", at: [4.1, 4.2]),
        ], customCueDefinitions: [customCue])

        XCTAssertEqual(proposal.candidates.map(\.title), ["Vamp", "Vamp"])
        XCTAssertEqual(proposal.candidates.map(\.startBeat), [8, 12])
    }

    func testCustomCuesExpandSpeechContextWithoutDuplicates() {
        let customCue = GuideCueDefinition(
            title: "Vamp",
            aliases: ["Subida libre", "Vamp"]
        )

        let phrases = GuideCueParser.contextualPhrases(customCueDefinitions: [customCue])

        XCTAssertTrue(phrases.contains("Vamp"))
        XCTAssertTrue(phrases.contains("Subida libre"))
        XCTAssertEqual(phrases.filter { $0.caseInsensitiveCompare("Vamp") == .orderedSame }.count, 1)
    }

    func testTranscribedNumbersDoNotOverrideManualCountOff() throws {
        let proposal = try parse([
            phrase("one two one two three four", at: [0, 0.5, 2, 2.5, 3, 3.5]),
        ])

        XCTAssertEqual(proposal.countOffBars, 1)
        XCTAssertEqual(proposal.musicalStartBeat, 4)
    }

    func testTwoBarSelectionDoesNotRequireCountOffTranscript() throws {
        let proposal = try parse([
            phrase("Coro", at: [4.1]),
        ], countOffBars: .two)

        XCTAssertEqual(proposal.countOffBars, 2)
        XCTAssertEqual(proposal.musicalStartBeat, 8)
        XCTAssertEqual(proposal.candidates.first?.startBeat, 12)
    }

    func testSelectedCountOffBecomesAPersistedSection() throws {
        let oneBar = try parse([], countOffBars: .one)
        let twoBars = try parse([], countOffBars: .two)

        XCTAssertEqual(oneBar.sections(including: []).map(\.title), ["Count-Off"])
        XCTAssertEqual(oneBar.sections(including: []).first?.lengthBeats, 4)
        XCTAssertEqual(twoBars.sections(including: []).map(\.title), ["Count-Off"])
        XCTAssertEqual(twoBars.sections(including: []).first?.lengthBeats, 8)
    }

    func testCueTimesNearABarBoundarySnapConsistently() throws {
        for cueTime in [1.95, 2.0, 2.05] {
            let proposal = try parse([
                phrase("one two three four", at: [0, 0.5, 1, 1.5]),
                phrase("Chorus", at: [cueTime]),
            ])
            XCTAssertEqual(proposal.candidates.first?.startBeat, 8)
        }
    }

    func testCueBoundaryToleranceHasAnExplicitEdge() throws {
        let secondsPerBeat = 0.5
        let insideTolerance = (4.0 - 0.199) * secondsPerBeat
        let outsideTolerance = (4.0 - 0.201) * secondsPerBeat

        let inside = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus", at: [insideTolerance]),
        ])
        let outside = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus", at: [outsideTolerance]),
        ])

        XCTAssertEqual(inside.candidates.first?.startBeat, 8)
        XCTAssertEqual(outside.candidates.first?.startBeat, 4)
    }

    func testParsingUsesSourceBPMAcrossTempoRange() throws {
        for bpm in [60, 120, 300] {
            let secondsPerBeat = 60.0 / Double(bpm)
            let proposal = try parse([
                phrase("one two three four", at: [0, 1, 2, 3].map { Double($0) * secondsPerBeat }),
                phrase("Chorus", at: [4.1 * secondsPerBeat]),
            ], bpm: bpm)
            XCTAssertEqual(proposal.candidates.first?.startBeat, 8)
        }
    }

    func testFractionalDurationEndsAtLastCompleteBeat() throws {
        let proposal = try parse([
            phrase("one two three four", at: [0, 0.5, 1, 1.5]),
            phrase("Chorus", at: [2.1]),
        ], sourceDuration: 10.49)

        XCTAssertEqual(proposal.totalBeats, 20)
        let sections = proposal.sections(including: Set(proposal.candidates.map(\.id)))
        XCTAssertEqual(sections.map(\.title), ["Count-Off", "Chorus"])
        XCTAssertEqual(sections[1].startBeat, 8)
        XCTAssertEqual(sections[1].lengthBeats, 12)
    }

    func testCueLocationConvertsFromSourceToPlaybackTime() {
        XCTAssertEqual(
            GuideSectionTiming.outputTime(forSourceTime: 10, sourceBPM: 120, playbackBPM: 60),
            20
        )
        XCTAssertEqual(
            GuideSectionTiming.outputTime(forSourceTime: 10, sourceBPM: 120, playbackBPM: 240),
            5
        )
    }

    private func parse(
        _ phrases: [GuideTranscriptPhrase],
        bpm: Int = 120,
        sourceDuration: TimeInterval = 20,
        countOffBars: GuideCountOffBars = .one,
        customCueDefinitions: [GuideCueDefinition] = []
    ) throws -> GuideSectionProposal {
        try GuideCueParser.parse(GuideCueParsingRequest(
            songID: songID,
            guideTrackID: trackID,
            baselineSections: [],
            language: .english,
            countOffBars: countOffBars,
            customCueDefinitions: customCueDefinitions,
            phrases: phrases,
            bpm: bpm,
            sourceDuration: sourceDuration
        ))
    }

    private func phrase(
        _ text: String,
        at times: [TimeInterval],
        confidence: Double = 0.95
    ) -> GuideTranscriptPhrase {
        let words = text.split(separator: " ").map(String.init)
        let tokens = zip(words, times).map { word, time in
            GuideTranscriptToken(text: word, startTime: time, confidence: confidence)
        }
        return GuideTranscriptPhrase(text: text, tokens: tokens)
    }
}
