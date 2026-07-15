import AVFoundation
import AudioToolbox
import Foundation
import Observation

@MainActor
@Observable
final class AudioPlaybackEngine {
    private let engine = AVAudioEngine()
    private var playerNodes: [UUID: AVAudioPlayerNode] = [:]
    private var timePitchNodes: [UUID: AVAudioUnitTimePitch] = [:]
    private var audioFiles: [UUID: AVAudioFile] = [:]
    private var trackStates: [UUID: TrackMixState] = [:]
    private var routingMixer: AVAudioUnit?
    private var currentTrackURLs: [UUID: URL] = [:]
    @ObservationIgnored nonisolated(unsafe) private var configurationObserver: NSObjectProtocol?
    private var loadGeneration = 0
    private var pendingReloadSnapshot: ReloadSnapshot?
    private var playbackStartHostTime: UInt64?
    private var pausedFrame: AVAudioFramePosition = 0
    private var sampleRate: Double = 44_100
    private var sourceDuration: TimeInterval = 0
    private var sourceBPM = 120
    private var sourceKey = "C"
    private var completionCount = 0
    private var scheduleGeneration = 0
    private var currentSong: SongMetadata?

    private struct ReloadSnapshot {
        let mixStates: [UUID: TrackMixState]
        let masterVolume: Float
        let sourceTime: TimeInterval
        let state: LivePlaybackState
    }

    private(set) var state: LivePlaybackState = .empty
    private(set) var currentTime: TimeInterval = 0
    private(set) var tempoBPM = 120
    private(set) var transposeSemitones = 0
    private(set) var outputChannelCount = 0
    private(set) var physicalRoutingAvailable = false
    private(set) var routingWarning: String?
    var masterVolume: Float = 1.0 {
        didSet { applyMixerState() }
    }
    var errorMessage: String?
    var onSongFinished: (() -> Void)?

    var duration: TimeInterval {
        duration(forRate: tempoRate)
    }

    var currentKey: String {
        let shifted = MusicKey.shifted(sourceKey, by: transposeSemitones)
        return shifted.isEmpty ? "Unknown" : shifted
    }

    var tempoRange: ClosedRange<Int> {
        let lowerBound = max(1, Int(ceil(Double(sourceBPM) * 0.25)))
        let upperBound = min(300, max(lowerBound, Int(floor(Double(sourceBPM) * 4.0))))
        return lowerBound...upperBound
    }

    var mixStates: [TrackMixState] { currentSong?.tracks.compactMap { trackStates[$0.id] } ?? [] }

    var availableOutputRoutes: [TrackGroupOutput] {
        guard physicalRoutingAvailable, outputChannelCount > 0 else { return [.main] }
        let mono = (1...outputChannelCount).map(TrackGroupOutput.mono)
        let stereo = stride(from: 1, through: outputChannelCount - 1, by: 2).map(TrackGroupOutput.stereo)
        return [.main] + mono + stereo
    }

    init() {
        outputChannelCount = Int(engine.outputNode.inputFormat(forBus: 0).channelCount)
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadAfterOutputDeviceChange()
            }
        }
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    func unload() {
        loadGeneration += 1
        stopAndDetach()
        currentSong = nil
        currentTrackURLs.removeAll()
        sourceDuration = 0
        sourceBPM = 120
        sourceKey = "C"
        currentTime = 0
        tempoBPM = 120
        transposeSemitones = 0
        pausedFrame = 0
        playbackStartHostTime = nil
        completionCount = 0
        pendingReloadSnapshot = nil
        errorMessage = nil
        routingWarning = nil
        state = .empty
    }

    func load(song: SongMetadata, from store: LibraryStore) {
        let urls = Dictionary(uniqueKeysWithValues: song.tracks.map { ($0.id, store.fileURL(for: $0, in: song)) })
        beginLoad(song: song, trackURLs: urls, snapshot: nil)
    }

    func reloadRouting(song: SongMetadata, from store: LibraryStore) {
        let snapshot: ReloadSnapshot
        if state == .loading, let pendingReloadSnapshot {
            snapshot = pendingReloadSnapshot
        } else {
            if state == .playing {
                updateCurrentTime()
            }
            snapshot = ReloadSnapshot(
                mixStates: trackStates,
                masterVolume: masterVolume,
                sourceTime: sourceTime(forOutputTime: currentTime),
                state: state
            )
        }
        let urls = Dictionary(uniqueKeysWithValues: song.tracks.map { ($0.id, store.fileURL(for: $0, in: song)) })
        beginLoad(song: song, trackURLs: urls, snapshot: snapshot)
    }

    func resolvedOutput(_ output: TrackGroupOutput) -> TrackGroupOutput {
        output == .main || (physicalRoutingAvailable && output.isAvailable(channelCount: outputChannelCount)) ? output : .main
    }

    private func beginLoad(song: SongMetadata, trackURLs: [UUID: URL], snapshot: ReloadSnapshot?) {
        loadGeneration += 1
        let generation = loadGeneration
        stopAndDetach()
        state = .loading
        errorMessage = nil
        routingWarning = nil
        physicalRoutingAvailable = false
        pendingReloadSnapshot = snapshot
        currentSong = song
        currentTrackURLs = trackURLs
        completionCount = 0
        pausedFrame = 0
        currentTime = 0
        sourceBPM = max(1, song.bpm)
        sourceKey = song.key
        tempoBPM = clampedTempo(song.playbackBPM ?? sourceBPM)
        transposeSemitones = max(-12, min(12, song.transposeSemitones ?? 0))
        masterVolume = snapshot?.masterVolume ?? 1.0

        guard !song.tracks.isEmpty else {
            outputChannelCount = Int(engine.outputNode.inputFormat(forBus: 0).channelCount)
            pendingReloadSnapshot = nil
            state = snapshot?.state == .finished ? .finished : .ready
            return
        }

        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Mixer,
            componentSubType: kAudioUnitSubType_MultiChannelMixer,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        AVAudioUnit.instantiate(with: description, options: []) { [weak self] unit, error in
            Task { @MainActor [weak self] in
                guard let self, generation == self.loadGeneration else { return }
                guard let unit else {
                    self.finishFallbackLoad(
                        song: song,
                        snapshot: snapshot,
                        reason: error?.localizedDescription ?? "The multichannel mixer is unavailable."
                    )
                    return
                }
                self.finishLoad(song: song, routingMixer: unit, snapshot: snapshot)
            }
        }
    }

    private func finishLoad(song: SongMetadata, routingMixer: AVAudioUnit, snapshot: ReloadSnapshot?) {
        do {
            let outputFormat = engine.outputNode.inputFormat(forBus: 0)
            outputChannelCount = Int(outputFormat.channelCount)
            guard outputChannelCount > 0 else { throw RoutingError.noOutputChannels }
            physicalRoutingAvailable = true

            var busCount = UInt32(song.tracks.count)
            try check(AudioUnitSetProperty(
                routingMixer.audioUnit,
                kAudioUnitProperty_ElementCount,
                kAudioUnitScope_Input,
                0,
                &busCount,
                UInt32(MemoryLayout<UInt32>.size)
            ), operation: "configure mixer inputs")

            self.routingMixer = routingMixer
            engine.attach(routingMixer)
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(routingMixer, to: engine.outputNode, format: outputFormat)

            let groupOutputByTrack = groupOutputs(in: song)
            for (index, track) in song.tracks.enumerated() {
                guard let url = currentTrackURLs[track.id] else { throw RoutingError.missingTrackFile }
                let file = try AVAudioFile(forReading: url)
                let player = AVAudioPlayerNode()
                let timePitch = AVAudioUnitTimePitch()
                engine.attach(player)
                engine.attach(timePitch)
                engine.connect(player, to: timePitch, format: file.processingFormat)
                engine.connect(
                    timePitch,
                    to: routingMixer,
                    fromBus: 0,
                    toBus: AVAudioNodeBus(index),
                    format: file.processingFormat
                )
                playerNodes[track.id] = player
                timePitchNodes[track.id] = timePitch
                audioFiles[track.id] = file
                trackStates[track.id] = snapshot?.mixStates[track.id] ?? TrackMixState(id: track.id)

                try configureMatrix(
                    inputBus: UInt32(index),
                    inputChannelCount: Int(file.processingFormat.channelCount),
                    output: resolvedOutput(groupOutputByTrack[track.id] ?? .main),
                    audioUnit: routingMixer.audioUnit
                )
            }

            try finalizeLoad(song: song, snapshot: snapshot)
        } catch {
            stopAndDetach()
            finishFallbackLoad(song: song, snapshot: snapshot, reason: error.localizedDescription)
        }
    }

    private func finishFallbackLoad(song: SongMetadata, snapshot: ReloadSnapshot?, reason: String) {
        do {
            physicalRoutingAvailable = false
            outputChannelCount = Int(engine.outputNode.inputFormat(forBus: 0).channelCount)
            guard outputChannelCount > 0 else { throw RoutingError.noOutputChannels }
            routingWarning = "Physical output routing is unavailable; using Main. \(reason)"

            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: engine.outputNode.inputFormat(forBus: 0))
            for track in song.tracks {
                guard let url = currentTrackURLs[track.id] else { throw RoutingError.missingTrackFile }
                let file = try AVAudioFile(forReading: url)
                let player = AVAudioPlayerNode()
                let timePitch = AVAudioUnitTimePitch()
                engine.attach(player)
                engine.attach(timePitch)
                engine.connect(player, to: timePitch, format: file.processingFormat)
                engine.connect(timePitch, to: engine.mainMixerNode, format: file.processingFormat)
                playerNodes[track.id] = player
                timePitchNodes[track.id] = timePitch
                audioFiles[track.id] = file
                trackStates[track.id] = snapshot?.mixStates[track.id] ?? TrackMixState(id: track.id)
            }
            try finalizeLoad(song: song, snapshot: snapshot)
        } catch {
            stopAndDetach()
            pendingReloadSnapshot = nil
            state = .error
            errorMessage = error.localizedDescription
        }
    }

    private func finalizeLoad(song: SongMetadata, snapshot: ReloadSnapshot?) throws {
        sourceDuration = song.tracks.map(\.duration).max() ?? 0
        sampleRate = audioFiles.values.first?.processingFormat.sampleRate ?? 44_100
        applyPlaybackSettings()

        let restoredSourceTime = min(sourceDuration, max(0, snapshot?.sourceTime ?? 0))
        let startFrame = AVAudioFramePosition(restoredSourceTime * sampleRate)
        pausedFrame = startFrame
        currentTime = outputTime(forSourceFrame: startFrame)
        applyMixerState()

        if snapshot?.state == .finished {
            playbackStartHostTime = nil
            currentTime = duration
            state = .finished
            pendingReloadSnapshot = nil
            return
        }

        scheduleAllTracks(fromFrame: startFrame)
        try engine.start()

        if snapshot?.state == .playing {
            try startPlayers()
            state = .playing
        } else {
            state = snapshot?.state == .paused ? .paused : .ready
        }
        pendingReloadSnapshot = nil
    }

    func togglePlayPause() {
        switch state {
        case .ready, .paused:
            play()
        case .playing:
            pause()
        default:
            break
        }
    }

    func play() {
        guard state == .ready || state == .paused else { return }
        if !engine.isRunning {
            try? engine.start()
        }

        do {
            try startPlayers()
            state = .playing
        } catch {
            for player in playerNodes.values {
                player.pause()
            }
            state = .error
            errorMessage = error.localizedDescription
        }
    }

    func pause() {
        guard state == .playing else { return }
        updateCurrentTime()
        pausedFrame = sourceFrame(forOutputTime: currentTime)
        for player in playerNodes.values {
            player.pause()
        }
        scheduleAllTracks(fromFrame: pausedFrame)
        playbackStartHostTime = nil
        state = .paused
    }

    func seek(to time: TimeInterval) {
        guard !playerNodes.isEmpty else { return }
        guard state == .playing || state == .paused || state == .ready || state == .finished else { return }

        let clamped = min(duration, max(0, time))
        let frame = sourceFrame(forOutputTime: clamped)
        let wasPlaying = (state == .playing)

        // ponytail: re-usa scheduleAllTracks que ya resetea completionCount y scheduleGeneration
        scheduleAllTracks(fromFrame: frame)

        pausedFrame = frame
        currentTime = clamped

        if wasPlaying {
            if !engine.isRunning { try? engine.start() }
            do {
                try startPlayers()
                state = .playing
            } catch {
                for player in playerNodes.values { player.pause() }
                state = .error
                errorMessage = error.localizedDescription
            }
        } else {
            playbackStartHostTime = nil
            state = .ready
        }
    }

    func updateCurrentTime() {
        guard state == .playing, let playbackStartHostTime else { return }
        let now = mach_absolute_time()
        guard now >= playbackStartHostTime else { return }
        let elapsed = AVAudioTime.seconds(forHostTime: now - playbackStartHostTime)
        let sourceSeconds = (Double(pausedFrame) / sampleRate) + elapsed * tempoRate
        currentTime = min(duration, sourceSeconds / tempoRate)
    }

    func setTempoBPM(_ bpm: Int) {
        guard state == .ready || state == .playing || state == .paused || state == .finished else { return }

        let targetBPM = clampedTempo(bpm)
        guard targetBPM != tempoBPM else { return }

        let wasPlaying = state == .playing
        let previousState = state
        if wasPlaying {
            updateCurrentTime()
        }

        let sourceFrame = sourceFrame(forOutputTime: currentTime)
        tempoBPM = targetBPM
        currentSong?.playbackBPM = targetBPM == sourceBPM ? nil : targetBPM
        pausedFrame = sourceFrame
        currentTime = outputTime(forSourceFrame: sourceFrame)
        applyPlaybackSettings()
        scheduleAllTracks(fromFrame: sourceFrame)
        playbackStartHostTime = nil

        if wasPlaying {
            do {
                try startPlayers()
                state = .playing
            } catch {
                state = .error
                errorMessage = error.localizedDescription
            }
        } else {
            state = previousState
        }
    }

    func setTransposeSemitones(_ semitones: Int) {
        guard state != .empty, state != .loading, state != .error else { return }
        transposeSemitones = max(-12, min(12, semitones))
        currentSong?.transposeSemitones = transposeSemitones == 0 ? nil : transposeSemitones
        applyPlaybackSettings()
    }

    func resetPlaybackSettings() {
        setTempoBPM(sourceBPM)
        setTransposeSemitones(0)
    }

    func setVolume(_ volume: Float, for trackID: UUID) {
        guard var state = trackStates[trackID] else { return }
        state.volume = max(0, min(1, volume))
        trackStates[trackID] = state
        applyMixerState()
    }

    func toggleMute(for trackID: UUID) {
        guard var state = trackStates[trackID] else { return }
        state.isMuted.toggle()
        trackStates[trackID] = state
        applyMixerState()
    }

    func toggleSolo(for trackID: UUID, additive: Bool) {
        guard trackStates[trackID] != nil else { return }
        if additive {
            trackStates[trackID]?.isSoloed.toggle()
        } else {
            let shouldSolo = !(trackStates[trackID]?.isSoloed ?? false) || activeSoloCount != 1
            for id in trackStates.keys {
                trackStates[id]?.isSoloed = id == trackID ? shouldSolo : false
            }
        }
        applyMixerState()
    }

    private var activeSoloCount: Int {
        trackStates.values.filter(\.isSoloed).count
    }

    private func scheduleAllTracks(fromFrame frame: AVAudioFramePosition) {
        completionCount = 0
        scheduleGeneration += 1
        let generation = scheduleGeneration
        let sourceSeconds = sampleRate > 0 ? Double(frame) / sampleRate : 0
        for (trackID, player) in playerNodes {
            guard let file = audioFiles[trackID] else { continue }
            player.stop()
            let fileFrame = min(file.length, max(0, AVAudioFramePosition(sourceSeconds * file.processingFormat.sampleRate)))
            let remaining = max(0, file.length - fileFrame)
            player.scheduleSegment(file, startingFrame: fileFrame, frameCount: AVAudioFrameCount(remaining), at: nil) { [weak self] in
                guard let playbackEngine = self else { return }
                Task { @MainActor in
                    playbackEngine.trackDidFinish(generation: generation)
                }
            }
        }
    }

    private func trackDidFinish(generation: Int) {
        guard generation == scheduleGeneration else { return }
        guard state == .playing else { return }
        completionCount += 1
        if completionCount >= playerNodes.count {
            state = .finished
            currentTime = duration
            onSongFinished?()
        }
    }

    private var tempoRate: Double {
        Double(max(1, tempoBPM)) / Double(max(1, sourceBPM))
    }

    private func duration(forRate rate: Double) -> TimeInterval {
        guard rate > 0 else { return 0 }
        return sourceDuration / rate
    }

    private func clampedTempo(_ bpm: Int) -> Int {
        min(tempoRange.upperBound, max(tempoRange.lowerBound, bpm))
    }

    private func sourceFrame(forOutputTime time: TimeInterval, rate: Double? = nil) -> AVAudioFramePosition {
        let sourceSeconds = sourceTime(forOutputTime: time, rate: rate)
        let maximumFrame = AVAudioFramePosition(sourceDuration * sampleRate)
        return min(maximumFrame, max(0, AVAudioFramePosition(sourceSeconds * sampleRate)))
    }

    private func sourceTime(forOutputTime time: TimeInterval, rate: Double? = nil) -> TimeInterval {
        let activeRate = rate ?? tempoRate
        let clampedTime = min(duration(forRate: activeRate), max(0, time))
        return min(sourceDuration, clampedTime * activeRate)
    }

    private func outputTime(forSourceFrame frame: AVAudioFramePosition, rate: Double? = nil) -> TimeInterval {
        let activeRate = rate ?? tempoRate
        guard sampleRate > 0, activeRate > 0 else { return 0 }
        return min(duration(forRate: activeRate), max(0, Double(frame) / sampleRate / activeRate))
    }

    private func applyPlaybackSettings() {
        let pitch = Float(transposeSemitones * 100)
        let rate = Float(tempoRate)
        let originalKeyTrackIDs = Set(
            currentSong?.trackGroups
                .filter(\.keepsOriginalKey)
                .flatMap(\.trackIDs) ?? []
        )
        for (trackID, timePitch) in timePitchNodes {
            timePitch.pitch = originalKeyTrackIDs.contains(trackID) ? 0 : pitch
            timePitch.rate = rate
        }
    }

    private func startPlayers() throws {
        if !engine.isRunning {
            try engine.start()
        }

        let startHostTime = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.08)
        for player in playerNodes.values {
            player.play(at: AVAudioTime(hostTime: startHostTime))
        }
        playbackStartHostTime = startHostTime
    }

    private func applyMixerState() {
        let hasSolo = activeSoloCount > 0
        for (trackID, mixState) in trackStates {
            let audibleBySolo = !hasSolo || mixState.isSoloed
            let audible = audibleBySolo && !mixState.isMuted
            playerNodes[trackID]?.volume = audible ? mixState.volume : 0
        }
        if let routingMixer {
            _ = AudioUnitSetParameter(
                routingMixer.audioUnit,
                kMultiChannelMixerParam_Volume,
                kAudioUnitScope_Output,
                0,
                masterVolume,
                0
            )
        } else {
            engine.mainMixerNode.outputVolume = masterVolume
        }
    }

    private func groupOutputs(in song: SongMetadata) -> [UUID: TrackGroupOutput] {
        var result: [UUID: TrackGroupOutput] = [:]
        for group in song.trackGroups {
            for trackID in group.trackIDs where result[trackID] == nil {
                result[trackID] = group.output
            }
        }
        return result
    }

    private func configureMatrix(
        inputBus: UInt32,
        inputChannelCount: Int,
        output: TrackGroupOutput,
        audioUnit: AudioUnit
    ) throws {
        guard inputChannelCount > 0 else { throw RoutingError.noInputChannels }
        let output = output.isAvailable(channelCount: outputChannelCount) ? output : .main
        var levels = [Float32](repeating: 0, count: inputChannelCount * outputChannelCount)

        switch output.mode {
        case .main, .stereo:
            let firstOutput = output.mode == .main ? 0 : output.firstChannel - 1
            if inputChannelCount == 1 {
                levels[firstOutput] = 1
                if firstOutput + 1 < outputChannelCount {
                    levels[firstOutput + 1] = 1
                }
            } else {
                levels[firstOutput] = 1
                if firstOutput + 1 < outputChannelCount {
                    levels[outputChannelCount + firstOutput + 1] = 1
                }
            }
        case .mono:
            let target = output.firstChannel - 1
            let gain = Float32(1) / Float32(inputChannelCount)
            for input in 0..<inputChannelCount {
                levels[input * outputChannelCount + target] = gain
            }
        }

        let status = levels.withUnsafeBytes { bytes in
            AudioUnitSetProperty(
                audioUnit,
                kAudioUnitProperty_MatrixLevels,
                kAudioUnitScope_Input,
                inputBus,
                bytes.baseAddress,
                UInt32(bytes.count)
            )
        }
        try check(status, operation: "map track to physical output")
    }

    private func reloadAfterOutputDeviceChange() {
        guard state != .loading, let currentSong, !currentTrackURLs.isEmpty else { return }
        if state == .playing {
            updateCurrentTime()
        }
        let snapshot = ReloadSnapshot(
            mixStates: trackStates,
            masterVolume: masterVolume,
            sourceTime: sourceTime(forOutputTime: currentTime),
            state: state
        )
        beginLoad(song: currentSong, trackURLs: currentTrackURLs, snapshot: snapshot)
    }

    private func check(_ status: OSStatus, operation: String) throws {
        guard status == noErr else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Could not \(operation) (\(status))."]
            )
        }
    }

    private func stopAndDetach() {
        for player in playerNodes.values {
            player.stop()
        }
        if engine.isRunning {
            engine.stop()
        }
        for timePitch in timePitchNodes.values {
            engine.detach(timePitch)
        }
        for player in playerNodes.values {
            engine.detach(player)
        }
        if let routingMixer {
            engine.detach(routingMixer)
        }
        routingMixer = nil
        playerNodes.removeAll()
        timePitchNodes.removeAll()
        audioFiles.removeAll()
        trackStates.removeAll()
    }
}

private enum RoutingError: LocalizedError {
    case noOutputChannels
    case noInputChannels
    case missingTrackFile

    var errorDescription: String? {
        switch self {
        case .noOutputChannels: return "The active audio device has no output channels."
        case .noInputChannels: return "A track has no readable audio channels."
        case .missingTrackFile: return "A track file is missing from the song library."
        }
    }
}
