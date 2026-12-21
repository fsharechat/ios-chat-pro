import XCTest
@testable import IMStorage

final class QuoteInfoTests: XCTestCase {
    func test_encoded_writesAgreedFormat_withUidAsString() throws {
        let quote = QuoteInfo(messageUid: 1234567890123456789, userId: "u1", userDisplayName: "杨文婷", digest: "显示账单", contentType: 1)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(quote.encoded.utf8)) as? [String: Any])
        let body = try XCTUnwrap(json["quote"] as? [String: Any])
        // u 必须是字符串：Web 端 JS number 存不下 64 位 messageUid
        XCTAssertEqual(body["u"] as? String, "1234567890123456789")
        XCTAssertEqual(body["i"] as? String, "u1")
        XCTAssertEqual(body["n"] as? String, "杨文婷")
        XCTAssertEqual(body["d"] as? String, "显示账单")
        XCTAssertEqual(body["t"] as? Int, 1)
    }

    func test_parse_roundTrip() {
        let quote = QuoteInfo(messageUid: 42, userId: "u1", userDisplayName: "张三", digest: "[图片]", contentType: 3)
        XCTAssertEqual(QuoteInfo.parse(quote.encoded), quote)
    }

    func test_parse_acceptsNumericUid() {
        let quote = QuoteInfo.parse(#"{"quote":{"u":42,"i":"u1","n":"a","d":"b","t":5}}"#)
        XCTAssertEqual(quote?.messageUid, 42)
        XCTAssertEqual(quote?.contentType, 5)
    }

    func test_parse_returnsNilForNonQuoteContent() {
        XCTAssertNil(QuoteInfo.parse(nil))
        XCTAssertNil(QuoteInfo.parse(""))
        XCTAssertNil(QuoteInfo.parse("123"))
        XCTAssertNil(QuoteInfo.parse(#"{"duration":5}"#))
        XCTAssertNil(QuoteInfo.parse(#"{"quote":"#))
        XCTAssertNil(QuoteInfo.parse(#"{"quote":{"i":"u1"}}"#))
        XCTAssertNil(QuoteInfo.parse(#"{"quote":{"u":"abc"}}"#))
    }

    func test_textDigest_collapsesWhitespace_andTruncates() {
        XCTAssertEqual(QuoteInfo.textDigest(" 你好\n\n世界 "), "你好 世界")
        let long = String(repeating: "😀", count: QuoteInfo.digestMax + 5)
        XCTAssertEqual(QuoteInfo.textDigest(long), String(repeating: "😀", count: QuoteInfo.digestMax) + "…")
    }

    func test_digest_nonTextMessagesShowType() {
        XCTAssertEqual(QuoteInfo.digest(of: .voice(remoteURL: nil, localPath: nil, duration: 5)), "[语音] 5\"")
        XCTAssertEqual(QuoteInfo.digest(of: .image(thumbnail: nil, remoteURL: nil, localPath: nil)), "[图片]")
        XCTAssertEqual(QuoteInfo.digest(of: .file(name: "合同.pdf", size: 1, remoteURL: nil, localPath: nil)), "[文件] 合同.pdf")
        XCTAssertEqual(QuoteInfo.digest(of: .location(lat: 0, lng: 0, title: "公司", thumbnail: nil)), "[位置] 公司")
    }

    private func message(_ content: MessageContent, uid: Int64 = 9, status: MessageStatus = .sent, direction: MessageDirection = .send) -> StoredMessage {
        StoredMessage(localMessageId: 1, messageUid: uid, conversationType: .single, target: "u2", from: "u1",
                      content: content, timestamp: 1, status: status, direction: direction)
    }

    func test_canQuote() {
        XCTAssertTrue(QuoteInfo.canQuote(message(.text("hi"))))
        XCTAssertTrue(QuoteInfo.canQuote(message(.image(thumbnail: nil, remoteURL: nil, localPath: nil), direction: .receive)))
        XCTAssertFalse(QuoteInfo.canQuote(message(.text("hi"), uid: 0)))
        XCTAssertFalse(QuoteInfo.canQuote(message(.text("hi"), status: .sending)))
        XCTAssertFalse(QuoteInfo.canQuote(message(.text("hi"), status: .sendFailure)))
        XCTAssertFalse(QuoteInfo.canQuote(message(.recalled(operatorId: "u1"))))
        XCTAssertFalse(QuoteInfo.canQuote(message(.callRecord(callId: "c", targetId: "u2", audioOnly: true, status: 0, connectTime: 0, endTime: 0))))
    }

    func test_storedMessage_persistsQuote_andRecallClearsIt() throws {
        let database = try IMDatabase.openInMemory()
        let store = MessageStore(dbQueue: database.dbQueue)
        let quote = QuoteInfo(messageUid: 7, userId: "u2", userDisplayName: "李四", digest: "原文", contentType: 1)
        let inserted = try store.insert(StoredMessage(
            localMessageId: 1, messageUid: 100, conversationType: .single, target: "u2", from: "u1",
            content: .text("回复"), timestamp: 1, status: .sent, direction: .send, quote: quote))

        XCTAssertEqual(try store.message(uid: 100)?.quote, quote)

        try store.updateContent(id: try XCTUnwrap(inserted.id), content: .recalled(operatorId: "u1"))
        XCTAssertNil(try store.message(uid: 100)?.quote)
    }
}
