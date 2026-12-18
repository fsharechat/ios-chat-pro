// Sources/IMKit/TextLinkDetector.swift
import Foundation

/// 在消息正文里找出可点的片段：网址 / 邮箱、日期时间、电话号码等长数字，
/// 对齐 Android 端 `autoLink="phone|email|map|web"` 的效果——取票码、
/// 验证码、手机号、`2026-12-19 14:05` 这类内容加链接色和下划线。
///
/// 返回的 `range` 是 UTF-16 的 `NSRange`，可直接用在 `NSAttributedString` 上。
public enum TextLinkDetector {
    public enum Kind: Equatable {
        /// 网址或邮箱（`mailto:`）。
        case link
        /// 日期 / 时间，URL 为 `dateScheme`，点击后由界面层给出复制等操作。
        case date
        /// 电话号码或长数字，URL 为 `tel:`。
        case number
    }

    public struct Match: Equatable {
        public let range: NSRange
        public let url: URL
        public let kind: Kind
    }

    /// 日期片段的自定义 scheme：`fschat-date:<百分号编码的原文>`。
    public static let dateScheme = "fschat-date"

    /// 少于 5 位的数字（「2张」「3小时」「7排8座」）不标；与 Android 观感一致。
    static let minNumberDigits = 5
    static let maxNumberDigits = 20

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static let datePatterns: [NSRegularExpression] = [
        // 2026-12-19 / 2026/12/19 / 2026.12.19 / 2026年12月19日，可带 14:05(:30)
        #"(?<![\d])\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}[日号]?(?:\s?\d{1,2}[:：]\d{2}(?:[:：]\d{2})?)?(?![\d])"#,
        // 12月19日 / 12月19号，可带时间
        #"(?<![\d])\d{1,2}月\d{1,2}[日号](?:\s?\d{1,2}[:：]\d{2})?"#,
        // 单独的时间 14:05 / 14:05:30
        #"(?<![\d:：])\d{1,2}[:：]\d{2}(?:[:：]\d{2})?(?![\d:：])"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    // 前后紧挨英文字母 / 数字的不算（v2.0.28、abc20028）；汉字的 \w 在 ICU 里也算单词字符，所以只排除 ASCII。
    // 可带 + 前缀，中间可用 - 分隔：13800138000、138-0013-8000、+8613800138000、008953
    private static let numberPattern = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z_.+])\+?\d(?:-?\d)+(?![0-9A-Za-z_])"#
    )

    public static func detect(in text: String) -> [Match] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var matches: [Match] = []

        func overlapsExisting(_ range: NSRange) -> Bool {
            matches.contains { NSIntersectionRange($0.range, range).length > 0 }
        }

        // 1. 网址 / 邮箱优先，避免把网址里的数字当成号码
        linkDetector?.enumerateMatches(in: text, range: full) { result, _, _ in
            guard let result, let url = result.url else { return }
            matches.append(Match(range: result.range, url: url, kind: .link))
        }

        // 2. 日期时间
        for regex in datePatterns {
            for result in regex.matches(in: text, range: full) where !overlapsExisting(result.range) {
                let raw = ns.substring(with: result.range)
                guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                      let url = URL(string: "\(dateScheme):\(encoded)") else { continue }
                matches.append(Match(range: result.range, url: url, kind: .date))
            }
        }

        // 3. 电话号码 / 长数字
        if let numberPattern {
            for result in numberPattern.matches(in: text, range: full) where !overlapsExisting(result.range) {
                let raw = ns.substring(with: result.range)
                let digits = raw.filter(\.isASCIIDigitCharacter)
                guard (minNumberDigits...maxNumberDigits).contains(digits.count) else { continue }
                let dial = (raw.hasPrefix("+") ? "+" : "") + digits
                guard let url = URL(string: "tel:\(dial)") else { continue }
                matches.append(Match(range: result.range, url: url, kind: .number))
            }
        }

        return matches.sorted { $0.range.location < $1.range.location }
    }

    /// 从 `fschat-date:` URL 还原日期原文；不是该 scheme 返回 nil。
    public static func dateText(from url: URL) -> String? {
        guard url.scheme == dateScheme else { return nil }
        let encoded = url.absoluteString.dropFirst(dateScheme.count + 1)
        return String(encoded).removingPercentEncoding
    }

    /// `tel:` URL 里的号码；不是 tel 返回 nil。
    public static func phoneNumber(from url: URL) -> String? {
        guard url.scheme == "tel" else { return nil }
        return String(url.absoluteString.dropFirst("tel:".count))
    }
}

private extension Character {
    var isASCIIDigitCharacter: Bool { ("0"..."9").contains(self) }
}
