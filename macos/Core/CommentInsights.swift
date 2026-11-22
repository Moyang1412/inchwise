import Foundation
import NaturalLanguage

/// 评论洞察: what viewers say about a video, read on this Mac — no model, no network. Which comments ask something
/// (the next video's topics), the words that keep coming up, and how many praise or complain, by a short word list
/// anyone can check. Comment text and names never leave the Mac.
struct CommentInsights: Equatable, Sendable {
    struct Question: Equatable, Sendable { let text: String; let likes: Int }
    struct WorkRef: Sendable { let accountID: String; let workID: String }

    let total: Int
    let questions: [Question]
    let questionCount: Int
    /// The words most comments use, with how many comments use each.
    let keywords: [(String, Int)]
    let praise: Int
    let complaints: Int

    static func == (a: CommentInsights, b: CommentInsights) -> Bool {
        a.total == b.total && a.questions == b.questions && a.questionCount == b.questionCount && a.praise == b.praise
            && a.complaints == b.complaints && a.keywords.map(\.0) == b.keywords.map(\.0) && a.keywords.map(\.1) == b.keywords.map(\.1)
    }

    static let praiseWords = ["喜欢", "好看", "很好", "真好", "太棒", "很棒", "厉害", "牛", "学到", "有用", "干货", "支持", "感谢", "谢谢", "讲得好",
                              "讲得清楚", "清楚", "爱了", "赞", "优秀", "精彩", "有意思", "有趣", "收藏了", "涨知识", "催更", "期待"]
    static let complaintWords = ["无聊", "啰嗦", "太长", "听不懂", "看不懂", "广告", "标题党", "失望", "没用", "拖沓", "声音小", "太快",
                                 "太慢", "尬", "难看", "差评", "取关", "割韭菜", "不对", "错了", "误导"]
    private static let questionMarkers = ["？", "?", "怎么", "为什么", "如何", "哪里", "哪个", "哪些", "多少", "能不能", "可以吗",
                                          "有没有", "是不是", "求", "请问"]
    /// Words too common to say anything about this video.
    private static let stopwords: Set<String> = ["这个", "那个", "就是", "什么", "我们", "你们", "他们", "自己", "一个", "没有", "可以",
                                                 "不是", "还是", "真的", "感觉", "觉得", "知道", "现在", "时候", "已经", "因为", "所以",
                                                 "但是", "如果", "这样", "那么", "怎么", "为什么", "如何", "视频", "up", "UP", "博主",
                                                 "这么", "这种", "一下", "一样", "还有", "然后", "其实", "应该", "以后", "之前", "哈哈",
                                                 "哈哈哈", "回复", "评论", "大家"]

    static func isQuestion(_ text: String) -> Bool { questionMarkers.contains(where: text.contains) }

    /// Every comment and reply, once each.
    static func make(_ comments: [WorkComment], keywordLimit: Int = 8, questionLimit: Int = 5) -> CommentInsights {
        let all = comments.flatMap { [$0] + ($0.replies ?? []) }
        var counts: [String: Int] = [:]
        let tokenizer = NLTokenizer(unit: .word)
        for comment in all {
            var words = Set<String>()
            let text = comment.text
            tokenizer.string = text
            tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
                let word = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                // Two characters or more, not a number or a stopword: a word that can say what the video is about.
                if word.count >= 2, !stopwords.contains(word), !word.allSatisfy(\.isNumber), word.contains(where: \.isLetter) {
                    words.insert(word)
                }
                return true
            }
            for word in words { counts[word, default: 0] += 1 }
        }
        // A word in a single comment is noise; ties go to the longer, then alphabetical.
        let keywords = counts.filter { $0.value >= 2 }
            .sorted { ($0.value, $0.key.count, $1.key) > ($1.value, $1.key.count, $0.key) }
            .prefix(keywordLimit).map { ($0.key, $0.value) }
        let asking = all.filter { isQuestion($0.text) }
        let questions = asking.sorted { ($0.likes ?? 0) > ($1.likes ?? 0) }.prefix(questionLimit)
            .map { Question(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), likes: $0.likes ?? 0) }
        let praise = all.filter { comment in praiseWords.contains(where: comment.text.contains) }.count
        let complaints = all.filter { comment in complaintWords.contains(where: comment.text.contains) }.count
        return CommentInsights(total: all.count, questions: Array(questions), questionCount: asking.count,
                               keywords: Array(keywords), praise: praise, complaints: complaints)
    }

    /// 「32 条评论里 9 条在提问 · 夸的 12 条、吐槽 2 条」
    var summary: String {
        var parts = ["\(total) 条评论里 \(questionCount) 条在提问"]
        if praise + complaints > 0 { parts.append("夸的 \(praise) 条、吐槽 \(complaints) 条") }
        return parts.joined(separator: " · ")
    }
}

@MainActor
extension WorkspaceStore {
    /// 评论洞察 over every video with pulled comments (one brand's, or all): the questions viewers ask most.
    func commentInsights(brand: String? = nil) async -> (insights: CommentInsights, works: Int)? {
        let refs = allPublishedWorks().filter { brand == nil || $0.brand == brand }
            .map { CommentInsights.WorkRef(accountID: $0.accountID, workID: $0.workID) }
        let root = appRoot
        return await Task.detached(priority: .utility) {
            var comments: [WorkComment] = []
            var works = 0
            for ref in refs {
                guard let file = WorkComments.load(root: root, accountID: ref.accountID, workID: ref.workID), !file.comments.isEmpty else { continue }
                comments += file.comments
                works += 1
            }
            guard !comments.isEmpty else { return nil }
            return (CommentInsights.make(comments, keywordLimit: 12, questionLimit: 8), works)
        }.value
    }
}
