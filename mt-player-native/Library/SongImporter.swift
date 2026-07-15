import AVFoundation
import Foundation

struct SongImportRequest: Sendable {
    let name: String
    let author: String
    let bpm: Int
    let key: String
    let trackFiles: [URL]
    let rootURL: URL
}

enum SongImporter {
    nonisolated static func importSong(_ request: SongImportRequest) throws -> SongMetadata {
        var song = SongMetadata(name: request.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                author: request.author.trimmingCharacters(in: .whitespacesAndNewlines),
                                bpm: request.bpm,
                                key: request.key.trimmingCharacters(in: .whitespacesAndNewlines))
        let songURL = songFolderURL(for: song.id, rootURL: request.rootURL)
        let tracksURL = songURL.appendingPathComponent("tracks", isDirectory: true)
        let waveformsURL = songURL.appendingPathComponent("waveforms", isDirectory: true)
        try FileManager.default.createDirectory(at: tracksURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: waveformsURL, withIntermediateDirectories: true)

        var copiedTracks: [(name: String, copiedURL: URL)] = []
        copiedTracks.reserveCapacity(request.trackFiles.count)

        for sourceURL in request.trackFiles {
            try Task.checkCancellation()
            let copiedURL = try copyTrack(sourceURL, to: tracksURL)
            copiedTracks.append((name: copiedURL.deletingPathExtension().lastPathComponent, copiedURL: copiedURL))
        }

        let shouldIncludeGuideTracks = copiedTracks.allSatisfy { TrackFamily.classify($0.name) == .guides }
        var trackWaveforms: [WaveformPeaks] = []
        trackWaveforms.reserveCapacity(copiedTracks.count)

        for copiedTrack in copiedTracks {
            try Task.checkCancellation()
            let shouldAnalyzeForVisual = shouldIncludeGuideTracks || TrackFamily.classify(copiedTrack.name) != .guides
            let duration: TimeInterval

            if shouldAnalyzeForVisual {
                let analysis = try WaveformGenerator.analyzeAudioFile(at: copiedTrack.copiedURL)
                duration = analysis.duration
                trackWaveforms.append(analysis.peaks)
            } else {
                duration = try WaveformGenerator.audioDuration(at: copiedTrack.copiedURL)
            }

            song.tracks.append(SongTrack(name: copiedTrack.name,
                                         file: "tracks/\(copiedTrack.copiedURL.lastPathComponent)",
                                         duration: duration))
        }

        let mixedWaveform = WaveformGenerator.mixWaveforms(trackWaveforms)
        let waveformFileName = "mix.peaks.json"
        try saveWaveform(mixedWaveform, to: waveformsURL.appendingPathComponent(waveformFileName))
        song.waveform = "waveforms/\(waveformFileName)"

        try saveSong(song, rootURL: request.rootURL)
        return song
    }

    nonisolated private static func songFolderURL(for songID: UUID, rootURL: URL) -> URL {
        rootURL.appendingPathComponent("Songs", isDirectory: true).appendingPathComponent(songID.uuidString, isDirectory: true)
    }

    nonisolated private static func saveSong(_ song: SongMetadata, rootURL: URL) throws {
        let songURL = songFolderURL(for: song.id, rootURL: rootURL)
        try FileManager.default.createDirectory(at: songURL, withIntermediateDirectories: true)
        let data = try makeEncoder().encode(song)
        try data.write(to: songURL.appendingPathComponent("song.json"), options: .atomic)
    }

    nonisolated private static func saveWaveform(_ waveform: WaveformPeaks, to url: URL) throws {
        let data = try makeEncoder().encode(waveform)
        try data.write(to: url, options: .atomic)
    }

    nonisolated private static func copyTrack(_ sourceURL: URL, to tracksURL: URL) throws -> URL {
        let shouldStopAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if shouldStopAccessing { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var candidate = tracksURL.appendingPathComponent(sourceURL.lastPathComponent)
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = tracksURL.appendingPathComponent("\(baseName) \(suffix).\(ext)")
            suffix += 1
        }

        try FileManager.default.copyItem(at: sourceURL, to: candidate)
        return candidate
    }

    nonisolated private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
