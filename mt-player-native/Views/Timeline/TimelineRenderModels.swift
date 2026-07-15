import SwiftUI

struct TimelineSection: Identifiable {
    let id: String
    let sectionID: UUID
    let title: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let color: Color
}

struct TimelineSectionFrame: Identifiable {
    let id: String
    let sectionID: UUID
    let title: String
    let color: Color
    let x: CGFloat
    let width: CGFloat
    let showsLabel: Bool
    let isBeingDragged: Bool
    let isActive: Bool
}

struct TimelineTimeTick: Identifiable {
    let id: String
    let time: TimeInterval
    let labelX: CGFloat
    let alignment: Alignment
}

struct TimelineBeatLine: Identifiable {
    let id: String
    let x: CGFloat
    let isMeasure: Bool
}
