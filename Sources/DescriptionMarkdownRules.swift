import Foundation

// Keep the stored description as plain Markdown; list editing never rewrites other paragraphs.
enum DescriptionMarkdown {
    static func newline(in text:String,selection:NSRange) -> (range:NSRange,text:String)? {
        let source=text as NSString
        guard selection.length == 0,selection.location <= source.length else { return nil }
        let before=source.substring(to:selection.location) as NSString
        let start=before.range(of:"\n",options:.backwards).location
        let offset=start == NSNotFound ? 0:start+1
        let line=source.substring(with:NSRange(location:offset,length:selection.location-offset))
        let indentation=String(line.prefix { $0 == " " || $0 == "\t" })
        let body=String(line.dropFirst(indentation.count))
        guard body.hasPrefix("- ") || body.hasPrefix("* ") || body.hasPrefix("+ ") else { return nil }
        let marker=String(body.prefix(2))
        if body.dropFirst(2).trimmingCharacters(in:.whitespaces).isEmpty {
            return (NSRange(location:offset,length:selection.location-offset),"")
        }
        return (selection,"\n"+indentation+marker)
    }
    static func attributed(_ text:String) -> AttributedString {
        let visible=text.components(separatedBy:"\n").map(displayLine).joined(separator:"\n")
        var result = (try? AttributedString(markdown:visible,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(visible)
        let plain = String(result.characters)
        let pattern = "(?i)\\b\\d{1,2}d(?:4|6|8|10|12|20|100)(?:\\s*[+-]\\s*(?:\\d{1,2}d(?:4|6|8|10|12|20|100)|\\d{1,3}))*\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = plain as NSString
        for match in regex.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
            guard let stringRange = Range(match.range, in: plain),
                  let attrRange = Range(stringRange, in: result) else { continue }
            if result[attrRange].link != nil { continue }
            let raw = String(plain[stringRange])
            let clean = raw.lowercased().filter { !$0.isWhitespace }
            guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed),
                  let url = URL(string: "drakebound-roll://\(encoded)") else { continue }
            result[attrRange].link = url
        }
        return result
    }
    static func attributedWithDiceLinks(_ text:String) -> AttributedString {
        attributed(text)
    }
    static func diceRollFormula(from url: URL) -> String? {
        guard url.scheme == "drakebound-roll" else { return nil }
        let host = url.host ?? url.absoluteString.replacingOccurrences(of: "drakebound-roll://", with: "")
        let clean = (host.removingPercentEncoding ?? host).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
    static func displayLine(_ line:String) -> String {
        let trimmed=line.trimmingCharacters(in:.whitespaces)
        if ["- ","* ","+ "].contains(where:{ trimmed.hasPrefix($0) }) { return "• "+trimmed.dropFirst(2) }
        return line
    }
}

