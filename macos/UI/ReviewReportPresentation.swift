import AppKit

struct ReviewReportPresentation {
    private enum Status {
        case passed, warning, failed, information

        var symbol: (name: String, label: String, color: NSColor) {
            switch self {
            case .passed: return ("checkmark.circle", "通过", .systemGreen)
            case .warning: return ("exclamationmark.triangle", "提醒", .systemOrange)
            case .failed: return ("xmark.octagon", "失败", .systemRed)
            case .information: return ("info.circle", "信息", .secondaryLabelColor)
            }
        }

        var attachment: NSAttributedString? {
            let (name, label, color) = symbol
            let style = NSImage.SymbolConfiguration(pointSize: ThemeTokens.Typography.body.pointSize, weight: .regular)
                .applying(.init(paletteColors: [color]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(style) else { return nil }
            let attachment = NSTextAttachment(data: nil, ofType: nil)
            attachment.image = image
            attachment.bounds = NSRect(x: 0, y: -2, width: 15, height: 15)
            return NSAttributedString(attachment: attachment)
        }
    }

    private struct Line {
        let message: String
        let status: Status?
        let isHeading: Bool

        init(_ text: String) {
            if text.hasPrefix("— "), text.hasSuffix(" —") {
                message = String(text.dropFirst(2).dropLast(2))
                isHeading = true
                status = nil
                return
            }
            isHeading = false
            // Core and the media tools prefix check lines for plain-text clients.
            let marker = text.prefix(1).replacingOccurrences(of: "\u{FE0F}", with: "")
            switch marker {
            case "✓", "✅", "✔": status = .passed
            case "⚠", "✂": status = .warning
            case "✕", "✗", "❌": status = .failed
            case "🎞", "🔊", "🔈", "🎙": status = .information
            default:
                message = text
                if text.hasPrefix("人工审阅已通过") || text.hasPrefix("已从视频") || text.hasPrefix("已更新封面") {
                    status = .passed
                } else if text.hasPrefix("审阅已退回修改") {
                    status = .warning
                } else if text.hasPrefix("还有") || text.hasPrefix("未找到目标内容") || text.hasPrefix("写入人工审阅失败")
                            || text.hasPrefix("未保存封面") {
                    status = .failed
                } else {
                    status = nil
                }
                return
            }
            message = text.dropFirst().trimmingCharacters(in: .whitespaces)
        }

        var plainText: String {
            switch status {
            case .warning, .failed: return "\(status?.symbol.label ?? "")：\(message)"
            default: return message
            }
        }
    }

    private static let digits = try? NSRegularExpression(pattern: #"\p{Nd}+"#)
    private let lines: [Line]

    init(_ report: String) {
        lines = report.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map(Line.init)
    }

    var isEmpty: Bool { lines.isEmpty }
    var plainText: String { lines.map(\.plainText).joined(separator: "\n") }

    var attributedText: NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            let start = result.length
            let body = ThemeTokens.Typography.body
            let secondary = ThemeTokens.Typography.secondary
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = ThemeTokens.Spacing.xs
            if line.isHeading {
                paragraph.paragraphSpacingBefore = index > 0 ? ThemeTokens.Spacing.sm : 0
            }
            if let attachment = line.status?.attachment {
                let indent: CGFloat = 22
                paragraph.headIndent = indent
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                result.append(attachment)
                result.append(NSAttributedString(string: "\t"))
            }
            if line.status != nil, let separator = line.message.firstIndex(of: "：") {
                append(String(line.message[...separator]), font: body, color: .labelColor,
                       digits: ThemeTokens.Typography.bodyDigits, to: result)
                append(String(line.message[line.message.index(after: separator)...]), font: secondary,
                       color: .secondaryLabelColor, digits: ThemeTokens.Typography.secondaryDigits, to: result)
            } else {
                append(line.message, font: line.isHeading ? secondary : body,
                       color: line.isHeading ? .secondaryLabelColor : .labelColor,
                       digits: line.isHeading ? ThemeTokens.Typography.secondaryDigits : ThemeTokens.Typography.bodyDigits,
                       to: result)
            }
            result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: result.length - start))
        }
        return result
    }

    private func append(_ text: String, font: NSFont, color: NSColor, digits: NSFont, to output: NSMutableAttributedString) {
        let part = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        Self.digits?.enumerateMatches(in: text, range: NSRange(location: 0, length: part.length)) { match, _, _ in
            guard let match else { return }
            part.addAttribute(.font, value: digits, range: match.range)
        }
        output.append(part)
    }
}
