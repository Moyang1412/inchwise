import Foundation

extension FollowerAPI {
    /// Validates a canonical YouTube channel ID (`UC...`) before constructing the public Atom feed URL.
    static func isYouTubeChannelID(_ value: String) -> Bool {
        value.range(of: #"^UC[A-Za-z0-9_-]{10,64}$"#, options: .regularExpression) != nil
    }

    /// Best-effort fetch of YouTube's official, zero-quota Atom RSS feed (`videos.xml?channel_id=...`).
    /// Supplies exact second-precision `publishedAt` dates, `/shorts/<id>` URLs, views, likes, and thumbnails
    /// for a channel's 15 newest uploads — including Shorts, whose TikHub list omits `published_time`.
    static func fetchYouTubeRSSWorks(
        channelID: String,
        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production
    ) async -> [FollowerWork] {
        let trimmed = channelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isYouTubeChannelID(trimmed),
              var components = URLComponents(string: "https://www.youtube.com/feeds/videos.xml") else {
            return []
        }
        components.queryItems = [URLQueryItem(name: "channel_id", value: trimmed)]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("application/atom+xml, application/xml, text/xml;q=0.9", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty, data.count <= 2 * 1024 * 1024 else {
                return []
            }
            return parseYouTubeRSSWorks(data)
        } catch {
            return []
        }
    }

    static func parseYouTubeRSSWorks(_ data: Data) -> [FollowerWork] {
        let delegate = YouTubeAtomParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { return [] }
        return delegate.works
    }

    /// Merges YouTube regular videos, Shorts, and official RSS entries by `work.id`, combining TikHub's full
    /// history with RSS's exact ISO-8601 `publishedAt`, `/shorts/` links, and fallback stats/covers.
    static func mergeYouTubeWorks(videos: [FollowerWork], shorts: [FollowerWork], rss: [FollowerWork]) -> [FollowerWork] {
        var order: [String] = []
        var byID: [String: FollowerWork] = [:]

        func insert(_ work: FollowerWork, fromRSS: Bool) {
            guard let existing = byID[work.id] else {
                order.append(work.id)
                byID[work.id] = work
                return
            }
            let preferredURL: String? = {
                if let incoming = work.url, incoming.contains("/shorts/") { return incoming }
                if let current = existing.url, current.contains("/shorts/") { return current }
                return fromRSS ? (existing.url ?? work.url) : (work.url ?? existing.url)
            }()
            // RSS carries exact second-precision ISO-8601 timestamps; TikHub lists often give relative dates or nil.
            let preferredDate = fromRSS ? (work.publishedAt ?? existing.publishedAt) : (existing.publishedAt ?? work.publishedAt)
            let mergedViews: Int? = {
                switch (existing.views, work.views) {
                case let (a?, b?): return max(a, b)
                case let (a?, nil): return a
                case let (nil, b?): return b
                case (nil, nil): return nil
                }
            }()
            let mergedLikes: Int? = {
                switch (existing.likes, work.likes) {
                case let (a?, b?): return max(a, b)
                case let (a?, nil): return a
                case let (nil, b?): return b
                case (nil, nil): return nil
                }
            }()
            let title = existing.title.isEmpty ? work.title : existing.title
            byID[work.id] = FollowerWork(
                id: existing.id,
                title: title,
                url: preferredURL,
                publishedAt: preferredDate,
                views: mergedViews,
                likes: mergedLikes,
                comments: existing.comments ?? work.comments,
                shares: existing.shares ?? work.shares,
                collects: existing.collects ?? work.collects,
                coverURL: existing.coverURL ?? work.coverURL
            )
        }

        for work in videos { insert(work, fromRSS: false) }
        for work in shorts { insert(work, fromRSS: false) }
        for work in rss { insert(work, fromRSS: true) }

        return order.compactMap { byID[$0] }.enumerated().sorted { a, b in
            switch (a.element.publishedAt, b.element.publishedAt) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }
}

private final class YouTubeAtomParser: NSObject, XMLParserDelegate {
    private(set) var works: [FollowerWork] = []

    private var inEntry = false
    private var currentElement = ""
    private var textBuffer = ""

    private var videoID = ""
    private var title = ""
    private var mediaTitle = ""
    private var linkURL: String?
    private var publishedText = ""
    private var coverURL: URL?
    private var views: Int?
    private var likes: Int?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        if name == "entry" {
            inEntry = true
            videoID = ""
            title = ""
            mediaTitle = ""
            linkURL = nil
            publishedText = ""
            coverURL = nil
            views = nil
            likes = nil
            return
        }
        guard inEntry else { return }
        currentElement = name
        textBuffer = ""

        if name == "link", (attributeDict["rel"] ?? "alternate").lowercased() == "alternate",
           let href = attributeDict["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = integrationWebURL(href),
           let host = parsed.host?.lowercased(),
           host == "youtube.com" || host.hasSuffix(".youtube.com") {
            linkURL = parsed.absoluteString
        } else if name == "media:thumbnail" || name == "thumbnail",
                  let raw = attributeDict["url"],
                  let url = FollowerAPI.allowedImageURL(raw) {
            if coverURL == nil { coverURL = url }
        } else if name == "media:statistics" || name == "statistics",
                  let rawViews = attributeDict["views"], let parsed = Int(rawViews), parsed >= 0 {
            views = parsed
        } else if name == "media:starrating" || name == "starrating",
                  let rawCount = attributeDict["count"], let parsed = Int(rawCount), parsed > 0 {
            likes = parsed
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inEntry, !currentElement.isEmpty else { return }
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "entry" {
            inEntry = false
            let trimmedID = videoID.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title.isEmpty ? mediaTitle : title).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedID.isEmpty, !resolvedTitle.isEmpty {
                let publishedAt = FollowerAPI.workDate(publishedText, allowEpoch: false)
                works.append(FollowerWork(
                    id: trimmedID,
                    title: resolvedTitle,
                    url: linkURL,
                    publishedAt: publishedAt,
                    views: views,
                    likes: likes,
                    comments: nil,
                    coverURL: coverURL
                ))
            }
            return
        }
        guard inEntry else { return }
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "yt:videoid", "videoid":
            if !value.isEmpty { videoID = value }
        case "title":
            if title.isEmpty && !value.isEmpty { title = value }
        case "media:title":
            if mediaTitle.isEmpty && !value.isEmpty { mediaTitle = value }
        case "published":
            if publishedText.isEmpty && !value.isEmpty { publishedText = value }
        default:
            break
        }
        currentElement = ""
        textBuffer = ""
    }
}
