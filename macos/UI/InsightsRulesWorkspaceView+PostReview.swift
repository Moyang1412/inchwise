import AppKit

extension InsightsRulesWorkspaceView {
    @objc func editPostReviewConclusion() {
        guard let item = store.selectedItem else { return }
        let existing = store.postReviewConclusion(itemID: item.id)
        let alert = NSAlert()
        alert.messageText = "复盘结论 · \(item.title)"
        alert.informativeText = "分开记录看到的数据、你的解释和下一条要验证的动作。"
        let save = alert.addButton(withTitle: "保存结论")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "保存并创建后续选题")

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 260))
        let layout = NSStackView()
        layout.orientation = .vertical
        layout.alignment = .width
        layout.spacing = 7
        let fields = [("证据（快照日期、指标或对照作品）", "evidence"), ("我的判断（含不确定处）", "judgment"), ("下条试什么", "nextStep")].map { label, key in
            let (scroll, text) = PanelUI.makeTextView(font: .systemFont(ofSize: 13), inset: NSSize(width: 6, height: 4))
            scroll.heightAnchor.constraint(equalToConstant: 54).isActive = true
            text.string = existing[key] ?? ""
            text.setAccessibilityLabel(label)
            layout.addArrangedSubview(NSTextField(labelWithString: label))
            layout.addArrangedSubview(scroll)
            return text
        }
        PanelUI.pinFill(layout, inside: accessory)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = fields.first

        while true {
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn || response == .alertThirdButtonReturn else { return }
            do {
                guard try store.savePostReviewConclusion(itemID: item.id, evidence: fields[0].string, judgment: fields[1].string, nextStep: fields[2].string) else {
                    alert.informativeText = "请填写三项；若没有足够样本，可在证据栏注明。"
                    if !store.items.contains(where: { $0.id == item.id }) { return }
                    continue
                }
                onMutated?()
                if response == .alertThirdButtonReturn {
                    let nextStep = fields[2].string
                    let create = { [self] in createFollowUp(source: item, nextStep: nextStep) }
                    if let beforeCreatingFollowUp { beforeCreatingFollowUp(create) } else { create() }
                }
                return
            } catch {
                alert.informativeText = "保存失败：\(error.localizedDescription)"
                save.title = "重试保存"
            }
        }
    }

    private func createFollowUp(source: ContentItem, nextStep: String) {
        let previous = store.selectedID
        store.createItem(title: "后续：\(source.title)", body: nextStep, kind: "video", tags: ["复盘衍生"], sourceReviewItemID: source.id)
        if let id = store.selectedID, id != previous, store.errorMessage == nil {
            onOpenFollowUp?(id)
        } else {
            onMutated?()
        }
    }
}
