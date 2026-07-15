import SwiftUI

struct GuideSectionReviewView: View {
    @Environment(\.dismiss) private var dismiss

    let song: SongMetadata
    let store: LibraryStore
    let playbackState: LivePlaybackState
    let onLocateCue: (TimeInterval) -> Void
    let onApplied: () -> Void

    @State private var selectedTrackID: UUID?
    @State private var language: GuideLanguage
    @State private var countOffBars: GuideCountOffBars?
    @State private var proposal: GuideSectionProposal?
    @State private var selectedCandidateIDs = Set<String>()
    @State private var analysisStage: GuideAnalysisStage?
    @State private var analysisError: String?
    @State private var analysisTask: Task<Void, Never>?
    @State private var analysisGeneration = 0
    @State private var showsIgnoredPhrases = false
    @State private var confirmsReplacement = false
    @State private var showsCueManager = false

    init(
        song: SongMetadata,
        store: LibraryStore,
        playbackState: LivePlaybackState,
        onLocateCue: @escaping (TimeInterval) -> Void,
        onApplied: @escaping () -> Void
    ) {
        self.song = song
        self.store = store
        self.playbackState = playbackState
        self.onLocateCue = onLocateCue
        self.onApplied = onApplied
        _selectedTrackID = State(initialValue: Self.suggestedGuideTrack(in: song)?.id ?? song.tracks.first?.id)
        _language = State(initialValue: Locale.current.identifier.lowercased().hasPrefix("es") ? .spanish : .english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            configuration

            if let analysisStage {
                ProgressView(analysisStage.rawValue)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let analysisError {
                Text(analysisError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if let proposal {
                proposalContent(proposal)
            } else {
                ContentUnavailableView(
                    "Ready to Analyze",
                    systemImage: "waveform.badge.magnifyingglass",
                    description: Text("The Guide is transcribed on this Mac. macOS may download the selected language model before analysis.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            footer
        }
        .padding(20)
        .frame(minWidth: 820, minHeight: 560)
        .onDisappear {
            cancelAnalysis()
        }
        .onChange(of: selectedTrackID) { _, _ in resetProposal() }
        .onChange(of: language) { _, _ in resetProposal() }
        .onChange(of: countOffBars) { _, _ in resetProposal() }
        .onChange(of: playbackState) { _, state in
            guard state == .playing, analysisTask != nil else { return }
            cancelAnalysis(message: "Analysis stopped because playback started.")
        }
        .confirmationDialog(
            "Replace Existing Sections?",
            isPresented: $confirmsReplacement,
            titleVisibility: .visible
        ) {
            Button("Replace Sections", role: .destructive) {
                applyProposal(replacingExisting: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces all current sections with the selected Guide proposal.")
        }
        .sheet(isPresented: $showsCueManager, onDismiss: resetProposal) {
            GuideCueManagerView(store: store)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Auto Sections")
                    .font(.title2.bold())
                Text("Analyze \(song.name)'s Guide and review every boundary before saving.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Manage Cues...") {
                showsCueManager = true
            }
            .buttonStyle(.borderless)
            .disabled(analysisStage != nil)
            Button("Close") { dismiss() }
                .buttonStyle(.borderless)
        }
    }

    private var configuration: some View {
        HStack(spacing: 12) {
            Picker("Guide Track", selection: $selectedTrackID) {
                ForEach(song.tracks) { track in
                    Text(track.name).tag(Optional(track.id))
                }
            }
            .frame(maxWidth: .infinity)
            .disabled(analysisStage != nil)

            Picker("Language", selection: $language) {
                ForEach(GuideLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            }
            .frame(width: 180)
            .disabled(analysisStage != nil)

            Picker("Count-Off", selection: $countOffBars) {
                Text("Select").tag(GuideCountOffBars?.none)
                ForEach(GuideCountOffBars.allCases) { bars in
                    Text(bars.title).tag(Optional(bars))
                }
            }
            .frame(width: 150)
            .disabled(analysisStage != nil)

            Button(proposal == nil ? "Analyze" : "Analyze Again", action: analyze)
                .buttonStyle(.borderedProminent)
                .disabled(
                    selectedTrackID == nil || countOffBars == nil || analysisStage != nil || playbackState == .playing
                )
        }
    }

    @ViewBuilder
    private func proposalContent(_ proposal: GuideSectionProposal) -> some View {
        HStack(spacing: 16) {
            Label("\(proposal.countOffBars)-bar count-off", systemImage: "metronome")
            Label("Music starts at Bar \(proposal.musicalStartBar)", systemImage: "music.note")
            Label(proposal.language.title, systemImage: "character.bubble")
            Label("\(proposal.sections(including: selectedCandidateIDs).count) selected", systemImage: "square.stack.3d.up")
        }
        .font(.subheadline.weight(.semibold))

        if !proposal.warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(proposal.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(proposal.candidates) { candidate in
                    candidateRow(candidate)
                }

                if !proposal.ignoredPhrases.isEmpty {
                    DisclosureGroup(isExpanded: $showsIgnoredPhrases) {
                        VStack(spacing: 6) {
                            ForEach(proposal.ignoredPhrases) { phrase in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(formatTime(phrase.time))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 46, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(phrase.text)
                                        Text(phrase.reason)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Text("Ignored Guide Phrases (\(proposal.ignoredPhrases.count))")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func candidateRow(_ candidate: GuideSectionCandidate) -> some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { selectedCandidateIDs.contains(candidate.id) },
                set: { isSelected in
                    if isSelected {
                        selectedCandidateIDs.insert(candidate.id)
                    } else {
                        selectedCandidateIDs.remove(candidate.id)
                    }
                }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(candidate.title)
                        .font(.body.weight(.semibold))
                    Text("Bar \(candidate.startBar)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                }
                Text("\"\(candidate.cueText)\" at \(formatTime(candidate.cueTime))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(candidate.isRecommended ? "High" : "Review")
                .font(.caption2.weight(.bold))
                .foregroundStyle(candidate.isRecommended ? .green : .orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    (candidate.isRecommended ? Color.green : Color.orange).opacity(0.12),
                    in: Capsule()
                )

            Button {
                onLocateCue(candidate.cueTime)
            } label: {
                Image(systemName: "scope")
            }
            .buttonStyle(.borderless)
            .help("Locate spoken cue")
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    private var footer: some View {
        HStack {
            if playbackState == .playing {
                Text("Pause playback before analyzing the Guide.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !song.sections.isEmpty, proposal != nil {
                Text("Applying this proposal will replace \(song.sections.count) existing sections.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if analysisStage != nil {
                Button("Cancel Analysis") {
                    cancelAnalysis()
                }
            }

            if let proposal {
                Button(song.sections.isEmpty ? "Apply Sections" : "Replace Sections") {
                    if song.sections.isEmpty {
                        applyProposal(replacingExisting: false)
                    } else {
                        confirmsReplacement = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(proposal.sections(including: selectedCandidateIDs).isEmpty || analysisStage != nil)
            }
        }
    }

    private func analyze() {
        guard let selectedTrackID, let countOffBars else { return }
        cancelAnalysis()
        let generation = analysisGeneration
        proposal = nil
        selectedCandidateIDs = []
        analysisError = nil
        analysisStage = .preparingAssets

        analysisTask = Task {
            do {
                let result = try await store.proposeSectionsFromGuide(
                    for: song.id,
                    guideTrackID: selectedTrackID,
                    language: language,
                    countOffBars: countOffBars
                ) { stage in
                    await MainActor.run {
                        guard analysisGeneration == generation else { return }
                        analysisStage = stage
                    }
                }
                try Task.checkCancellation()
                guard analysisGeneration == generation else { return }
                proposal = result
                selectedCandidateIDs = Set(result.candidates.filter(\.isRecommended).map(\.id))
            } catch is CancellationError {
                // Cancellation is an expected user action.
            } catch {
                if analysisGeneration == generation {
                    analysisError = "\(error.localizedDescription) You can edit sections manually or retry when the speech model is available."
                }
            }
            if analysisGeneration == generation {
                analysisStage = nil
                analysisTask = nil
            }
        }
    }

    private func cancelAnalysis(message: String? = nil) {
        analysisGeneration += 1
        analysisTask?.cancel()
        analysisTask = nil
        analysisStage = nil
        if let message {
            analysisError = message
        }
    }

    private func resetProposal() {
        guard analysisStage == nil else { return }
        proposal = nil
        selectedCandidateIDs = []
        analysisError = nil
    }

    private func applyProposal(replacingExisting: Bool) {
        guard let proposal else { return }
        do {
            try store.applyGuideSectionProposal(
                proposal,
                including: selectedCandidateIDs,
                mode: replacingExisting ? .replaceExisting : .onlyIfEmpty
            )
            analysisError = nil
            onApplied()
            dismiss()
        } catch {
            analysisError = error.localizedDescription
        }
    }

    private func formatTime(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func suggestedGuideTrack(in song: SongMetadata) -> SongTrack? {
        if let namedGuide = song.tracks.first(where: { TrackFamily.isLikelySpokenGuide($0.name) }) {
            return namedGuide
        }
        return song.tracks.first { TrackFamily.classify($0.name) == .guides }
    }
}
