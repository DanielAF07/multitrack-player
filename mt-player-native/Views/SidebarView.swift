import SwiftUI

struct SidebarView: View {
    let store: LibraryStore
    let engine: AudioPlaybackEngine
    @Binding var showingCreateSong: Bool
    @Binding var songPendingDeletion: SongMetadata?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Songs")
                    .font(.headline)
                Spacer()
                Button {
                    showingCreateSong = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Create song")

                Button(role: .destructive) {
                    if let song = store.selectedSong {
                        songPendingDeletion = song
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete selected song")
                .disabled(store.selectedSong == nil)
            }
            .padding()

            if let set = store.selectedSet {
                Text(set.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.bottom, 6)
            }

            List(store.orderedSongs, selection: Binding(get: {
                store.selectedSongID
            }, set: { newValue in
                store.selectedSongID = newValue
                if let song = store.selectedSong {
                    engine.load(song: song, from: store)
                }
            })) { song in
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.body.weight(.semibold))
                    Text("\(song.author) · \(playbackBPM(for: song)) BPM · \(playbackKey(for: song))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tag(song.id)
                .contextMenu {
                    Button(role: .destructive) {
                        songPendingDeletion = song
                    } label: {
                        Label("Delete Song", systemImage: "trash")
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
    }

    private func playbackBPM(for song: SongMetadata) -> Int {
        song.playbackBPM ?? song.bpm
    }

    private func playbackKey(for song: SongMetadata) -> String {
        let shifted = MusicKey.shifted(song.key, by: song.transposeSemitones ?? 0)
        return shifted.isEmpty ? "Unknown" : shifted
    }
}
