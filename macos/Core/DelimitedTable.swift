import Foundation

enum DelimitedTable {
    typealias Row = (lineNumber: Int, fields: [String], raw: String)
    typealias Table = (headers: [String], rows: [Row])
    static func parse(_ rawText: String, separator: Character? = nil) throws -> Table {
        var text = rawText
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        let firstLine = text.split(maxSplits: 1, whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
        let delimiter: Character = separator ?? ((!firstLine.contains(",") && firstLine.contains("\t")) ? "\t" : ",")

        var parsedRecords: [Row] = []
        var recordOffset = text.startIndex
        var currentFields: [String] = []
        var currentCell = ""
        var inQuotes = false
        var lineNum = 1
        var recordStartLine = 1

        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let ch: Character = character == "\r" || character == "\r\n" ? "\n" : character
            var next = text.index(after: index)
            if inQuotes {
                if ch == "\"" {
                    if next < text.endIndex && text[next] == "\"" {
                        currentCell.append("\"")
                        next = text.index(after: next)
                    } else {
                        inQuotes = false
                    }
                } else {
                    if ch == "\n" { lineNum += 1 }
                    currentCell.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == delimiter {
                    currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
                    currentCell = ""
                } else if ch == "\n" {
                    currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
                    let hasNonEmpty = currentFields.contains { !$0.isEmpty }
                    if hasNonEmpty {
                        parsedRecords.append((recordStartLine, currentFields, String(text[recordOffset..<index])))
                    }
                    currentFields = []
                    currentCell = ""
                    lineNum += 1
                    recordStartLine = lineNum
                    recordOffset = next
                } else {
                    currentCell.append(ch)
                }
            }
            index = next
        }
        if inQuotes { throw NSError(domain: "Inchwise.CSV", code: 1, userInfo: [NSLocalizedDescriptionKey: "第\(recordStartLine)行有未闭合的双引号，请修正后重新选文件。"] ) }
        if !currentCell.isEmpty || !currentFields.isEmpty {
            currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
            if currentFields.contains(where: { !$0.isEmpty }) {
                parsedRecords.append((recordStartLine, currentFields, String(text[recordOffset...])))
            }
        }

        guard let headerRecord = parsedRecords.first else {
            return ([], [])
        }
        let headers = headerRecord.fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (headers, Array(parsedRecords.dropFirst()))
    }
}
