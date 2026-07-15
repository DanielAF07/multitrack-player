import SwiftUI

struct GuideCueManagerView: View {
    @Environment(\.dismiss) private var dismiss

    let store: LibraryStore

    @State private var selectedCueID: UUID?
    @State private var title = ""
    @State private var aliasesText = ""
    @State private var errorMessage: String?
    @State private var confirmsDeletion = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            HStack(alignment: .top, spacing: 16) {
                cueList
                editor
            }
        }
        .padding(20)
        .frame(minWidth: 720, minHeight: 460)
        .onChange(of: selectedCueID) { _, cueID in
            loadCue(cueID)
        }
        .confirmationDialog(
            "Delete Custom Cue?",
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete Cue", role: .destructive, action: deleteSelectedCue)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Built-in cues are unaffected.")
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Custom Guide Cues")
                    .font(.title2.bold())
                Text("These spoken aliases apply to every song in the library.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Close") { dismiss() }
                .buttonStyle(.borderless)
        }
    }

    private var cueList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Custom Cues")
                    .font(.headline)
                Spacer()
                Button {
                    beginNewCue()
                } label: {
                    Label("New", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }

            List(selection: $selectedCueID) {
                ForEach(store.guideCueDefinitions) { cue in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cue.title)
                            .font(.body.weight(.semibold))
                        Text(cue.aliases.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .tag(Optional(cue.id))
                }
            }
            .overlay {
                if store.guideCueDefinitions.isEmpty {
                    ContentUnavailableView(
                        "No Custom Cues",
                        systemImage: "text.badge.plus",
                        description: Text("Add a section name and the phrases the Guide may speak.")
                    )
                }
            }
        }
        .frame(width: 300)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selectedCueID == nil ? "New Cue" : "Edit Cue")
                .font(.headline)

            TextField("Section name", text: $title)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 5) {
                Text("Spoken aliases")
                    .font(.subheadline.weight(.semibold))
                TextEditor(text: $aliasesText)
                    .font(.body)
                    .frame(minHeight: 130)
                    .padding(6)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    }
                Text("Separate aliases with commas or new lines. The section name is also recognized automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Spacer()

            HStack {
                if selectedCueID != nil {
                    Button("Delete", role: .destructive) {
                        confirmsDeletion = true
                    }
                }
                Spacer()
                Button("Clear", action: beginNewCue)
                Button("Save Cue", action: saveCue)
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedAliases.isEmpty)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var parsedAliases: [String] {
        aliasesText
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func beginNewCue() {
        selectedCueID = nil
        title = ""
        aliasesText = ""
        errorMessage = nil
    }

    private func loadCue(_ cueID: UUID?) {
        guard let cueID,
              let cue = store.guideCueDefinitions.first(where: { $0.id == cueID }) else {
            return
        }
        title = cue.title
        aliasesText = cue.aliases.joined(separator: "\n")
        errorMessage = nil
    }

    private func saveCue() {
        do {
            let cue = GuideCueDefinition(
                id: selectedCueID ?? UUID(),
                title: title,
                aliases: parsedAliases
            )
            try store.saveGuideCueDefinition(cue)
            selectedCueID = cue.id
            loadCue(cue.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteSelectedCue() {
        guard let selectedCueID,
              let cue = store.guideCueDefinitions.first(where: { $0.id == selectedCueID }) else {
            return
        }
        do {
            try store.deleteGuideCueDefinition(cue)
            beginNewCue()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
