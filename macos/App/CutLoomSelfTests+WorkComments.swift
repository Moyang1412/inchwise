import AppKit

extension AppDelegate {
    /// 评论区: the works list the browser helper reads, the comment file it writes (same name, dates with or without
    /// fractions), most-liked first, YouTube's 「约 2周前」, the run summary, and the section in 复盘.
    @MainActor
    static func checkWorkComments() -> String? {
        guard WorkComments.safeName("a/b:c") == "a_b_c", WorkComments.safeName("") == "_", WorkComments.safeName("..") == "__", WorkComments.safeName("a..b") == "a..b",
              WorkComments.safeName("acct_6288cd52-f483") == "acct_6288cd52-f483",
              WorkComments.slug(for: "bilibili") == "bilibili", WorkComments.slug(for: "小红书") == "xhs", WorkComments.slug(for: "视频号") == nil else {
            return "work-comments: file names or platform slugs differ from the sidecar's"
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-comments-\(UUID().uuidString)", isDirectory: true)
        let suite = "inchwise.selftest.comments.\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "评论测试")
        guard let account = store.accounts.first(where: { PanelUI.displayPlatformName($0.platform) == "B站" }) else {
            return "work-comments: no B站 account to hang the work on"
        }
        store.rawState["followerWorks"] = [account.id: [["id": "BVcomments1", "title": "评论测试作品", "pageIndex": 0, "comments": 3, "views": 100]]]
        do { try store.persist(reason: "work_comments_fixture") } catch { return "work-comments: persist \(error)" }

        let exported = store.exportAccountWorksJSON()
        guard let data = exported.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = json["accounts"] as? [[String: Any]],
              let works = rows.first(where: { $0["accountId"] as? String == account.id })?["works"] as? [[String: Any]],
              works.first?["id"] as? String == "BVcomments1", works.first?["comments"] as? Int == 3 else {
            return "work-comments: account-works export (\(exported.prefix(200)))"
        }

        let file = """
        {"schemaVersion":"inchwise-comments.v1","platform":"B站","accountId":"\(account.id)","workId":"BVcomments1","title":"评论测试作品",
         "fetchedAt":"2026-11-21T05:00:00.000Z","total":3,"truncated":false,"closed":false,"comments":[
          {"id":"1","author":"早到的人","authorId":"9","text":"开头那段太长了","time":"2026-11-20T08:00:00Z","likes":2,"ip":"河北","replyTotal":0,"replies":[]},
          {"id":"2","author":"点赞最多","authorId":"8","text":"第二个例子最好懂，前面那个太抽象了。如果能在开头先放一张对比图，再讲为什么白底更省电，我会更早明白你们在后台藏的那个秘密到底是什么，这样也不用倒回去重看一遍","time":"2026-11-20T09:30:00.000Z","likes":40,"ip":"北京","replyTotal":1,
           "replies":[{"id":"3","author":"墨点实验室","authorId":"1","text":"谢谢，下期多放几个","time":"2026-11-20T10:00:00.000Z","likes":1,"ip":"上海","replyTotal":0}]}
         ]}
        """
        let url = WorkComments.fileURL(root: root, accountID: account.id, workID: "BVcomments1")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        } catch { return "work-comments: write fixture \(error)" }
        guard let loaded = WorkComments.load(root: root, accountID: account.id, workID: "BVcomments1"),
              loaded.comments.count == 2, loaded.replyCount == 1,
              WorkComments.ordered(loaded.comments).map(\.id) == ["2", "1"] else {
            return "work-comments: comment file did not load, count or order"
        }
        let approx = WorkComment(id: "y", author: "", text: "", time: Date(), timeApproximate: true, timeText: "2周前",
                                 likes: nil, ip: nil, replyTotal: nil, replies: nil)
        guard WorkReviewView.commentTime(approx) == "约 2周前" else { return "work-comments: approximate time label" }

        let output = """
        {"墨点实验室":{"brand":"墨点实验室","accountBrand":"墨点实验室","platforms":{"bilibili":{"accountId":"a","works":2,"comments":31,"files":2,"truncated":1,"errors":["某条：没读到"]}}}}
        """
        guard let summary = WorkComments.summary(from: output), summary.hasPrefix("拉到 2 条作品的 31 条评论"),
              summary.contains("只拉了最新的一部分"), summary.contains("B站 · 某条：没读到"),
              WorkComments.summary(from: #"{"x":{"accountBrand":"莫扬Moyang","noAccounts":true,"platforms":{}}}"#)?.contains("莫扬Moyang：积微里没有") == true else {
            return "work-comments: run summary (\(WorkComments.summary(from: output) ?? "nil"))"
        }

        guard let defaults = UserDefaults(suiteName: suite) else { return "work-comments: defaults" }
        let view = WorkReviewView(store: store, defaults: defaults)
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        view.selectedWorkID = "B站:BVcomments1"
        view.renderDetail()
        func texts(_ v: NSView) -> [String] {
            var out: [String] = []
            if let field = v as? NSTextField { out.append(field.stringValue) }
            if let button = v as? NSButton { out.append(button.title) }
            for sub in v.subviews { out += texts(sub) }
            return out
        }
        let shown = texts(view.commentsHost)
        guard shown.contains("评论区"), shown.contains("点赞最多"), shown.contains(where: { $0.hasPrefix("第二个例子最好懂") }), shown.contains("谢谢，下期多放几个"),
              shown.contains("重新拉取"), shown.contains(where: { $0.hasPrefix("2 条 · 楼中楼 1 条") }),
              shown.contains(where: { $0.contains("只存在这台 Mac 上") }),
              let top = shown.firstIndex(of: "点赞最多"), let early = shown.firstIndex(of: "早到的人"), top < early else {
            return "work-comments: 复盘 section shows \(shown)"
        }
        // Long wrapped comments fill the column; they must not narrow the page to their own width.
        view.layoutSubtreeIfNeeded()
        let column = view.detailStack.frame.width
        guard column > 600, view.commentsHost.frame.width > column - 60, view.titleLabel.frame.width > column - 60 else {
            return "work-comments: comments narrowed the page (column \(column), comments \(view.commentsHost.frame.width))"
        }
        // A 楼中楼's text has room to show (it once collapsed to nothing inside the indented column).
        func field(_ v: NSView, _ prefix: String) -> NSTextField? {
            if let f = v as? NSTextField, f.stringValue.hasPrefix(prefix) { return f }
            for sub in v.subviews { if let f = field(sub, prefix) { return f } }
            return nil
        }
        guard let replyText = field(view.commentsHost, "谢谢，下期多放几个"), replyText.frame.width > column - 80, replyText.frame.height > 10 else {
            return "work-comments: reply text has no room (\(String(describing: field(view.commentsHost, "谢谢")?.frame)))"
        }
        // A thread with hundreds of 楼中楼 opened in full: the page builds at most `maxShownRows` rows, not every reply.
        let replies = (0..<400).map { #"{"id":"r\#($0)","author":"回复者","text":"楼中楼\#($0)","time":null,"replyTotal":0}"# }
        let busy = #"{"schemaVersion":"inchwise-comments.v1","platform":"B站","accountId":"a","workId":"BVcomments1","fetchedAt":"2026-11-21T05:00:00Z","total":401,"truncated":false,"comments":[{"id":"p","author":"楼主","text":"开头","time":null,"likes":1,"replyTotal":400,"replies":["# + replies.joined(separator: ",") + "]}]}"
        do { try Data(busy.utf8).write(to: url) } catch { return "work-comments: write busy fixture \(error)" }
        view.commentsExpandedWorkID = "B站:BVcomments1"
        view.renderDetail()
        let replyRows = texts(view.commentsHost).filter { $0.hasPrefix("楼中楼") }.count
        guard replyRows > 0, replyRows < WorkReviewView.maxShownRows, texts(view.commentsHost).contains(where: { $0.contains("其余在本机评论文件里") }) else {
            return "work-comments: an opened busy thread built \(replyRows) reply rows"
        }
        print("work-comments: PASS (export, file, order, approximate time, summary, 复盘 section, row budget)")
        return nil
    }
}
