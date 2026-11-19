import Foundation

struct WorkReviewNote: Equatable {
    var localVideoPath: String? = nil
    var shortcomings = ""
    var improvements = ""
    var updatedAt: Date? = nil
}

extension WorkspaceStore {
    func workReview(workID: String) -> WorkReviewNote {
        let reviews = rawState["workReviews"] as? [String: [String: String]] ?? [:]
        guard let review = reviews[workID] else { return WorkReviewNote() }
        return WorkReviewNote(localVideoPath: review["localVideoPath"],
                              shortcomings: review["shortcomings"] ?? "",
                              improvements: review["improvements"] ?? "",
                              updatedAt: review["updatedAt"].flatMap { try? Date($0, strategy: Self.workReviewDateFormat) })
    }

    @discardableResult
    func saveWorkReview(_ note: WorkReviewNote, workID: String) -> Bool {
        guard !workID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let path = note.localVideoPath.flatMap(absoluteWorkVideoPath)
        var reviews = rawState["workReviews"] as? [String: [String: String]] ?? [:]
        let empty = path == nil && note.shortcomings.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && note.improvements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty {
            guard reviews.removeValue(forKey: workID) != nil else { return true }
        } else {
            let previous = reviews[workID]
            guard previous?["localVideoPath"] != path || previous?["shortcomings"] != note.shortcomings
                || previous?["improvements"] != note.improvements else { return true }
            var review = ["shortcomings": note.shortcomings, "improvements": note.improvements,
                          "updatedAt": Self.workReviewDateFormat.format(Date())]
            review["localVideoPath"] = path
            reviews[workID] = review
        }

        let before = rawState
        rawState["workReviews"] = reviews
        do {
            try persist(reason: "save_work_review")
        } catch {
            rawState = before
            reloadFromDiskAfterFailure()
            errorMessage = error.localizedDescription
            return false
        }
        errorMessage = nil
        notify()
        return true
    }

    private static let workReviewDateFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private func absoluteWorkVideoPath(_ path: String) -> String? {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : appRoot.appendingPathComponent(expanded)
        return url.standardizedFileURL.path
    }
}
