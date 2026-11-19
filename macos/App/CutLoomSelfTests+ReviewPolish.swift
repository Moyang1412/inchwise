import AppKit

extension AppDelegate {
    @MainActor
    static func verifyReviewActionRow(review: MediaReviewWorkspaceView, store: WorkspaceStore, root: URL) -> String? {
        review.frame = NSRect(x: 0, y: 0, width: 820, height: 760)
        let reviewFixture = root.appendingPathComponent("review-fixture.mp4")
        try? Data("review toolbar fixture".utf8).write(to: reviewFixture)
        _ = store.importAsset(at: reviewFixture)
        review.reload()
        review.layoutSubtreeIfNeeded()

        guard let row = review.subviews.compactMap({ $0 as? NSStackView }).first else {
            return "disclosure: missing review toolbar"
        }
        let buttons = row.arrangedSubviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        guard buttons.count == 4,
              buttons[0].title == "关联素材…",
              buttons[1].title == "退回修改", !buttons[1].isBordered,
              buttons[2].title == "审片通过", buttons[2] is AccentButton,
              let more = buttons[3] as? NSPopUpButton, let menu = more.menu else {
            return "disclosure: missing review toolbar actions"
        }
        let actionFrames = buttons.map { review.convert($0.bounds, from: $0) }
        let rowFrame = review.convert(row.bounds, from: row)
        let playerFrame = review.convert(review.playerStageView.bounds, from: review.playerStageView)
        guard actionFrames.allSatisfy({ abs($0.midY - rowFrame.midY) <= 1 }),
              zip(actionFrames, actionFrames.dropFirst()).allSatisfy({ $0.maxX <= $1.minX }),
              abs(rowFrame.minY - playerFrame.maxY - 16) <= 0.5 else {
            return "disclosure: review actions must be in one row 16 pt above the player"
        }

        let expectedActions = [
            #selector(MediaReviewWorkspaceView.runQATapped),
            #selector(MediaReviewWorkspaceView.auditAudioTapped),
            #selector(MediaReviewWorkspaceView.scanDirTapped),
        ]
        let menuActions = menu.items.dropFirst()
        guard menuActions.compactMap(\.action) == expectedActions, menuActions.allSatisfy({ $0.target === review }) else {
            return "disclosure: review toolbar menu routes changed"
        }
        var scannedDirectory = false
        review.onRequestScanDirectory = { scannedDirectory = true }
        menu.performActionForItem(at: 3)
        guard scannedDirectory else { return "disclosure: review scan menu action was not dispatched" }
        return nil
    }
}
