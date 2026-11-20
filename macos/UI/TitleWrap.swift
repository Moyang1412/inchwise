import AppKit

/// Two-line titles broken near their middle instead of leaving one character on the second line.
enum TitleWrap {
    private static let unbreakable = ["为什么", "怎么", "什么", "这样", "那样", "一样", "总要", "起来", "出来", "一下", "一个",
                                      "我们", "你们", "他们", "可以", "不是", "没有", "如何", "其实", "原来", "到底", "最后"]

    /// The title with a line break where both lines come out about as long — after punctuation or a space when one is
    /// close — or unchanged when it fits on one line or won't fit on two anyway (then it truncates as before).
    static func balanced(_ text: String, font: NSFont, width: CGFloat) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        func measure(_ part: Substring) -> CGFloat { (String(part) as NSString).size(withAttributes: attributes).width }
        let characters = Array(text)
        guard width > 20, characters.count >= 4, measure(Substring(text)) > width - 2 else { return text }
        let total = measure(Substring(text))
        guard total < (width - 2) * 2 - 8 else { return text }
        var best: (index: Int, score: CGFloat)?
        let breakAfter: Set<Character> = ["，", "。", "、", "：", "？", "！", "｜", "|", " ", ",", ":", "?", "!", "·", "—", "）", ")", "」"]
        for index in 1..<characters.count {
            let head = text[..<text.index(text.startIndex, offsetBy: index)]
            let tail = text[text.index(text.startIndex, offsetBy: index)...]
            let headWidth = measure(head), tailWidth = measure(tail)
            guard headWidth <= width - 2, tailWidth <= width - 2 else { continue }
            // Never inside a Latin word or a number.
            let before = characters[index - 1], after = characters[index]
            if (before.isASCII && (before.isLetter || before.isNumber)) && (after.isASCII && (after.isLetter || after.isNumber)) { continue }
            var score = abs(headWidth - tailWidth)
            // Chinese has no spaces: don't cut through a common word (「为什 / 么」).
            let cuts = Self.unbreakable.contains { word in
                guard let range = text.range(of: word) else { return false }
                let start = text.distance(from: text.startIndex, to: range.lowerBound)
                return index > start && index < start + word.count
            }
            if cuts { score += font.pointSize * 4 }
            if breakAfter.contains(before) { score -= font.pointSize * 3 }
            if best == nil || score < best!.score { best = (index, score) }
        }
        guard let split = best?.index else { return text }
        let index = text.index(text.startIndex, offsetBy: split)
        return String(text[..<index]).trimmingCharacters(in: .whitespaces) + "\n" + String(text[index...]).trimmingCharacters(in: .whitespaces)
    }
}
