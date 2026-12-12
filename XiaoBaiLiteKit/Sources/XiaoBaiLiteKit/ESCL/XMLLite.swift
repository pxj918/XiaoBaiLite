import Foundation

/// 极简 XML 取值器。
///
/// eSCL 的响应是带命名空间的 XML（`<scan:MaxWidth>2550</scan:MaxWidth>`），
/// 但我们要的只是几个数字和几个枚举字符串，为这点事挂一个 DOM 解析器不划算。
/// 用正则按标签名取文本，前缀可有可无。
enum XMLLite {

    /// 取某个标签的全部文本内容（去掉前后空白）。
    static func allTexts(_ tag: String, in xml: String) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        let pattern = "<(?:[A-Za-z0-9_.-]+:)?\(escaped)(?:\\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_.-]+:)?\(escaped)\\s*>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let ns = xml as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: xml, range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func firstText(_ tag: String, in xml: String) -> String? {
        allTexts(tag, in: xml).first
    }

    static func firstInt(_ tag: String, in xml: String) -> Int? {
        firstText(tag, in: xml).flatMap { Int($0) }
    }

    /// 标签是否存在（自闭合标签也能认）。
    static func hasTag(_ tag: String, in xml: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        let pattern = "<(?:[A-Za-z0-9_.-]+:)?\(escaped)(?:\\s|/|>)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = xml as NSString
        return regex.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
