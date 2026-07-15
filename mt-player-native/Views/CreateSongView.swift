import SwiftUI
import UniformTypeIdentifiers

struct CreateSongView: View {
    @Environment(\.dismiss) private var dismiss
    let store: LibraryStore
    @State private var name = ""
    @State private var author = ""
    @State private var bpm = 120
    @State private var key = "C"
    @State private var trackFiles: [URL] = []
    @State private var showingFileImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Create Song")
                .font(.title.bold())

            Form {
                TextField("Name", text: $name)
                TextField("Author", text: $author)
                Stepper("BPM: \(bpm)", value: $bpm, in: 1...300)
                TextField("Key", text: $key)

                Button("Import Tracks…") {
                    showingFileImporter = true
                }

                if !trackFiles.isEmpty {
                    List(trackFiles, id: \.self) { url in
                        Text(url.lastPathComponent)
                    }
                    .frame(height: 150)
                }
            }

            if store.isCreatingSong {
                ProgressView(store.creationStatus ?? "Importing…")
            }

            if let error = store.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create") {
                    Task {
                        await store.createSong(name: name, author: author, bpm: bpm, key: key, trackFiles: trackFiles)
                        if store.errorMessage == nil {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isCreatingSong || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || trackFiles.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result {
                trackFiles = urls
            }
        }
    }
}
