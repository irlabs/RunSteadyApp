import RunSteadyKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    static let brand = Color(hex: 0x17A866)
    static let brandDeep = Color(hex: 0x0B6B42)
    static let brandSoft = Color(hex: 0x8FE3B4)
    static let runColor = Color(hex: 0xFF6A45)
    static let walkColor = Color(hex: 0x1FB3D6)
    static let warmColor = Color(hex: 0xFFAE1A)
    static let coolColor = Color(hex: 0x7B6CFF)
    /// Exercise blocks (M1): playground strength, tabata.
    static let exerciseColor = Color(hex: 0xE0529C)
    static let ink = Color(hex: 0x10231A)

    /// Heart rate zone 1–5: easy blues and greens up to warm orange and red.
    static func zone(_ zone: Int) -> Color {
        switch zone {
        case ...1: Color(hex: 0x9AA8B8)
        case 2: .walkColor
        case 3: .brand
        case 4: .warmColor
        default: Color(hex: 0xFF4D6A)
        }
    }
}

extension SegmentKind {
    var color: Color {
        switch self {
        case .warmUp: .warmColor
        case .run: .runColor
        case .walk: .walkColor
        case .coolDown: .coolColor
        case .exercise: .exerciseColor
        }
    }

    var symbol: String {
        switch self {
        case .warmUp: "flame.fill"
        case .run: "figure.run"
        case .walk: "figure.walk"
        case .coolDown: "snowflake"
        case .exercise: "figure.strengthtraining.functional"
        }
    }
}

/// Proportional strip of coloured blocks, one per segment.
struct SegmentTimeline: View {
    struct Block: Identifiable {
        let id: Int
        let kind: SegmentKind
        let seconds: Int
    }

    let blocks: [Block]
    var height: CGFloat = 14
    var spacing: CGFloat = 2
    /// Seconds that fill the full width, shared by every bar on a screen that compares sessions (Plan, History),
    /// so a 5 min warm-up is equally long everywhere. nil: this bar fills the width on its own.
    var scale: Int?

    init(schedule: Schedule, height: CGFloat = 14, scale: Int? = nil) {
        blocks = schedule.plannedSegments.enumerated().map { Block(id: $0.offset, kind: $0.element.kind, seconds: $0.element.target) }
        self.height = height
        self.scale = scale
    }

    init(records: [SegmentRecord], height: CGFloat = 14, scale: Int? = nil) {
        blocks = records.enumerated().map { Block(id: $0.offset, kind: $0.element.kind, seconds: $0.element.actual) }
        self.height = height
        self.scale = scale
    }

    var total: Int { blocks.reduce(0) { $0 + $1.seconds } }

    var body: some View {
        GeometryReader { geo in
            let gaps = spacing * CGFloat(max(0, blocks.count - 1))
            // Shared scale: each block gets its time's share of the full width, minus its gap, so equal times
            // are equally long on every bar and the longest session fills the width.
            let unit = scale.map { geo.size.width / CGFloat(max(1, $0, total)) }
            let fit = max(0, geo.size.width - gaps) / CGFloat(max(1, total))
            HStack(spacing: spacing) {
                ForEach(blocks) { block in
                    RoundedRectangle(cornerRadius: height / 3.5, style: .continuous)
                        .fill(block.kind.color)
                        .frame(width: max(1.5, unit.map { $0 * CGFloat(block.seconds) - spacing } ?? fit * CGFloat(block.seconds)))
                }
            }
            .frame(width: geo.size.width, alignment: .leading)
        }
        .frame(height: height)
    }
}

/// Small coloured legend dot + label.
struct LegendDot: View {
    let kind: SegmentKind
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(kind.color).frame(width: 8, height: 8)
            Text(kind.title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
