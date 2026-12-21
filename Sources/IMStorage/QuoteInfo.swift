import Foundation

/// 消息引用
///
/// 引用信息放在文本消息（type=1）MessageContent 的 `content` 字段里，JSON 格式（四端一致）：
/// `{"quote":{"u":"<原消息 messageUid>","i":"<原发送者 uid>","n":"<发送者显示名>","d":"<摘要>","t":<原消息 type>}}`
///
/// - 只有文本消息能带引用：其他类型的 content 已被占用（文件大小、位置 JSON、语音/视频时长）
/// - u 用字符串：Web 端 JS number 存不下 64 位 messageUid
/// - 存的是快照，显示时不依赖原消息是否在本地
/// - 旧版本只读 searchableContent，收到带引用的消息会显示成普通文本
///
/// 本地存储：`StoredMessage.quoteRaw` 原样保存上面的 JSON 串。
public struct QuoteInfo: Equatable, Hashable {
    public var messageUid: Int64
    public var userId: String
    public var userDisplayName: String
    public var digest: String
    public var contentType: Int

    /// 摘要最长字数（按字符）
    public static let digestMax = 100

    public init(messageUid: Int64, userId: String, userDisplayName: String, digest: String, contentType: Int) {
        self.messageUid = messageUid
        self.userId = userId
        self.userDisplayName = userDisplayName
        self.digest = digest
        self.contentType = contentType
    }

    // MARK: - JSON

    private struct Wire: Codable {
        let quote: Body
        struct Body: Codable {
            let u: String
            let i: String?
            let n: String?
            let d: String?
            let t: Int?

            init(u: String, i: String?, n: String?, d: String?, t: Int?) {
                self.u = u; self.i = i; self.n = n; self.d = d; self.t = t
            }

            // 其他端可能把 u 写成数字，两种都接受
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let s = try? c.decode(String.self, forKey: .u) {
                    u = s
                } else {
                    u = String(try c.decode(Int64.self, forKey: .u))
                }
                i = try? c.decodeIfPresent(String.self, forKey: .i)
                n = try? c.decodeIfPresent(String.self, forKey: .n)
                d = try? c.decodeIfPresent(String.self, forKey: .d)
                t = try? c.decodeIfPresent(Int.self, forKey: .t)
            }
        }
    }

    /// 写入 wire `content` / 本地 `quoteRaw` 的 JSON 串
    public var encoded: String {
        let wire = Wire(quote: .init(u: String(messageUid), i: userId, n: userDisplayName, d: digest, t: contentType))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(wire), let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    /// `content` 字符串 → QuoteInfo；不是引用格式（空、非 JSON、缺字段）返回 nil
    public static func parse(_ raw: String?) -> QuoteInfo? {
        guard let raw, raw.contains("\"quote\""), let data = raw.data(using: .utf8),
              let wire = try? JSONDecoder().decode(Wire.self, from: data),
              let uid = Int64(wire.quote.u.trimmingCharacters(in: .whitespaces)) else { return nil }
        return QuoteInfo(
            messageUid: uid,
            userId: wire.quote.i ?? "",
            userDisplayName: wire.quote.n ?? "",
            digest: wire.quote.d ?? "",
            contentType: wire.quote.t ?? MessageContentType.text.rawValue
        )
    }

    // MARK: - 生成引用

    /// 能否引用这条消息：用户发出的普通消息，且已发送成功拿到了 messageUid。
    /// 通知、撤回提示、通话记录不能引用
    public static func canQuote(_ message: StoredMessage) -> Bool {
        guard message.messageUid != 0 else { return false }
        if message.direction == .send, message.status == .sending || message.status == .sendFailure { return false }
        switch message.contentType {
        case .text, .voice, .image, .location, .file, .video: return true
        default: return false
        }
    }

    /// 从一条消息生成引用快照；不能引用时返回 nil
    public static func from(_ message: StoredMessage, userDisplayName: String) -> QuoteInfo? {
        guard canQuote(message) else { return nil }
        return QuoteInfo(
            messageUid: message.messageUid,
            userId: message.from,
            userDisplayName: userDisplayName.isEmpty ? message.from : userDisplayName,
            digest: digest(of: message.content),
            contentType: message.contentType.rawValue
        )
    }

    /// 原消息内容 → 引用摘要，规则与 Web / Android 一致
    public static func digest(of content: MessageContent) -> String {
        switch content {
        case .text(let text):
            return textDigest(text)
        case .voice(_, _, let duration):
            return duration > 0 ? "[语音] \(duration)\"" : "[语音]"
        case .image:
            return "[图片]"
        case .location(_, _, let title, _):
            return title.isEmpty ? "[位置]" : truncate("[位置] \(title)")
        case .file(let name, _, _, _):
            let prefix = "[文件] "
            let bare = name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
            return bare.isEmpty ? "[文件]" : truncate("[文件] \(bare)")
        case .video:
            return "[视频]"
        default:
            return "[消息]"
        }
    }

    /// 文本摘要：空白折叠成一个空格，截断到 `digestMax` 个字符（按字符簇，不切坏 emoji）
    public static func textDigest(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return truncate(collapsed)
    }

    static func truncate(_ text: String) -> String {
        text.count > digestMax ? String(text.prefix(digestMax)) + "…" : text
    }
}
