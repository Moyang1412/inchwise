import AppKit

/// 排期 › 新建 / 编辑排期选题，以及「对标 › 转为排期选题」联动跳转。
extension WorkspaceDetailController {
    func presentPublishScheduleSheet(
        defaultDay: String? = nil,
        defaultBrand: String? = nil,
        prefill: PublishScheduleSheet.Prefill? = nil,
        editing: PublishScheduleRecord? = nil,
        switchToScheduleOnSave: Bool = false
    ) {
        let mode: PublishScheduleSheet.Mode
        if let editing {
            mode = .edit(editing)
        } else {
            let day = defaultDay ?? publishCalendar.selectedDay
            mode = .create(defaultDay: day, defaultBrand: defaultBrand ?? publishCalendar.activeBrandFilter, prefill: prefill)
        }
        let sheet = PublishScheduleSheet(store: store, mode: mode)
        sheet.onSaved = { [weak self] saved in
            guard let self else { return }
            if switchToScheduleOnSave {
                self.onSelectMode?(.schedule)
            }
            self.publishCalendar.goTo(day: saved.scheduledDay)
            self.publishCalendar.reload()
            self.onMutated?()
        }
        sheet.onDeleted = { [weak self] _ in
            guard let self else { return }
            self.publishCalendar.reload()
            self.onMutated?()
        }
        publishScheduleSheet = sheet
        sheet.present(in: view.window) { [weak self] in
            self?.publishScheduleSheet = nil
        }
    }

    func deletePublishScheduleWithConfirmation(id: String) {
        guard let record = store.publishSchedule(id: id) else { return }
        let performDelete: () -> Void = { [weak self] in
            guard let self else { return }
            do {
                try self.store.deletePublishSchedule(id: id)
                self.publishCalendar.reload()
                self.onMutated?()
            } catch {
                self.showSaveFailure(error.localizedDescription)
            }
        }
        guard let window = view.window else {
            performDelete()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除排期「\(record.title)」？"
        alert.informativeText = "删除后不会影响已发布的视频记录。"
        alert.addButton(withTitle: "取消")
        let remove = alert.addButton(withTitle: "删除")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn { performDelete() }
        }
    }

    func convertBenchmarkToSchedule(_ video: BenchmarkVideo) {
        let prefill = BenchmarkWorkspaceView.schedulePrefill(for: video)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()).map(FollowerAPI.day) ?? FollowerAPI.day(Date())
        let defaultBrand = store.accounts.first(where: { $0.enabled && $0.platform == video.platform })?.brand
            ?? store.accounts.first(where: \.enabled)?.brand
        presentPublishScheduleSheet(
            defaultDay: tomorrow,
            defaultBrand: defaultBrand,
            prefill: prefill,
            switchToScheduleOnSave: true
        )
    }
}
