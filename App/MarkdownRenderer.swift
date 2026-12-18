// App/MarkdownRenderer.swift
import UIKit
import IMKit

/// Maps `MarkdownMessage` blocks to an `NSAttributedString` in the app's
/// theme. Results are cached — cells re-render the same text on every reuse,
/// and parsing + attribute assembly must never run per scroll frame.
enum MarkdownRenderer {
    private static let cache = NSCache<NSString, NSAttributedString>()

    /// Carries the link URL for text rendered into a `UILabel` (the chat
    /// bubble). Deliberately not the system `.link` key: `UILabel` paints
    /// `.link`-attributed runs with its own default link color, silently
    /// overriding any explicit `.foregroundColor` on that range — which is
    /// why a bubble link kept rendering system blue even after this file
    /// set a distinct `linkColor`. `UITextView` (the full-text page) has no
    /// such override — `linkTextAttributes` governs it there — so it keeps
    /// using the real `.link` key for the native tap/preview behavior.
    static let bubbleLinkAttributeKey = NSAttributedString.Key("MarkdownBubbleLinkURL")

    /// `availableWidth` is the widest a line can render (the bubble/text
    /// view's content width) — tables are drawn to fill exactly that width.
    /// `linkColor` styles link runs distinctly from body text — callers must
    /// pick one with contrast against their own background (e.g. the
    /// accent-colored outgoing bubble needs a different tint than plain
    /// body text, see `Theme.linkOnOutgoingBubble`). `linkAttributeKey` selects
    /// which attribute key carries the URL — see `bubbleLinkAttributeKey`.
    static func render(
        _ text: String,
        textColor: UIColor,
        linkColor: UIColor,
        linkAttributeKey: NSAttributedString.Key = .link,
        linkUnderlineColor: UIColor? = nil,
        baseFontSize: CGFloat = 16,
        availableWidth: CGFloat
    ) -> NSAttributedString {
        // textColor/linkColor differ between incoming/outgoing bubbles (and
        // theme changes), width between bubble and full-text page — all are
        // part of the key.
        let key = "\(baseFontSize)|\(availableWidth)|\(textColor.hashValue)|\(linkColor.hashValue)|\(linkAttributeKey.rawValue)|\(linkUnderlineColor?.hashValue ?? 0)|\(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let result = NSMutableAttributedString()
        for (index, block) in MarkdownMessage.parse(text).enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            append(block, to: result, textColor: textColor, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, baseFontSize: baseFontSize, availableWidth: availableWidth)
        }
        applyDetectedLinks(to: result, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor)
        let immutable = NSAttributedString(attributedString: result)
        cache.setObject(immutable, forKey: key)
        return immutable
    }

    /// 正文里的网址、日期时间、电话号码 / 长数字（取票码、验证码）自动标成
    /// 链接色 + 下划线，对齐 Android 端 autoLink。已是 Markdown 链接的、
    /// 行内代码（带底色）和表格 / 代码块图片都跳过。
    private static func applyDetectedLinks(
        to result: NSMutableAttributedString,
        linkColor: UIColor,
        linkAttributeKey: NSAttributedString.Key,
        linkUnderlineColor: UIColor?
    ) {
        for match in TextLinkDetector.detect(in: result.string) {
            var skip = false
            result.enumerateAttributes(in: match.range) { attributes, _, stop in
                if attributes[linkAttributeKey] != nil || attributes[.attachment] != nil || attributes[.backgroundColor] != nil {
                    skip = true
                    stop.pointee = true
                }
            }
            guard !skip else { continue }
            result.addAttribute(linkAttributeKey, value: match.url, range: match.range)
            result.addAttribute(.foregroundColor, value: linkColor, range: match.range)
            if let linkUnderlineColor {
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: match.range)
                result.addAttribute(.underlineColor, value: linkUnderlineColor, range: match.range)
            }
        }
    }

    private static func append(
        _ block: MarkdownBlock,
        to result: NSMutableAttributedString,
        textColor: UIColor,
        linkColor: UIColor,
        linkAttributeKey: NSAttributedString.Key,
        linkUnderlineColor: UIColor?,
        baseFontSize: CGFloat,
        availableWidth: CGFloat
    ) {
        switch block {
        case .heading(let level, let spans):
            let sizes: [CGFloat] = [baseFontSize + 6, baseFontSize + 4, baseFontSize + 2]
            let size = level <= sizes.count ? sizes[level - 1] : baseFontSize
            appendSpans(spans, to: result, color: textColor, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: size, forceBold: true)
        case .bullet(let spans):
            result.append(NSAttributedString(string: "• ", attributes: [
                .font: UIFont.rounded(ofSize: baseFontSize), .foregroundColor: textColor,
            ]))
            appendSpans(spans, to: result, color: textColor, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: baseFontSize)
        case .ordered(let number, let spans):
            result.append(NSAttributedString(string: "\(number). ", attributes: [
                .font: UIFont.rounded(ofSize: baseFontSize), .foregroundColor: textColor,
            ]))
            appendSpans(spans, to: result, color: textColor, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: baseFontSize)
        case .quote(let spans):
            appendSpans(spans, to: result, color: textColor.withAlphaComponent(0.6), linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: baseFontSize)
        case .codeBlock(let code):
            let image = MarkdownCodeBlockRenderer.image(
                code: code, maxWidth: availableWidth,
                textColor: textColor, baseFontSize: baseFontSize
            )
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(origin: .zero, size: image.size)
            result.append(NSAttributedString(attachment: attachment))
        case .divider:
            result.append(NSAttributedString(string: "───", attributes: [
                .font: UIFont.rounded(ofSize: baseFontSize),
                .foregroundColor: textColor.withAlphaComponent(0.4),
            ]))
        case .table(let alignments, let header, let rows):
            let image = MarkdownTableRenderer.image(
                alignments: alignments, header: header, rows: rows,
                maxWidth: availableWidth, textColor: textColor, baseFontSize: baseFontSize
            )
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(origin: .zero, size: image.size)
            result.append(NSAttributedString(attachment: attachment))
        case .paragraph(let spans):
            appendSpans(spans, to: result, color: textColor, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: baseFontSize)
        }
    }

    private static func appendSpans(
        _ spans: [MarkdownSpan],
        to result: NSMutableAttributedString,
        color: UIColor,
        linkColor: UIColor,
        linkAttributeKey: NSAttributedString.Key,
        linkUnderlineColor: UIColor?,
        size: CGFloat,
        forceBold: Bool = false
    ) {
        result.append(spanString(spans, color: color, linkColor: linkColor, linkAttributeKey: linkAttributeKey, linkUnderlineColor: linkUnderlineColor, size: size, forceBold: forceBold))
    }

    /// Also used by `MarkdownTableRenderer` for cell content — table cells
    /// pass `color` again for `linkColor` since a table never renders on an
    /// accent-colored background needing a distinct tint.
    static func spanString(
        _ spans: [MarkdownSpan],
        color: UIColor,
        linkColor: UIColor? = nil,
        linkAttributeKey: NSAttributedString.Key = .link,
        linkUnderlineColor: UIColor? = nil,
        size: CGFloat,
        forceBold: Bool = false,
        alignment: NSTextAlignment? = nil
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for span in spans {
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if span.isCode {
                attributes[.font] = UIFont.monospacedSystemFont(ofSize: size - 2, weight: .regular)
                attributes[.backgroundColor] = color.withAlphaComponent(0.12)
            } else {
                attributes[.font] = font(size: size, bold: forceBold || span.isBold, italic: span.isItalic)
            }
            if span.isStrikethrough {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let url = span.linkURL {
                // 传了 `linkUnderlineColor` 就画同色半透明下划线（聊天气泡
                // 收发两侧都传）；表格单元格不传，只靠颜色。TextMessageCell/TextPreviewViewController
                // hit-test `linkAttributeKey` to make it tappable.
                attributes[linkAttributeKey] = url
                attributes[.foregroundColor] = linkColor ?? color
                if let linkUnderlineColor {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attributes[.underlineColor] = linkUnderlineColor
                }
            }
            if let alignment {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = alignment
                paragraph.lineBreakMode = .byWordWrapping
                attributes[.paragraphStyle] = paragraph
            }
            result.append(NSAttributedString(string: span.text, attributes: attributes))
        }
        return result
    }

    private static func font(size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        let base = UIFont.rounded(ofSize: size)
        guard !traits.isEmpty, let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else {
            return base
        }
        return UIFont(descriptor: descriptor, size: size)
    }
}
