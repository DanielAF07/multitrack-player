import SwiftUI

struct MixerView: View {
    let song: SongMetadata
    let store: LibraryStore
    let engine: AudioPlaybackEngine
    @State private var groupNames: [UUID: String] = [:]
    @State private var groupError: String?
    @State private var areGroupsExpanded = false
    @State private var targetedFamily: TrackFamily?
    @State private var trackOrganizationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            trackOrganizer

            if let trackOrganizationError {
                Text(trackOrganizationError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
            }

            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(trackFamilyGroups) { group in
                        trackFamilyGroup(group)
                    }

                    Divider()
                        .frame(height: 290)

                    masterGroup
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            DisclosureGroup(isExpanded: $areGroupsExpanded) {
                HStack {
                    Spacer()
                    Button("Add Group", systemImage: "plus") {
                        var groups = song.trackGroups
                        groups.append(TrackGroup(name: "Group \(groups.count + 1)"))
                        persist(groups, reloadRouting: false)
                    }
                }
                .padding(.top, 8)

                if song.trackGroups.isEmpty {
                    Text("Tracks without a group use Main.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(song.trackGroups) { group in
                                groupEditor(group)
                            }
                        }
                    }
                }

                if let groupError {
                    Text(groupError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if let routingWarning = engine.routingWarning {
                    Text(routingWarning)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } label: {
                HStack {
                    Text("Track Groups")
                        .font(.headline)
                    Text("\(engine.outputChannelCount) output channels")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 20))
        .onAppear { syncGroupNames() }
        .onChange(of: song.id) { _, _ in
            areGroupsExpanded = false
            targetedFamily = nil
            trackOrganizationError = nil
            syncGroupNames()
        }
        .onChange(of: song.trackGroups) { _, groups in
            for group in groups where groupNames[group.id] == nil {
                groupNames[group.id] = group.name
            }
        }
    }

    private var trackFamilyGroups: [TrackFamilyGroup] {
        let tracksByFamily = Dictionary(grouping: song.tracks) { track in
            family(for: track)
        }

        return TrackFamily.allCases.compactMap { family in
            guard let tracks = tracksByFamily[family], !tracks.isEmpty else { return nil }
            return TrackFamilyGroup(family: family, tracks: tracks)
        }
    }

    private var trackOrganizer: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Label("Drag a track name to:", systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(TrackFamily.allCases, id: \.self) { family in
                    Label(family.title, systemImage: family.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(family.tint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            family.tint.opacity(targetedFamily == family ? 0.24 : 0.08),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(family.tint.opacity(targetedFamily == family ? 0.8 : 0.22), lineWidth: 1)
                        }
                        .dropDestination(for: String.self) { payloads, _ in
                            moveTracks(payloads, to: family)
                        } isTargeted: { isTargeted in
                            updateDropTarget(family, isTargeted: isTargeted)
                        }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private var masterGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Output", systemImage: "speaker.wave.3.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.cyan)

            MasterStrip(volume: Binding(get: {
                Double(engine.masterVolume)
            }, set: { newValue in
                engine.masterVolume = Float(newValue)
            }), tint: .cyan)
        }
        .padding(10)
        .background(Color.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.cyan.opacity(0.35), lineWidth: 1)
        }
    }

    private func trackFamilyGroup(_ group: TrackFamilyGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: group.family.systemImage)
                Text(group.family.title)
                    .fontWeight(.semibold)
                Text("\(group.tracks.count)")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .foregroundStyle(group.family.tint)

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(group.tracks) { track in
                    TrackStrip(
                        track: track,
                        mixState: engine.mixStates.first { $0.id == track.id },
                        tint: group.family.tint,
                        dragPayload: track.id.uuidString
                    ) { volume in
                        engine.setVolume(Float(volume), for: track.id)
                    } onMute: {
                        engine.toggleMute(for: track.id)
                    } onSolo: { additive in
                        engine.toggleSolo(for: track.id, additive: additive)
                    }
                }
            }
        }
        .padding(10)
        .background(
            group.family.tint.opacity(targetedFamily == group.family ? 0.18 : 0.07),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(group.family.tint.opacity(targetedFamily == group.family ? 0.8 : 0.2), lineWidth: 1)
        }
        .dropDestination(for: String.self) { payloads, _ in
            moveTracks(payloads, to: group.family)
        } isTargeted: { isTargeted in
            updateDropTarget(group.family, isTargeted: isTargeted)
        }
    }

    private func family(for track: SongTrack) -> TrackFamily {
        song.trackFamilyOverrides.first(where: { $0.trackID == track.id })?.family
            ?? TrackFamily.classify(track.name)
    }

    private func moveTracks(_ payloads: [String], to family: TrackFamily) -> Bool {
        guard let payload = payloads.first,
              let trackID = UUID(uuidString: payload),
              let track = song.tracks.first(where: { $0.id == trackID }) else {
            return false
        }

        let automaticFamily = TrackFamily.classify(track.name)
        guard automaticFamily != .guides || family == .guides else {
            trackOrganizationError = "Click and Guide tracks must stay in the first group."
            return false
        }

        do {
            let override = family == automaticFamily ? nil : family
            try store.updateTrackFamilyOverride(for: song.id, trackID: trackID, family: override)
            trackOrganizationError = nil
            targetedFamily = nil
            return true
        } catch {
            trackOrganizationError = error.localizedDescription
            return false
        }
    }

    private func updateDropTarget(_ family: TrackFamily, isTargeted: Bool) {
        if isTargeted {
            targetedFamily = family
        } else if targetedFamily == family {
            targetedFamily = nil
        }
    }

    private func groupEditor(_ group: TrackGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Group name", text: Binding(
                    get: { groupNames[group.id] ?? group.name },
                    set: { groupNames[group.id] = $0 }
                ))
                .onSubmit { rename(group) }

                Button {
                    rename(group)
                } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderless)
                .help("Save group name")

                Button(role: .destructive) {
                    persist(song.trackGroups.filter { $0.id != group.id }, reloadRouting: true)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete group")
            }

            Picker("Output", selection: Binding(
                get: { engine.resolvedOutput(group.output) },
                set: { output in update(group.id, reloadRouting: true) { $0.output = output } }
            )) {
                ForEach(engine.availableOutputRoutes, id: \.self) { output in
                    Text(output.label(channelCount: engine.outputChannelCount)).tag(output)
                }
            }

            if engine.state != .loading, engine.resolvedOutput(group.output) != group.output {
                Text("Saved output unavailable; using Main.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Toggle("Keep Original Key", isOn: Binding(
                get: { group.keepsOriginalKey },
                set: { keepsOriginalKey in
                    update(group.id, reloadRouting: true) { $0.keepsOriginalKey = keepsOriginalKey }
                }
            ))
            .toggleStyle(.checkbox)
            .help("Keep these tracks at their original pitch when the song key changes")

            HStack {
                Text("Tracks")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(allTracksAssigned(to: group) ? "Deselect All" : "Select All") {
                    toggleAllTracks(in: group)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(song.tracks.isEmpty)
            }
            ForEach(song.tracks) { track in
                Toggle(track.name, isOn: Binding(
                    get: { group.trackIDs.contains(track.id) },
                    set: { assign(track.id, to: group.id, isAssigned: $0) }
                ))
                .toggleStyle(.checkbox)
                .lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 270, alignment: .topLeading)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func rename(_ group: TrackGroup) {
        let name = (groupNames[group.id] ?? group.name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            groupError = "Group name cannot be empty."
            return
        }
        groupNames[group.id] = name
        update(group.id, reloadRouting: false) { $0.name = name }
    }

    private func assign(_ trackID: UUID, to groupID: UUID, isAssigned: Bool) {
        var groups = song.trackGroups
        for index in groups.indices {
            groups[index].trackIDs.removeAll { $0 == trackID }
        }
        if isAssigned, let index = groups.firstIndex(where: { $0.id == groupID }) {
            groups[index].trackIDs.append(trackID)
        }
        persist(groups, reloadRouting: true)
    }

    private func allTracksAssigned(to group: TrackGroup) -> Bool {
        !song.tracks.isEmpty && song.tracks.allSatisfy { group.trackIDs.contains($0.id) }
    }

    private func toggleAllTracks(in group: TrackGroup) {
        let trackIDs = Set(song.tracks.map(\.id))
        let shouldAssign = !allTracksAssigned(to: group)
        var groups = song.trackGroups
        for index in groups.indices {
            groups[index].trackIDs.removeAll { trackIDs.contains($0) }
        }
        if shouldAssign, let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index].trackIDs = song.tracks.map(\.id)
        }
        persist(groups, reloadRouting: true)
    }

    private func update(_ groupID: UUID, reloadRouting: Bool, change: (inout TrackGroup) -> Void) {
        var groups = song.trackGroups
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        change(&groups[index])
        persist(groups, reloadRouting: reloadRouting)
    }

    private func persist(_ groups: [TrackGroup], reloadRouting: Bool) {
        do {
            try store.updateTrackGroups(for: song.id, groups: groups)
            groupError = nil
            if reloadRouting, let updatedSong = store.songs.first(where: { $0.id == song.id }) {
                engine.reloadRouting(song: updatedSong, from: store)
            }
        } catch {
            groupError = error.localizedDescription
        }
    }

    private func syncGroupNames() {
        groupNames = song.trackGroups.reduce(into: [:]) { names, group in
            names[group.id] = group.name
        }
    }
}

private struct TrackFamilyGroup: Identifiable {
    let family: TrackFamily
    let tracks: [SongTrack]

    var id: TrackFamily { family }
}

private extension TrackFamily {
    var title: String {
        switch self {
        case .drumsAndPercussion: "Drums & Percussion"
        case .bass: "Bass"
        case .guitars: "Guitars"
        case .keys: "Keys"
        case .strings: "Strings"
        case .windsAndBrass: "Winds & Brass"
        case .vocals: "Vocals"
        case .guides: "Click & Guides"
        case .other: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .drumsAndPercussion: "circle.grid.cross"
        case .bass: "waveform.path"
        case .guitars: "guitars.fill"
        case .keys: "pianokeys"
        case .strings: "music.note.list"
        case .windsAndBrass: "wind"
        case .vocals: "music.microphone"
        case .guides: "metronome.fill"
        case .other: "square.grid.2x2"
        }
    }

    var tint: Color {
        switch self {
        case .drumsAndPercussion: .orange
        case .bass: .purple
        case .guitars: .pink
        case .keys: .indigo
        case .strings: .green
        case .windsAndBrass: .yellow
        case .vocals: .cyan
        case .guides: .gray
        case .other: .blue
        }
    }

}
