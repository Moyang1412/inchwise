import Foundation

/// 抖音 has no title of its own in the list we fetch: `desc` is the whole post — 「标题 正文……\n#话题 #话题」, up to
/// several hundred characters. The title is what comes before the first break in the first line; the rest is the
/// caption, kept for the 复盘 page. Other platforms send a real title and pass through unchanged.
enum WorkTitle {
    /// Longest a title may run before it's cut with 「…」 when nothing marks where it ends.
    static let longest = 40
    /// A break closer to the start than this is inside the title (「恭喜 BLG 拿下 …」), not after it.
    static let shortest = 6

    static func split(_ raw: String, platform: String) -> (title: String, caption: String?) {
        // Every work list is built through here (thousands of rows): other platforms pass straight through.
        guard platform == "抖音" else { return (raw, nil) }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // The first line with words in it: a post can open with a line of nothing but topics.
        guard let first = lines.first(where: { !withoutHashtags($0).isEmpty }) else {
            // Only topics (「#摄影 #夜景」): they are the title, nothing is left for a caption.
            return (lines.first ?? text, nil)
        }

        let line = withoutHashtags(first)
        let chars = Array(line)
        var title = line
        var cut: Int?
        // The first space that ends a sentence (「…冷场？ 街头实验」) or sits between two runs of Chinese
        // (「…越排越长 前两个人」), far enough in to be past the start of the title.
        for index in chars.indices where isSpace(chars[index]) && index >= shortest && index <= longest {
            let before = chars[index - 1], after = chars.indices.contains(index + 1) ? chars[index + 1] : " "
            if isClosingPunctuation(before) || (isHan(before) && (isHan(after) || after.isNumber || isOpeningQuote(after))) {
                cut = index
                break
            }
        }
        if let cut {
            title = String(chars[..<cut]).trimmingCharacters(in: .whitespaces)
        } else if chars.count > longest {
            title = String(chars.prefix(longest - 10)).trimmingCharacters(in: .whitespaces) + "…"
        }
        if title.isEmpty { title = String(chars.prefix(longest)) }

        // The caption: everything after the title, without a repeat of the title at its start (「X X」 is common).
        var rest = text
        if let range = rest.range(of: title) { rest.removeSubrange(rest.startIndex..<range.upperBound) }
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.hasPrefix(title) { rest = String(rest.dropFirst(title.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        if title.hasSuffix("…") { rest = text }
        return (title, rest.isEmpty ? nil : rest)
    }

    /// 「…越排越长 #信息瀑布 #排队」 → 「…越排越长」.
    static func withoutHashtags(_ line: String) -> String {
        line.split(whereSeparator: { $0.isWhitespace })
            .filter { !$0.hasPrefix("#") && !$0.hasPrefix("＃") }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func isSpace(_ c: Character) -> Bool { c == " " || c == "\u{3000}" || c == "\u{00A0}" }

    private static func isClosingPunctuation(_ c: Character) -> Bool { "！？!?。」』”）)…".contains(c) }

    private static func isOpeningQuote(_ c: Character) -> Bool { "「『“（(".contains(c) }

    private static func isHan(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) } ?? false
    }
}
