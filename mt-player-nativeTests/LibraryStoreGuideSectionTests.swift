import Foundation
import XCTest
@testable import mt_player_native

@MainActor
final class LibraryStoreGuideSectionTests: XCTestCase {
    func testApplyingProposalPersistsSelectedSectionRanges() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        let candidate = GuideSectionCandidate(
            id: "4-intro",
            title: "Intro",
            startBeat: 4,
            cueTime: 0,
            cueText: "Intro",
            confidence: 0.95,
            isRecommended: true
        )
        let proposal = GuideSectionProposal(
            songID: fixture.song.id,
            guideTrackID: fixture.song.tracks[0].id,
            baselineSections: [],
            language: .english,
            countOffBars: 1,
            musicalStartBeat: 4,
            totalBeats: 32,
            candidates: [candidate],
            ignoredPhrases: [],
            warnings: []
        )

        try fixture.store.applyGuideSectionProposal(
            proposal,
            including: [candidate.id],
            mode: .onlyIfEmpty
        )

        XCTAssertEqual(fixture.store.songs[0].sections.map(\.title), ["Count-Off", "Intro"])
        XCTAssertEqual(fixture.store.songs[0].sections[0].startBeat, 0)
        XCTAssertEqual(fixture.store.songs[0].sections[0].lengthBeats, 4)
        XCTAssertEqual(fixture.store.songs[0].sections[1].startBeat, 4)
        XCTAssertEqual(fixture.store.songs[0].sections[1].lengthBeats, 28)

        let reloadedStore = LibraryStore(rootURL: fixture.rootURL)
        XCTAssertEqual(reloadedStore.songs[0].sections.map(\.title), ["Count-Off", "Intro"])
        XCTAssertEqual(reloadedStore.songs[0].sections[0].lengthBeats, 4)
    }

    func testStaleProposalCannotOverwriteManualEdits() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        let proposal = GuideSectionProposal(
            songID: fixture.song.id,
            guideTrackID: fixture.song.tracks[0].id,
            baselineSections: [],
            language: .english,
            countOffBars: 1,
            musicalStartBeat: 4,
            totalBeats: 32,
            candidates: [GuideSectionCandidate(
                id: "4-intro",
                title: "Intro",
                startBeat: 4,
                cueTime: 0,
                cueText: "Intro",
                confidence: 0.95,
                isRecommended: true
            )],
            ignoredPhrases: [],
            warnings: []
        )
        try fixture.store.updateSections(
            for: fixture.song.id,
            sections: [SongSection(title: "Manual", startBeat: 4, lengthBeats: 4)]
        )

        XCTAssertThrowsError(
            try fixture.store.applyGuideSectionProposal(
                proposal,
                including: ["4-intro"],
                mode: .onlyIfEmpty
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("changed during analysis"))
        }
    }

    func testRemovingFinalSectionPersistsEmptyArray() throws {
        let existing = SongSection(title: "Intro", startBeat: 4, lengthBeats: 4)
        let fixture = try makeStore(sections: [existing])
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        try fixture.store.updateSections(for: fixture.song.id, sections: [])

        XCTAssertTrue(fixture.store.songs[0].sections.isEmpty)
    }

    func testReplacingExistingSectionsRequiresExplicitMode() throws {
        let existing = SongSection(title: "Manual", startBeat: 4, lengthBeats: 4)
        let fixture = try makeStore(sections: [existing])
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }
        let candidate = GuideSectionCandidate(
            id: "8-chorus",
            title: "Chorus",
            startBeat: 8,
            cueTime: 2,
            cueText: "Chorus",
            confidence: 0.95,
            isRecommended: true
        )
        let proposal = GuideSectionProposal(
            songID: fixture.song.id,
            guideTrackID: fixture.song.tracks[0].id,
            baselineSections: [existing],
            language: .english,
            countOffBars: 1,
            musicalStartBeat: 4,
            totalBeats: 32,
            candidates: [candidate],
            ignoredPhrases: [],
            warnings: []
        )

        XCTAssertThrowsError(
            try fixture.store.applyGuideSectionProposal(
                proposal,
                including: [candidate.id],
                mode: .onlyIfEmpty
            )
        ) { error in
            guard case GuideSectionWorkflowError.replacementConfirmationRequired = error else {
                return XCTFail("Expected replacementConfirmationRequired, got \(error)")
            }
        }
        try fixture.store.applyGuideSectionProposal(
            proposal,
            including: [candidate.id],
            mode: .replaceExisting
        )

        XCTAssertEqual(fixture.store.songs[0].sections.map(\.title), ["Count-Off", "Chorus"])
        let reloadedStore = LibraryStore(rootURL: fixture.rootURL)
        XCTAssertEqual(reloadedStore.songs[0].sections.map(\.title), ["Count-Off", "Chorus"])
    }

    func testSectionBeyondSourceDurationIsRejected() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        XCTAssertThrowsError(try fixture.store.updateSections(
            for: fixture.song.id,
            sections: [SongSection(title: "Too Long", startBeat: 28, lengthBeats: 8)]
        ))
        XCTAssertTrue(fixture.store.songs[0].sections.isEmpty)
    }

    func testCustomGuideCuesPersistGlobally() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }
        let cue = GuideCueDefinition(title: "Vamp", aliases: ["Subida libre", "Open vamp"])

        try fixture.store.saveGuideCueDefinition(cue)

        let reloadedStore = LibraryStore(rootURL: fixture.rootURL)
        XCTAssertEqual(reloadedStore.guideCueDefinitions, [cue])

        try reloadedStore.deleteGuideCueDefinition(cue)
        XCTAssertTrue(LibraryStore(rootURL: fixture.rootURL).guideCueDefinitions.isEmpty)
    }

    func testCustomCueCannotStealBuiltInAlias() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        XCTAssertThrowsError(try fixture.store.saveGuideCueDefinition(
            GuideCueDefinition(title: "Vamp", aliases: ["Chorus"])
        )) { error in
            guard case GuideCueDefinitionError.builtInAliasConflict = error else {
                return XCTFail("Expected builtInAliasConflict, got \(error)")
            }
        }

        XCTAssertThrowsError(try fixture.store.saveGuideCueDefinition(
            GuideCueDefinition(title: "Vamp", aliases: ["Chorus one"])
        )) { error in
            guard case GuideCueDefinitionError.builtInAliasConflict = error else {
                return XCTFail("Expected builtInAliasConflict, got \(error)")
            }
        }
        XCTAssertThrowsError(try fixture.store.saveGuideCueDefinition(
            GuideCueDefinition(title: "Chorus one", aliases: ["Lift"])
        )) { error in
            guard case GuideCueDefinitionError.builtInAliasConflict = error else {
                return XCTFail("Expected builtInAliasConflict, got \(error)")
            }
        }
    }

    func testPunctuationOnlyCustomCueIsRejected() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        XCTAssertThrowsError(try fixture.store.saveGuideCueDefinition(
            GuideCueDefinition(title: "---", aliases: ["..."])
        ))
        XCTAssertTrue(fixture.store.guideCueDefinitions.isEmpty)
    }

    func testCorruptCustomCueFileIsNotOverwritten() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }
        let cueURL = fixture.rootURL.appendingPathComponent("guide-cues.json")
        let corruptData = Data("{invalid".utf8)
        try corruptData.write(to: cueURL)
        let reloadedStore = LibraryStore(rootURL: fixture.rootURL)

        XCTAssertThrowsError(try reloadedStore.saveGuideCueDefinition(
            GuideCueDefinition(title: "Vamp", aliases: ["Subida"])
        )) { error in
            guard case GuideCueDefinitionError.persistenceUnavailable = error else {
                return XCTFail("Expected persistenceUnavailable, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: cueURL), corruptData)
    }

    func testDuplicateStoredCueIDsDisableMutationsWithoutOverwritingFile() throws {
        let fixture = try makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }
        let cueURL = fixture.rootURL.appendingPathComponent("guide-cues.json")
        let duplicateID = UUID()
        let definitions = [
            GuideCueDefinition(id: duplicateID, title: "Vamp", aliases: ["Subida"]),
            GuideCueDefinition(id: duplicateID, title: "Turn", aliases: ["Vuelta"]),
        ]
        let storedData = try JSONEncoder().encode(definitions)
        try storedData.write(to: cueURL)
        let reloadedStore = LibraryStore(rootURL: fixture.rootURL)

        XCTAssertThrowsError(try reloadedStore.deleteGuideCueDefinition(definitions[0])) { error in
            guard case GuideCueDefinitionError.persistenceUnavailable = error else {
                return XCTFail("Expected persistenceUnavailable, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: cueURL), storedData)
    }

    private func makeStore(
        sections: [SongSection] = []
    ) throws -> (store: LibraryStore, song: SongMetadata, rootURL: URL) {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("MTPlayerGuideTests-\(UUID().uuidString)", isDirectory: true)
        let song = SongMetadata(
            name: "Fixture",
            author: "Tests",
            bpm: 120,
            key: "C",
            tracks: [SongTrack(name: "Guide", file: "tracks/Guide.wav", duration: 16)],
            sections: sections
        )
        let songURL = rootURL
            .appendingPathComponent("Songs", isDirectory: true)
            .appendingPathComponent(song.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: songURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        try encoder.encode(song).write(to: songURL.appendingPathComponent("song.json"), options: .atomic)
        return (LibraryStore(rootURL: rootURL), song, rootURL)
    }
}
