import SwiftUI

struct MasterStrip: View {
    @Binding var volume: Double
    let tint: Color

    var body: some View {
        VStack(spacing: 10) {
            Text("Master")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 86, height: 34)
            VerticalFader(value: $volume, tint: tint)
                .frame(width: 48, height: 176)
            Text("\(Int(volume * 100))%")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text("MAIN")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .frame(width: 96)
    }
}
