import SwiftUI

struct SectionPopoverView: View {
    @Binding var draft: SectionPopoverDraft
    let errorMessage: String?
    let onSave: () -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            Picker("Section", selection: $draft.preset) {
                ForEach(SectionTitlePreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }

            if draft.preset == .custom {
                TextField("Title", text: $draft.customTitle)
                    .textFieldStyle(.roundedBorder)
            }

            Stepper("Start Bar \(draft.startBar)", value: $draft.startBar, in: 1...9999)
            Stepper("Beat \(draft.startBeatInBar)", value: $draft.startBeatInBar, in: 1...4)
            Stepper("Length Bars \(draft.lengthBars)", value: $draft.lengthBars, in: 1...9999)
            Stepper("Extra Beats \(draft.extraBeats)", value: $draft.extraBeats, in: 0...3)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if isEditing {
                    Button("Delete", role: .destructive, action: onDelete)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Save", action: onSave)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var isEditing: Bool {
        if case .edit = draft.mode { return true }
        return false
    }

    private var title: String {
        isEditing ? "Edit Section" : "New Section"
    }
}
