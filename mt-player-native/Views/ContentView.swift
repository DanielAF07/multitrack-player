import Combine
import SwiftUI

struct ContentView: View {
    @State var store = LibraryStore()
    @State var engine = AudioPlaybackEngine()
    @State var showingCreateSong = false
    @State private var songPendingDeletion: SongMetadata?
    @State private var timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()
    @State var timelineEditState = TimelineEditState()
    @State var modifierMonitor: Any?

    var body: some View {
        NavigationSplitView {
            SidebarView(
                store: store,
                engine: engine,
                showingCreateSong: $showingCreateSong,
                songPendingDeletion: $songPendingDeletion
            )
        } detail: {
            LiveModeView(store: store, engine: engine, timelineEditState: $timelineEditState)
        }
        .frame(minWidth: 760, minHeight: 520)
        .sheet(isPresented: $showingCreateSong) {
            CreateSongView(store: store)
        }
        .alert("Delete Song?", isPresented: deleteConfirmationBinding, presenting: songPendingDeletion) { song in
            Button("Delete", role: .destructive) {
                deleteSong(song)
            }
            Button("Cancel", role: .cancel) {
                songPendingDeletion = nil
            }
        } message: { song in
            Text("This removes \"\(song.name)\" and its copied audio files from the local MT Player Library. This cannot be undone.")
        }
        .onAppear {
            configureEngineCallbacks()
            installModifierMonitorIfNeeded()
            if let selectedSong = store.selectedSong {
                engine.load(song: selectedSong, from: store)
            }
        }
        .onDisappear {
            removeModifierMonitor()
        }
        .onReceive(timer) { _ in
            engine.updateCurrentTime()
        }
        .focusable()
        .onKeyPress(.space) {
            guard !showingCreateSong, !isTextInputFocused else {
                return .ignored
            }
            engine.togglePlayPause()
            return .handled
        }
        .onKeyPress(.leftArrow, phases: [.down, .repeat, .up], action: handleLeftArrow)
        .onKeyPress(.rightArrow, phases: [.down, .repeat, .up], action: handleRightArrow)
        .onKeyPress(.home, phases: [.down], action: handleHomeKey)
        .onChange(of: engine.state) { _, newState in
            handlePlaybackStateChange(newState)
        }
        .onChange(of: store.selectedSongID) { _, _ in
            timelineEditState.resumeAfterPause = false
            timelineEditState.pendingSelection = nil
            timelineEditState.selectionAnchorBeat = nil
            timelineEditState.activeSectionID = nil
            timelineEditState.cursorBeat = nil
        }
    }

    private var deleteConfirmationBinding: Binding<Bool> {
        Binding(get: {
            songPendingDeletion != nil
        }, set: { isPresented in
            if !isPresented {
                songPendingDeletion = nil
            }
        })
    }

    private func deleteSong(_ song: SongMetadata) {
        let wasSelected = store.selectedSongID == song.id
        if wasSelected {
            engine.unload()
        }

        store.deleteSong(song)

        if wasSelected, let nextSong = store.selectedSong {
            engine.load(song: nextSong, from: store)
        }
        songPendingDeletion = nil
    }

    private func configureEngineCallbacks() {
        engine.onSongFinished = {
            guard let current = store.selectedSong,
                  let currentIndex = store.orderedSongs.firstIndex(where: { $0.id == current.id }),
                  store.orderedSongs.indices.contains(currentIndex + 1) else { return }
            let nextSong = store.orderedSongs[currentIndex + 1]
            store.selectSong(nextSong)
            engine.load(song: nextSong, from: store)
        }
    }
}

#Preview {
    ContentView()
}
