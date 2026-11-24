import Foundation

struct NoteMarkdownTable: Equatable {
    var rows: [[String]]
    var dividers: [String]

    var markdown: String {
        func row(_ cells: [String]) -> String {
            "| " + cells.map {
                $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "\n", with: " ")
            }.joined(separator: " | ") + " |"
        }
        return ([row(rows[0]), row(dividers)] + rows.dropFirst().map(row)).joined(separator: "\n")
    }
}

struct NoteMarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case blank, paragraph, heading(Int, String), quote(String), list(String, String, Bool?), divider
        case image(String, String), code(String, String), table(NoteMarkdownTable)
    }
    let range: NSRange
    let raw: String
    let kind: Kind
    var id: Int { range.location }
}

enum NotesMarkdown {
    private struct Line {
        let text: String
        let range: NSRange
        var trimmed: String { text.trimmingCharacters(in: .whitespaces) }
    }

    static func parse(_ source: String) -> [NoteMarkdownBlock] {
        let raw = source as NSString
        var lines: [Line] = []
        var offset = 0
        for value in source.components(separatedBy: "\n") {
            let size = (value as NSString).length
            lines.append(Line(text: value, range: NSRange(location: offset, length: size)))
            offset += size + 1
        }
        var blocks: [NoteMarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let start = index
            let line = lines[index]
            let kind: NoteMarkdownBlock.Kind
            if line.trimmed.isEmpty {
                kind = .blank
            } else if let (marker, count, language) = openingFence(line.text) {
                var body: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmed
                    if candidate.count >= count && candidate.allSatisfy({ $0 == marker }) { break }
                    body.append(lines[index].text)
                    index += 1
                }
                index = min(index, lines.count - 1)
                kind = .code(language, body.joined(separator: "\n"))
            } else if let heading = heading(line.text) {
                kind = heading
            } else if let table = table(at: index, lines: lines) {
                kind = .table(table.value)
                index = table.end
            } else if index + 1 < lines.count, let level = setext(lines[index + 1].trimmed), !startsBlock(line.text) {
                kind = .heading(level, line.trimmed)
                index += 1
            } else if isDivider(line.trimmed) {
                kind = .divider
            } else if let image = image(line.trimmed) {
                kind = image
            } else if let item = list(line.text) {
                kind = item
            } else if line.trimmed.hasPrefix(">") {
                var quote = [String(line.trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while index + 1 < lines.count, lines[index + 1].trimmed.hasPrefix(">") {
                    index += 1
                    quote.append(String(lines[index].trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                }
                kind = .quote(quote.joined(separator: "\n"))
            } else {
                while index + 1 < lines.count, !startsBlock(lines[index + 1].text),
                      table(at: index + 1, lines: lines) == nil,
                      (index + 2 >= lines.count || setext(lines[index + 2].trimmed) == nil) { index += 1 }
                kind = .paragraph
            }
            let range = NSRange(location: lines[start].range.location, length: NSMaxRange(lines[index].range) - lines[start].range.location)
            blocks.append(NoteMarkdownBlock(range: range, raw: raw.substring(with: range), kind: kind))
            index += 1
        }
        return blocks
    }

    private static func heading(_ value: String) -> NoteMarkdownBlock.Kind? {
        let line = value.drop(while: { $0 == " " })
        guard value.count - line.count <= 3 else { return nil }
        let count = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(count), let next = line.dropFirst(count).first, next.isWhitespace else { return nil }
        let title = String(line.dropFirst(count)).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"[ \t]+#+[ \t]*$"#, with: "", options: .regularExpression)
        return title.isEmpty ? nil : .heading(count, title)
    }

    private static func setext(_ text: String) -> Int? {
        guard let first = text.first, first == "=" || first == "-", text.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    private static func startsBlock(_ value: String) -> Bool {
        let line = value.trimmingCharacters(in: .whitespaces)
        return line.isEmpty || heading(value) != nil || openingFence(value) != nil || isDivider(line)
            || line.hasPrefix(">") || list(value) != nil || image(line) != nil
    }

    private static func openingFence(_ value: String) -> (Character, Int, String)? {
        let text = value.drop(while: { $0 == " " })
        guard value.count - text.count <= 3, let character = text.first, character == "`" || character == "~" else { return nil }
        let length = text.prefix(while: { $0 == character }).count
        guard length >= 3 else { return nil }
        let info = text.dropFirst(length).trimmingCharacters(in: .whitespaces)
        guard character != "`" || !info.contains("`") else { return nil }
        return (character, length, info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "")
    }

    private static func isDivider(_ value: String) -> Bool {
        let text = value.filter { !$0.isWhitespace }
        guard let first = text.first, "-*_".contains(first) else { return false }
        return text.count >= 3 && text.allSatisfy { $0 == first }
    }

    private static func list(_ value: String) -> NoteMarkdownBlock.Kind? {
        let text = value.drop(while: \.isWhitespace)
        let marker: String
        let body: Substring
        if let first = text.first, "-*+".contains(first), text.dropFirst().first?.isWhitespace == true {
            marker = "•"
            body = text.dropFirst().drop(while: \.isWhitespace)
        } else {
            let digits = text.prefix(while: \.isNumber)
            guard !digits.isEmpty, let point = text.dropFirst(digits.count).first, ".)".contains(point),
                  text.dropFirst(digits.count + 1).first?.isWhitespace == true else { return nil }
            marker = String(digits) + String(point)
            body = text.dropFirst(digits.count + 1).drop(while: \.isWhitespace)
        }
        for (prefix, checked) in [("[ ]", false), ("[x]", true), ("[X]", true)] where body.hasPrefix(prefix) {
            let tail = body.dropFirst(3)
            if tail.isEmpty || tail.first?.isWhitespace == true {
                return .list(marker, String(tail.drop(while: \.isWhitespace)), checked)
            }
        }
        return .list(marker, String(body), nil)
    }

    private static func image(_ text: String) -> NoteMarkdownBlock.Kind? {
        guard text.hasPrefix("!["), text.hasSuffix(")"), let end = text.range(of: "](") else { return nil }
        let title = String(text[text.index(text.startIndex, offsetBy: 2)..<end.lowerBound])
        let link = text[end.upperBound..<text.index(before: text.endIndex)].trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        return link.isEmpty ? nil : .image(title, link)
    }

    private static func table(at index: Int, lines: [Line]) -> (value: NoteMarkdownTable, end: Int)? {
        guard index + 1 < lines.count, let header = cells(lines[index].text), let dividers = cells(lines[index + 1].text),
              header.count == dividers.count, dividers.allSatisfy({
                  let cell = $0.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                  return !cell.isEmpty && cell.allSatisfy { $0 == "-" }
              }) else { return nil }
        var rows = [header]
        var cursor = index + 2
        while cursor < lines.count, let row = cells(lines[cursor].text), !startsBlock(lines[cursor].text) {
            rows.append(header.indices.map { row.indices.contains($0) ? row[$0] : "" })
            cursor += 1
        }
        return (NoteMarkdownTable(rows: rows, dividers: dividers), cursor - 1)
    }

    private static func cells(_ line: String) -> [String]? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.contains("|") else { return nil }
        var result: [String] = [], cell = "", escaped = false
        for character in text {
            if escaped {
                if character != "|" && character != "\\" { cell.append("\\") }
                cell.append(character); escaped = false
            } else if character == "\\" { escaped = true }
            else if character == "|" { result.append(cell.trimmingCharacters(in: .whitespaces)); cell = "" }
            else { cell.append(character) }
        }
        if escaped { cell.append("\\") }
        result.append(cell.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("|") { result.removeFirst() }
        if text.hasSuffix("|"), result.last?.isEmpty == true { result.removeLast() }
        return result.isEmpty ? nil : result
    }

    static func replace(_ range: NSRange, with value: String, in source: String) -> String? {
        let raw = source as NSString
        guard range.location <= raw.length, range.length <= raw.length - range.location else { return nil }
        return raw.replacingCharacters(in: range, with: value)
    }

    static func fenced(language: String, body: String) -> String {
        var longest = 2, run = 0
        for character in body {
            if character == "`" { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        let fence = String(repeating: "`", count: longest + 1)
        return fence + language + "\n" + body + "\n" + fence
    }
}
