import AppKit
import SwiftUI

struct TrackStrip: View {
    let track: SongTrack
    let mixState: TrackMixState?
    let tint: Color
    let dragPayload: String
    let onVolume: (Double) -> Void
    let onMute: () -> Void
    let onSolo: (Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(track.name)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 86, height: 34)
                .contentShape(Rectangle())
                .draggable(dragPayload)
                .help("Drag to move this track to another instrument family")

            VerticalFader(value: Binding(get: {
                Double(mixState?.volume ?? 1)
            }, set: onVolume), tint: tint)
            .frame(width: 48, height: 176)

            Text("\(Int((mixState?.volume ?? 1) * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Button("M") { onMute() }
                    .buttonStyle(.bordered)
                    .tint((mixState?.isMuted ?? false) ? .red : .gray)
                Button("S") {
                    let additive = NSEvent.modifierFlags.contains(.option)
                    onSolo(additive)
                }
                .buttonStyle(.bordered)
                .tint((mixState?.isSoloed ?? false) ? .yellow : .gray)
                .help("Solo. Option-click for multi-solo.")
            }
            .frame(height: 24)
        }
        .frame(width: 96)
    }
}
