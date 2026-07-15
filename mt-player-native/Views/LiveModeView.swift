import SwiftUI

struct LiveModeView: View {
    let store: LibraryStore
    let engine: AudioPlaybackEngine
    @Binding var timelineEditState: TimelineEditState
    @State private var playbackSettingsError: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.black, Color(red: 0.06, green: 0.06, blue: 0.08)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            if let song = store.selectedSong {
                ScrollView(.vertical) {
                    VStack(spacing: 16) {
                        playbackControls
                        transport
                            .frame(maxWidth: .infinity, alignment: .center)
                        TimelineView(
                            song: song,
                            store: store,
                            tempoBPM: engine.tempoBPM,
                            playbackKey: engine.currentKey,
                            currentTime: engine.currentTime,
                            duration: engine.duration,
                            playbackState: engine.state,
                            editState: $timelineEditState,
                            onSeek: { engine.seek(to: $0) }
                        )
                        MixerView(song: song, store: store, engine: engine)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            } else {
                ContentUnavailableView("No Songs", systemImage: "music.note.list", description: Text("Create a song and import aligned tracks to start."))
            }
        }
        .onChange(of: store.selectedSongID) { _, _ in
            playbackSettingsError = nil
        }
    }

    private var playbackControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 18) {
                Stepper(value: Binding(get: {
                    engine.transposeSemitones
                }, set: { newValue in
                    engine.setTransposeSemitones(newValue)
                    persistPlaybackSettings()
                }), in: -12...12) {
                    HStack(spacing: 6) {
                        Text("Key")
                            .foregroundStyle(.secondary)
                        Text(engine.currentKey)
                            .font(.body.weight(.semibold).monospaced())
                            .frame(minWidth: 42, alignment: .leading)
                    }
                }
                .help("Change key by semitone")

                Stepper(value: Binding(get: {
                    engine.tempoBPM
                }, set: { newValue in
                    engine.setTempoBPM(newValue)
                    persistPlaybackSettings()
                }), in: engine.tempoRange) {
                    HStack(spacing: 6) {
                        Text("Tempo")
                            .foregroundStyle(.secondary)
                        Text("\(engine.tempoBPM) BPM")
                            .font(.body.weight(.semibold).monospacedDigit())
                            .frame(minWidth: 82, alignment: .leading)
                    }
                }
                .help("Change playback tempo")

                Button("Reset") {
                    engine.resetPlaybackSettings()
                    persistPlaybackSettings()
                }
                .buttonStyle(.borderless)
                .disabled(engine.tempoBPM == (store.selectedSong?.bpm ?? engine.tempoBPM) && engine.transposeSemitones == 0)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            }

            if let playbackSettingsError {
                Text(playbackSettingsError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var transport: some View {
        let canSeek = [LivePlaybackState.ready, .playing, .paused, .finished].contains(engine.state)
        return HStack(spacing: 12) {
            Button {
                engine.seek(to: 0)
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 54, height: 58)
                    .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(!canSeek)
            .help("Restart")

            Button {
                engine.seek(to: engine.currentTime - 5)
            } label: {
                Image(systemName: "gobackward.5")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 54, height: 58)
                    .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(!canSeek)
            .help("Back 5s")

            Button {
                engine.togglePlayPause()
            } label: {
                Image(systemName: engine.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .frame(width: 76, height: 58)
                    .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(![.ready, .playing, .paused].contains(engine.state))

            Button {
                engine.seek(to: engine.currentTime + 5)
            } label: {
                Image(systemName: "goforward.5")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 54, height: 58)
                    .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .disabled(!canSeek)
            .help("Forward 5s")
        }
    }

    private func persistPlaybackSettings() {
        guard let song = store.selectedSong else { return }

        do {
            try store.updatePlaybackSettings(
                for: song.id,
                playbackBPM: engine.tempoBPM,
                transposeSemitones: engine.transposeSemitones
            )
            playbackSettingsError = nil
        } catch {
            playbackSettingsError = error.localizedDescription
        }
    }
}
