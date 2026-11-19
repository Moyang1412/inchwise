import AppKit

extension AppDelegate {
    @MainActor
    static func verifyReviewReportPresentation(review: MediaReviewWorkspaceView, tmp: URL) -> String? {
        review.qaReportText = "✓ 自检通过\n⚠️ 视频短边偏低\n✗ 未解决批注\n🎞️ 技术参数：960×540"
        guard let report = review.qaTextView.textStorage, review.qaEmptyOverlay.isHidden else {
            return "UI-4 report must replace its empty state"
        }
        var attachmentLabels: [String] = []
        report.enumerateAttribute(.attachment, in: NSRange(location: 0, length: report.length)) { attribute, _, _ in
            if let label = (attribute as? NSTextAttachment)?.image?.accessibilityDescription {
                attachmentLabels.append(label)
            }
        }
        let digit = (report.string as NSString).range(of: "960").location
        guard attachmentLabels == ["通过", "提醒", "失败", "信息"],
              digit != NSNotFound,
              report.attribute(.font, at: digit, effectiveRange: nil) as? NSFont == ThemeTokens.Typography.secondaryDigits else {
            return "UI-4 report must use status symbols and tabular digits for technical details"
        }

        for (file, contents, font) in [
            ("preview.swift", "let count = 3", ThemeTokens.Typography.code),
            ("preview.md", "三条修改意见", ThemeTokens.Typography.body),
        ] {
            let url = tmp.appendingPathComponent(file)
            do { try Data(contents.utf8).write(to: url) }
            catch { return "UI-4 could not write preview fixture: \(error)" }
            review.selectedAssetPath = url.path
            review.showPreview(path: url.path)
            let deadline = Date().addingTimeInterval(2)
            while review.textPreview.string != contents, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            guard review.textPreview.string == contents, review.textPreview.font == font, !review.textScroll.isHidden else {
                return "UI-4 expected format-specific preview font for \(file)"
            }
        }
        return nil
    }
}
