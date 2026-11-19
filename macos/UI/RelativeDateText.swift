import Foundation

/// Human dates for lists and captions: 「今天 14:20」「昨天」「3 天前」「11月10日」. Exact time goes in the tooltip.
enum RelativeDateText {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = format
        return formatter
    }
    private static let time = formatter("HH:mm")
    private static let monthDay = formatter("M月d日")
    private static let yearMonthDay = formatter("yyyy年M月d日")
    private static let full = formatter("yyyy年M月d日 HH:mm")

    static func string(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: return "今天 \(time.string(from: date))"
        case 1: return "昨天"
        case -1: return "明天 \(time.string(from: date))"
        case 2...6: return "\(days) 天前"
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return (sameYear ? monthDay : yearMonthDay).string(from: date)
        }
    }

    static func tooltip(for date: Date) -> String { full.string(from: date) }
}
