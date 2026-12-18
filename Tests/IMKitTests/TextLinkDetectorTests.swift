import XCTest
@testable import IMKit

final class TextLinkDetectorTests: XCTestCase {
    private func texts(_ text: String, kind: TextLinkDetector.Kind? = nil) -> [String] {
        let ns = text as NSString
        return TextLinkDetector.detect(in: text)
            .filter { kind == nil || $0.kind == kind }
            .map { ns.substring(with: $0.range) }
    }

    func testTicketMessageMatchesAndroid() {
        let text = "【星享福】2026-12-19 14:05横店电影城（珠海高新宝龙店）《复仇者联盟5》6号激光厅（免费停车3小时）(7排8座、7排9座)2张票已定,请凭取票码:008953,验证码:742632到影院取票机或者柜台取票"
        XCTAssertEqual(texts(text), ["2026-12-19 14:05", "008953", "742632"])
        let matches = TextLinkDetector.detect(in: text)
        XCTAssertEqual(matches.map(\.kind), [.date, .number, .number])
        XCTAssertEqual(TextLinkDetector.phoneNumber(from: matches[1].url), "008953")
        XCTAssertEqual(TextLinkDetector.dateText(from: matches[0].url), "2026-12-19 14:05")
    }

    func testShortNumbersAreIgnored() {
        XCTAssertEqual(texts("12点46的时候就已经到了，2张票，3小时，1234"), [])
    }

    func testPhoneNumbers() {
        XCTAssertEqual(texts("打 13800138000 或 138-0013-8000 或+8613800138000", kind: .number),
                       ["13800138000", "138-0013-8000", "+8613800138000"])
        let url = TextLinkDetector.detect(in: "138-0013-8000")[0].url
        XCTAssertEqual(url.absoluteString, "tel:13800138000")
    }

    func testDatesAndTimes() {
        XCTAssertEqual(texts("2026年12月19日 9:30见，12月20号也行，或 18:36", kind: .date),
                       ["2026年12月19日 9:30", "12月20号", "18:36"])
    }

    func testURLsTakePriorityOverNumbers() {
        let text = "看 https://example.com/order/1234567 这个"
        let matches = TextLinkDetector.detect(in: text)
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches[0].kind, .link)
    }

    func testDigitsInsideWordsAreIgnored() {
        XCTAssertEqual(texts("版本 v2.0.28 构建 abc20028"), [])
    }
}
