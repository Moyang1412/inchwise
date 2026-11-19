import AppKit

extension MainSplitViewController {
    func wirePipelineCallbacks() {
        listController.onAdvance = { [weak self] id in
            guard let self, let item = self.store.items.first(where: { $0.id == id }) else { return }
            self.detailController.onPipelineAction?(id, self.store.contentPipeline.nextAction(for: item, now: Date()))
        }
        detailController.onPipelineAction = { [weak self] id, action in
            guard let self else { return }
            let mode = action.workspaceMode
            self.switchMode(mode, itemID: id, showPostReviewDetail: mode == .insights) {
                self.detailController.focusPipelineAction(action.kind)
            }
        }
        detailController.onSelectScheduleDay = { [weak self] day in
            guard let self else { return }
            self.switchMode(.schedule) { self.detailController.selectCalendarDay(day) }
        }
        detailController.onBrowseAll = { [weak self] in
            guard let self else { return }
            self.switchMode(.studio) {
                self.listController.showAllStages()
                self.focusSearchField()
            }
        }
    }
}
