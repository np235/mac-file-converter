import Foundation

/// A small Markdown to HTML converter covering everyday writing:
/// headings, lists, quotes, code, tables, bold, italic, links and pictures.
public enum Markdown {

    public static func html(_ source: String, title: String) -> String {
        page(body: body(source), title: title)
    }

    static func page(body: String, title: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>
        body { font: 12pt/1.55 -apple-system, Helvetica, sans-serif; max-width: 44em; margin: 0 auto; padding: 8px; }
        h1, h2, h3 { line-height: 1.25; }
        pre { background: #f4f4f4; padding: 10px; white-space: pre-wrap; }
        code { font-family: Menlo, monospace; font-size: 0.92em; }
        blockquote { border-left: 3px solid #bbb; margin-left: 0; padding-left: 12px; color: #555; }
        table { border-collapse: collapse; } td, th { border: 1px solid #bbb; padding: 4px 8px; }
        img { max-width: 100%; }
        </style></head><body>
        \(body)
        </body></html>

        """
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Plain words that Markdown won't mistake for formatting.
    static func escapeMarkdown(_ text: String) -> String {
        var result = ""
        for char in text {
            if "\\`*_[]<>#|".contains(char) { result.append("\\") }
            result.append(char)
        }
        // A line starting "- " or "1. " would become a list.
        if let first = result.first, "-+".contains(first) { result = "\\" + result }
        if result.range(of: #"^\d+\."#, options: .regularExpression) != nil,
           let dot = result.firstIndex(of: ".") {
            result.insert("\\", at: dot)
        }
        return result
    }

    static func body(_ source: String) -> String {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        lines.append("")
        var html: [String] = []
        var paragraph: [String] = []
        var list: String?
        var quote: [String] = []
        var code: [String]?
        var table: [[String]] = []

        func flush() {
            if !paragraph.isEmpty {
                html.append("<p>\(inline(paragraph.joined(separator: "\n")))</p>")
                paragraph = []
            }
            if let open = list {
                html.append("</\(open)>")
                list = nil
            }
            if !quote.isEmpty {
                html.append("<blockquote>\(body(quote.joined(separator: "\n")))</blockquote>")
                quote = []
            }
            if !table.isEmpty {
                var rows = "<table>"
                for (index, row) in table.enumerated() {
                    let tag = index == 0 ? "th" : "td"
                    rows += "<tr>" + row.map { "<\(tag)>\(inline($0))</\(tag)>" }.joined() + "</tr>"
                }
                html.append(rows + "</table>")
                table = []
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if trimmed.hasPrefix("```") {
                    html.append("<pre><code>\(escape(code!.joined(separator: "\n")))</code></pre>")
                    code = nil
                } else {
                    code!.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flush()
                code = []
            } else if trimmed.isEmpty {
                flush()
            } else if let heading = trimmed.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flush()
                let level = trimmed.distance(from: heading.lowerBound, to: heading.upperBound) - 1
                html.append("<h\(level)>\(inline(String(trimmed[heading.upperBound...])))</h\(level)>")
            } else if trimmed.range(of: #"^([-*_])( ?\1){2,}$"#, options: .regularExpression) != nil {
                flush()
                html.append("<hr>")
            } else if trimmed.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(String(trimmed.dropFirst().drop(while: { $0 == " " })))
            } else if let marker = trimmed.range(of: #"^([-*+]|\d+[.)]) "#, options: .regularExpression) {
                let kind = trimmed.first!.isNumber ? "ol" : "ul"
                if list != kind {
                    flush()
                    html.append("<\(kind)>")
                    list = kind
                }
                html.append("<li>\(inline(String(trimmed[marker.upperBound...])))</li>")
            } else if trimmed.hasPrefix("|") {
                if table.isEmpty { flush() }
                let cells = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                // Skips the |---|---| divider.
                if !cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) {
                    table.append(cells)
                }
            } else {
                if list != nil || !quote.isEmpty || !table.isEmpty { flush() }
                paragraph.append(trimmed)
            }
        }
        if let code { html.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>") }
        return html.joined(separator: "\n")
    }

    private static func inline(_ text: String) -> String {
        // Code spans are set aside so their contents aren't formatted.
        let parts = escape(text).components(separatedBy: "`")
        return parts.enumerated().map { index, part in
            if index % 2 == 1 && index < parts.count - 1 { return "<code>\(part)</code>" }
            var result = index % 2 == 1 ? "`" + part : part
            let rules: [(String, String)] = [
                (#"!\[([^\]]*)\]\(([^)\s]+)\)"#, "<img src=\"$2\" alt=\"$1\">"),
                (#"\[([^\]]+)\]\(((?!javascript:)[^)\s]+)\)"#, "<a href=\"$2\">$1</a>"),
                (#"\*\*(.+?)\*\*"#, "<strong>$1</strong>"),
                (#"__(.+?)__"#, "<strong>$1</strong>"),
                (#"\*(?!\s)(.+?)\*"#, "<em>$1</em>"),
                (#"(?<![\w/])_(?!\s)(.+?)_(?!\w)"#, "<em>$1</em>"),
                (#"~~(.+?)~~"#, "<del>$1</del>"),
            ]
            for (pattern, template) in rules {
                result = result.replacingOccurrences(of: pattern, with: template,
                                                     options: .regularExpression)
            }
            return result
        }.joined()
    }
}
