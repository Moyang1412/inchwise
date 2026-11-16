import Foundation

struct PublicationPackage {
    let platform: String
    let releaseID: String
    let filename: String
    let payload: [String: Any]
}

protocol PlatformAdapter {
    var platformID: String { get }
    func prepare(episode: ContentItem, release: [String: Any], base: CoreSnapshot) -> PublicationPackage
}

enum PlatformSpecRegistry {
    static let supportedPlatforms = ["小红书", "抖音", "B站", "公众号", "视频号", "快手", "TikTok", "Instagram", "YouTube", "X"]

    struct Spec {
        let maxTitleChars: Int
        let maxBodyChars: Int
        let maxTags: Int
        let recommendedRatio: String
        let advice: String
    }

    static func spec(for platform: String) -> Spec {
        switch platform {
        case "小红书":
            return Spec(maxTitleChars: 20, maxBodyChars: 1000, maxTags: 10, recommendedRatio: "3:4", advice: "标题建议不超过 20 字；首图 3:4，顶部与右下角留出安全区。")
        case "抖音", "快手", "TikTok":
            return Spec(maxTitleChars: 30, maxBodyChars: 2000, maxTags: 5, recommendedRatio: "9:16", advice: "竖屏 9:16，右侧互动栏与底部文案区易遮挡，字幕避免贴边。")
        case "B站":
            return Spec(maxTitleChars: 80, maxBodyChars: 2000, maxTags: 10, recommendedRatio: "4:3 / 16:9", advice: "横屏封面优先 4:3 / 16:9 同裁，右下角有播放时长角标。")
        case "YouTube":
            return Spec(maxTitleChars: 100, maxBodyChars: 5000, maxTags: 15, recommendedRatio: "16:9", advice: "标题前 45 字符在信息流中最完整；缩略图右下角避开时间角标。")
        case "公众号":
            return Spec(maxTitleChars: 64, maxBodyChars: 20000, maxTags: 5, recommendedRatio: "2.35:1", advice: "主图 2.35:1，次图 1:1；正文支持深度分段。")
        case "视频号":
            return Spec(maxTitleChars: 16, maxBodyChars: 1000, maxTags: 6, recommendedRatio: "3:4", advice: "支持 3:4 或 6:7 信息流封面；短标题需 6–16 字（导出严格校验）。")
        case "Instagram":
            return Spec(maxTitleChars: 60, maxBodyChars: 2200, maxTags: 15, recommendedRatio: "9:16", advice: "Reels 建议 9:16，个人主页网格会裁成 4:5。")
        case "X":
            return Spec(maxTitleChars: 80, maxBodyChars: 280, maxTags: 4, recommendedRatio: "16:9", advice: "普通账号单条正文上限 280 字符；长文/视频注意首句钩子。")
        default:
            return Spec(maxTitleChars: 60, maxBodyChars: 5000, maxTags: 10, recommendedRatio: "16:9", advice: "请核对目标平台基础字数与画幅要求。")
        }
    }

    static func validate(
        platform: String,
        title: String,
        body: String,
        tags: [String],
        hasCoverOrVisual: Bool,
        unresolvedReviewNotes: Int,
        extraBlockers: [String] = []
    ) -> PlatformSpecCheck {
        let rule = spec(for: platform)
        var blockers: [String] = []
        var warnings: [String] = []

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty {
            blockers.append("标题为空")
        } else if trimmedTitle.count > rule.maxTitleChars {
            warnings.append("\(platform) 标题共 \(trimmedTitle.count) 字，建议 ≤ \(rule.maxTitleChars) 字（超出易被信息流折叠）")
        }

        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBody.isEmpty {
            warnings.append("正文/简介为空")
        } else if trimmedBody.count > rule.maxBodyChars {
            warnings.append("\(platform) 正文共 \(trimmedBody.count) 字，超过建议上限 \(rule.maxBodyChars) 字")
        }

        if platform == "视频号" && !trimmedTitle.isEmpty && trimmedTitle.count < 6 {
            warnings.append("视频号短标题仅 \(trimmedTitle.count) 字，建议 6–16 字")
        }
        if platform == "X" {
            let tweetText = trimmedTitle.isEmpty ? trimmedBody : (trimmedBody.isEmpty ? trimmedTitle : "\(trimmedTitle)\n\n\(trimmedBody)")
            let weight = PublishGateRules.xWeight(tweetText)
            if weight > rule.maxBodyChars {
                warnings.append("X 加权字符数 \(weight) 超过 \(rule.maxBodyChars)（汉字计 2、链接计 23）")
            }
        }
        if PublishGateRules.strictDomesticShortPlatforms.contains(platform) {
            for v in PublishGateRules.detectDomesticPromoViolations(text: "\(trimmedTitle)\n\(trimmedBody)") {
                warnings.append("\(platform) 提示：\(v.detail)")
            }
        }
        if platform == "YouTube", (trimmedTitle.contains("<") || trimmedTitle.contains(">") || trimmedBody.contains("<") || trimmedBody.contains(">")) {
            warnings.append("YouTube 提示：标题与简介禁止包含 < 或 >")
        }

        if tags.count > rule.maxTags {
            warnings.append("标签有 \(tags.count) 个，\(platform) 建议 ≤ \(rule.maxTags) 个")
        }

        if !hasCoverOrVisual {
            warnings.append("尚未配置封面图或包装候选（推荐比例 \(rule.recommendedRatio)）")
        }

        if unresolvedReviewNotes > 0 {
            blockers.append("仍有 \(unresolvedReviewNotes) 条未解决的审片时间码批注")
        }

        for extra in extraBlockers where !extra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !blockers.contains(extra) {
            blockers.append(extra)
        }

        return PlatformSpecCheck(
            platform: platform,
            isValid: blockers.isEmpty,
            blockers: blockers,
            warnings: warnings,
            maxTitleChars: rule.maxTitleChars,
            maxBodyChars: rule.maxBodyChars,
            maxTags: rule.maxTags,
            recommendedRatio: rule.recommendedRatio
        )
    }
}

/// Local staging adapter. It deliberately creates a reviewable package with
/// platform spec checks and never claims a remote platform accepted/published it.
final class LocalPlatformAdapter: PlatformAdapter {
    let platformID: String

    init(platformID: String) { self.platformID = platformID }

    func prepare(episode: ContentItem, release: [String: Any], base: CoreSnapshot) -> PublicationPackage {
        let releaseID = release["id"] as? String ?? "release:\(episode.id):\(platformID)"
        let safePlatform = platformID.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "_"
        }
        let filename = "release-\(releaseID.replacingOccurrences(of: ":", with: "-"))-\(String(safePlatform)).json"
        let selectedPackaging = episode.packagingOptions.first(where: { $0.isSelected }) ?? episode.packagingOptions.first
        let effectiveTitle = (release["variantTitle"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (selectedPackaging?.title.isEmpty == false ? selectedPackaging?.title : nil)
            ?? episode.title
        let effectiveBody = (release["variantBody"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? episode.body
        let effectiveTags = release["variantTags"] as? [String] ?? episode.tags
        let unresolvedNotes = episode.reviewNotes.filter { !$0.resolved }.count
        let hasCover = !(episode.coverImagePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let check = PlatformSpecRegistry.validate(
            platform: platformID,
            title: effectiveTitle,
            body: effectiveBody,
            tags: effectiveTags,
            hasCoverOrVisual: hasCover || selectedPackaging != nil || episode.assetCount > 0,
            unresolvedReviewNotes: unresolvedNotes
        )

        let payload: [String: Any] = [
            "protocol": "media-workbench/publication",
            "schemaVersion": "publication.v1",
            "kind": "staging",
            "platform": platformID,
            "releaseId": releaseID,
            "episodeId": episode.id,
            "title": effectiveTitle,
            "body": effectiveBody,
            "tags": effectiveTags,
            "coverText": selectedPackaging?.coverText ?? "",
            "hookText": selectedPackaging?.hookText ?? episode.coreHook,
            "recommendedRatio": check.recommendedRatio,
            "specCheck": [
                "isValid": check.isValid,
                "blockers": check.blockers,
                "warnings": check.warnings,
                "maxTitleChars": check.maxTitleChars,
                "maxBodyChars": check.maxBodyChars,
                "maxTags": check.maxTags,
            ],
            "scheduledAt": episode.scheduledAt ?? NSNull(),
            "sourceDirectory": episode.sourceDirectory ?? NSNull(),
            "assetCount": episode.assetCount,
            "totalBytes": episode.totalBytes,
            "release": release,
            "base": ["stateId": base.stateID, "revision": base.revision, "hash": base.hash],
            "status": "staged",
            "remoteWrite": false,
        ]
        return PublicationPackage(platform: platformID, releaseID: releaseID, filename: filename, payload: payload)
    }
}
