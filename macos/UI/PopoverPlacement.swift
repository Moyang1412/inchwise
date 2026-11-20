import AppKit

/// Every card 积微 pops up opens the same way: below what was clicked, arrow on top. Edges are named per view
/// (`.maxY` is the bottom of a flipped view and the top of an unflipped one), so callers say "below", not an edge.
enum PopoverPlacement {
    static func showBelow(_ popover: NSPopover, rect: NSRect? = nil, of view: NSView) {
        popover.show(relativeTo: rect ?? view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }

    /// Room under `rect` (in `view`) down to the bottom of its screen, less the arrow and a margin. A card taller than
    /// this would make AppKit flip it above or beside the anchor, so tall cards cap themselves to it and scroll.
    static func roomBelow(_ rect: NSRect? = nil, of view: NSView) -> CGFloat {
        guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return .greatestFiniteMagnitude }
        let onScreen = window.convertToScreen(view.convert(rect ?? view.bounds, to: nil))
        return onScreen.minY - screen.visibleFrame.minY - 30
    }
}
