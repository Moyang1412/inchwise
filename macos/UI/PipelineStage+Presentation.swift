import AppKit

extension PipelineStage {
    var dotColor: NSColor {
        switch self {
        // One distinct system hue per stage, so a row's dot alone tells where it is.
        case .idea: return .systemPurple
        case .script: return .systemIndigo
        case .media: return .systemTeal
        case .review: return .systemOrange
        case .scheduled: return .systemBlue
        case .published: return .systemGreen
        case .retro: return .systemGray
        }
    }
}
