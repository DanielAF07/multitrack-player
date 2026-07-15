import SwiftUI

struct VerticalFader: View {
    @Binding var value: Double
    var tint: Color = .cyan

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(1, max(0, value))
            let thumbY = (1 - clamped) * proxy.size.height
            let thumbHeight: CGFloat = 18

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 10)
                    .frame(maxHeight: .infinity)

                Capsule()
                    .fill(tint.opacity(0.8))
                    .frame(width: 10, height: max(0, proxy.size.height - thumbY))
                    .offset(y: thumbY)

                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.96))
                    .frame(width: 38, height: thumbHeight)
                    .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 2)
                    .offset(y: min(max(0, thumbY - thumbHeight / 2), proxy.size.height - thumbHeight))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let nextValue = 1 - (gesture.location.y / max(1, proxy.size.height))
                        value = min(1, max(0, nextValue))
                    }
            )
        }
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
