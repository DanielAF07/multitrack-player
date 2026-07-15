import SwiftUI

struct TimelineSectionBackground: View {
    let section: TimelineSectionFrame

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(section.color.opacity(section.isBeingDragged ? 0.22 : (section.isActive ? 0.18 : 0.10)))
            .overlay(alignment: .topLeading) {
                if section.showsLabel {
                    Text(section.title)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(section.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(section.color.opacity(0.18), in: Capsule())
                        .padding(8)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(section.color.opacity(section.isBeingDragged || section.isActive ? 0.95 : 0.55),
                            lineWidth: section.isBeingDragged || section.isActive ? 1.8 : 1)
            }
    }
}
