import XCTest
import Combine
import IMStorage
@testable import IMKit

private final class FakeRemoteHistoryFetching: RemoteHistoryFetching {
    private(set) var calls: [(beforeUid: Int64, count: Int)] = []
    /// When set, invoked instead of the default `completion(0)` so a test can
    /// insert rows into storage (as the real service does) before completing.
    var onLoad: ((_ beforeUid: Int64, _ count: Int, _ completion: @escaping (Int?) -> Void) -> Void)?

    func loadRemoteMessages(conversationType: ConversationType, target: String, line: Int, beforeUid: Int64, count: Int, completion: @escaping (Int?) -> Void) {
        calls.append((beforeUid, count))
        if let onLoad {
            onLoad(beforeUid, count, completion)
        } else {
            completion(0)
        }
    }

    private(set) var gapCalls: [(beforeUid: Int64, count: Int)] = []
    var onFillGap: ((_ beforeUid: Int64, _ count: Int, _ completion: @escaping (Int?) -> Void) -> Void)?

    func fillGap(conversationType: ConversationType, target: String, line: Int, beforeUid: Int64, count: Int, completion: @escaping (Int?) -> Void) {
        gapCalls.append((beforeUid, count))
        if let onFillGap {
            onFillGap(beforeUid, count, completion)
        } else {
            completion(0)
        }
    }

    private(set) var fetchCalls: [Int64] = []
    /// 测试设置：按 uid 返回的服务端消息；没有时回调 nil
    var remoteMessages: [Int64: StoredMessage] = [:]

    func fetchRemoteMessage(conversationType: ConversationType, target: String, line: Int, messageUid: Int64, completion: @escaping (StoredMessage?) -> Void) {
        fetchCalls.append(messageUid)
        completion(remoteMessages[messageUid])
    }
}

/// Covers `ConversationViewModel.loadMoreHistory` — the pull-to-refresh
/// entry point mirroring Android's `loadOldMessages`: local storage first,
/// remote fallback only once local history is exhausted.
final class ConversationViewModelRemoteHistoryTests: XCTestCase {
    private var storage: IMStorage!
    private var remote: FakeRemoteHistoryFetching!
    private var viewModel: ConversationViewModel!
    private var cancellables: Set<AnyCancellable> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        storage = try IMStorage.openInMemory()
        remote = FakeRemoteHistoryFetching()
        viewModel = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, remoteHistory: remote, target: "them", pageSize: 3, currentUserId: "me")
    }

    private func insertMessage(uid: Int64, text: String, timestamp: Int64) throws {
        try storage.messages.insert(StoredMessage(localMessageId: uid, messageUid: uid, conversationType: .single, target: "them", from: "them", content: .text(text), timestamp: timestamp, status: .unread, direction: .receive))
    }

    private func waitForFirstNonEmptyRows() {
        guard viewModel.rows.isEmpty else { return }
        let expectation = expectation(description: "row appears")
        expectation.assertForOverFulfill = false
        viewModel.$rows.dropFirst().sink { rows in if !rows.isEmpty { expectation.fulfill() } }.store(in: &cancellables)
        wait(for: [expectation], timeout: 2)
    }

    private func rowTexts() -> [String] {
        viewModel.rows.compactMap { if case .message(let m) = $0 { return m.text } else { return nil } }
    }

    func test_loadMoreHistory_localPageAvailable_doesNotHitRemote() throws {
        for i in 0..<6 { try insertMessage(uid: Int64(i + 1), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        var completed = false
        viewModel.loadMoreHistory { _ in completed = true }

        XCTAssertTrue(completed)
        XCTAssertTrue(remote.calls.isEmpty)
        XCTAssertEqual(rowTexts().first, "msg0")
    }

    func test_loadMoreHistory_localExhausted_fetchesRemoteBeforeOldestUid() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        remote.onLoad = { [storage] _, _, completion in
            // The real service persists fetched history before completing.
            try? storage!.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
            completion(1)
        }

        var completed = false
        viewModel.loadMoreHistory { _ in completed = true }

        XCTAssertTrue(completed)
        XCTAssertEqual(remote.calls.count, 1)
        XCTAssertEqual(remote.calls.first?.beforeUid, 10) // oldest loaded message's uid
        XCTAssertEqual(remote.calls.first?.count, 3) // pageSize
        XCTAssertEqual(rowTexts().first, "remote-old")
    }

    func test_loadMoreHistory_remoteReturnsNothing_stopsAskingRemote() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 1), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        viewModel.loadMoreHistory { _ in }
        viewModel.loadMoreHistory { _ in }

        XCTAssertEqual(remote.calls.count, 1)
    }

    /// Regression: the remote fetch completing `nil` means the *request*
    /// failed (timeout, server error) — not that history is exhausted. The
    /// next pull must issue a fresh LRM request instead of staying latched
    /// off forever; only a successful-but-empty page (0) may latch.
    func test_loadMoreHistory_remoteFailedOnce_retriesOnNextPull() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 1), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        remote.onLoad = { _, _, completion in completion(nil) }
        viewModel.loadMoreHistory { _ in }
        XCTAssertEqual(remote.calls.count, 2) // 首次 + 自动重试一次

        // Second pull retries; this time the fetch succeeds and pages in.
        remote.onLoad = { [storage] _, _, completion in
            try? storage!.messages.insert(StoredMessage(localMessageId: 100, messageUid: 0, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
            completion(1)
        }
        viewModel.loadMoreHistory { _ in }

        XCTAssertEqual(remote.calls.count, 3)
        XCTAssertEqual(rowTexts().first, "remote-old")
    }

    func test_loadMoreHistory_firstRequestFails_retriesAutomatically() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()
        remote.onLoad = { [storage, remote] _, _, completion in
            guard remote!.calls.count > 1 else { completion(nil); return }
            try? storage!.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
            completion(1)
        }

        var results: [HistoryLoadResult] = []
        viewModel.loadMoreHistory { results.append($0) }

        XCTAssertEqual(remote.calls.map(\.beforeUid), [10, 10])
        XCTAssertEqual(results, [.finished])
        XCTAssertEqual(rowTexts().first, "remote-old")
    }

    func test_loadMoreHistory_retryAlsoFails_reportsFailedOnce() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()
        remote.onLoad = { _, _, completion in completion(nil) }

        var results: [HistoryLoadResult] = []
        viewModel.loadMoreHistory { results.append($0) }

        XCTAssertEqual(remote.calls.count, 2)
        XCTAssertEqual(results, [.failed])
    }

    func test_loadMoreHistory_serverHasNothingOlder_isNotAFailure() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        var results: [HistoryLoadResult] = []
        viewModel.loadMoreHistory { results.append($0) }

        XCTAssertEqual(remote.calls.count, 1)
        XCTAssertEqual(results, [.finished])
    }

    /// 首次请求超时后响应才到并落库，重试拿到的同一页因此全是重复（inserted 0）：
    /// 要把它从本地翻出来，不能误判成"没有更早的消息"。
    func test_loadMoreHistory_latePagePersistedDuringRetry_isShownNotTreatedAsExhausted() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()
        remote.onLoad = { [storage, remote] _, _, completion in
            guard remote!.calls.count > 1 else { completion(nil); return }
            try? storage!.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
            completion(0)
        }

        viewModel.loadMoreHistory { _ in }
        XCTAssertEqual(rowTexts().first, "remote-old")

        remote.onLoad = nil
        viewModel.loadMoreHistory { _ in }
        XCTAssertEqual(remote.calls.last?.beforeUid, 5, "还要能继续向服务端拉更早的")
    }

    /// 两次都失败后响应才落库：下次下拉直接从本地翻出来，不再请求服务端。
    func test_loadMoreHistory_latePagePersistedAfterFailure_isPagedLocallyOnNextPull() throws {
        for i in 0..<3 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()
        remote.onLoad = { _, _, completion in completion(nil) }
        viewModel.loadMoreHistory { _ in }

        try storage.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
        viewModel.loadMoreHistory { _ in }

        XCTAssertEqual(remote.calls.count, 2)
        XCTAssertEqual(rowTexts().first, "remote-old")
    }

    /// Regression: with fewer local messages than pageSize the live window
    /// isn't full, so persisting remote history makes `messagesPublisher`
    /// re-emit a window *expanded backward* over the very rows
    /// `loadMoreHistory` just paged into `olderRows`. Without dedup in
    /// `handleMessagesUpdate`, `olderRows + liveRows` then contains the same
    /// storageId twice — crashing the diffable data source ("supplied item
    /// identifiers are not unique").
    func test_remoteHistoryExpandingLiveWindow_doesNotDuplicateRows() throws {
        for i in 0..<2 { try insertMessage(uid: Int64(i + 10), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()

        remote.onLoad = { [storage] _, _, completion in
            try? storage!.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .single, target: "them", from: "them", content: .text("remote-old"), timestamp: 500, status: .read, direction: .receive))
            completion(1)
        }
        viewModel.loadMoreHistory { _ in }

        // The publisher's expanded-window emission arrives asynchronously —
        // fail if any emission within the window ever contains a duplicate.
        let duplicate = expectation(description: "a published rows array contains duplicate storageIds")
        duplicate.isInverted = true
        viewModel.$rows.sink { rows in
            let ids = rows.compactMap(\.storageId)
            if Set(ids).count != ids.count { duplicate.fulfill() }
        }.store(in: &cancellables)
        wait(for: [duplicate], timeout: 1)

        XCTAssertEqual(rowTexts(), ["remote-old", "msg0", "msg1"])
    }

    /// Regression: a first-login sync can leave a conversation whose only
    /// rows render as `.systemTip` (a recalled message, a group notification).
    /// The remote cursor must still use that row's real messageUid — sending
    /// 0 makes the server page "from the newest", skipping actual history.
    func test_loadMoreHistory_onlySystemTipRows_usesTheirUidAsCursor() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 562_596_170_937_926_434, conversationType: .single, target: "them", from: "them", content: .recalled(operatorId: "them"), timestamp: 1_000, status: .read, direction: .receive))
        waitForFirstNonEmptyRows()

        viewModel.loadMoreHistory { _ in }

        XCTAssertEqual(remote.calls.count, 1)
        XCTAssertEqual(remote.calls.first?.beforeUid, 562_596_170_937_926_434)
    }

    func test_loadMoreHistory_withoutRemoteFetcher_stillCompletes() throws {
        let localOnly = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, target: "them", pageSize: 3, currentUserId: "me")
        var completed = false
        localOnly.loadMoreHistory { _ in completed = true }
        XCTAssertTrue(completed)
    }

    // MARK: - 会话断层

    private func recordGap(_ beforeUid: Int64) throws {
        try storage.write { db in
            try storage.gaps.record(conversationType: .single, target: "them", line: 0, beforeUid: beforeUid, db: db)
        }
    }

    /// 离线前的 old1/old2，断层 100，之后补到的 new100...
    private func seedGap(newCount: Int) throws {
        try insertMessage(uid: 1, text: "old1", timestamp: 100)
        try insertMessage(uid: 2, text: "old2", timestamp: 200)
        try recordGap(100)
        for i in 0..<newCount {
            try insertMessage(uid: Int64(100 + i), text: "new\(100 + i)", timestamp: Int64(1_000 + i))
        }
    }

    func test_window_hidesMessagesBelowGap() throws {
        try seedGap(newCount: 2)
        waitForFirstNonEmptyRows()

        XCTAssertEqual(rowTexts(), ["new100", "new101"])
    }

    func test_loadMoreHistory_pagesLocallyUntilGapThenFillsIt() throws {
        try seedGap(newCount: 5)
        waitForFirstNonEmptyRows()
        XCTAssertEqual(rowTexts(), ["new102", "new103", "new104"])

        viewModel.loadMoreHistory { _ in }
        XCTAssertTrue(remote.gapCalls.isEmpty)
        XCTAssertEqual(rowTexts(), ["new100", "new101", "new102", "new103", "new104"])

        remote.onFillGap = { [storage] beforeUid, count, completion in
            // 真实服务在同一事务里落库并收尾断层；这里模拟"一页就接上了"
            try? storage!.write { db in
                try storage!.messages.insert(StoredMessage(localMessageId: 50, messageUid: 50, conversationType: .single, target: "them", from: "them", content: .text("filled50"), timestamp: 500, status: .read, direction: .receive), db: db)
                try storage!.gaps.resolveAfterFill(conversationType: .single, target: "them", line: 0, beforeUid: beforeUid, returnedUids: [50, 2], requestedCount: count, floorUid: 2, db: db)
            }
            completion(1)
        }
        var completed = false
        viewModel.loadMoreHistory { _ in completed = true }

        XCTAssertTrue(completed)
        XCTAssertEqual(remote.gapCalls.first?.beforeUid, 100)
        XCTAssertEqual(remote.gapCalls.first?.count, 3)
        XCTAssertTrue(remote.calls.isEmpty)
        XCTAssertEqual(rowTexts(), ["old1", "old2", "filled50", "new100", "new101", "new102", "new103", "new104"])
    }

    func test_loadMoreHistory_gapFillFailed_keepsOlderMessagesHidden() throws {
        try seedGap(newCount: 2)
        waitForFirstNonEmptyRows()
        remote.onFillGap = { _, _, completion in completion(nil) }

        var results: [HistoryLoadResult] = []
        viewModel.loadMoreHistory { results.append($0) }

        XCTAssertEqual(remote.gapCalls.count, 2) // 首次 + 自动重试一次
        XCTAssertEqual(results, [.failed])
        XCTAssertEqual(rowTexts(), ["new100", "new101"])
    }

    func test_tailGap_isFilledWhenConversationOpens() throws {
        try insertMessage(uid: 5, text: "old5", timestamp: 500)
        try recordGap(Int64.max)

        let opened = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, remoteHistory: remote, target: "them", pageSize: 3, currentUserId: "me")

        XCTAssertEqual(remote.gapCalls.map(\.beforeUid), [Int64.max])
        withExtendedLifetime(opened) {}
    }

    // MARK: - 引用的原消息不在本地

    func test_loadQuotedOriginal_fetchesFromServerWithoutPersisting() throws {
        remote.remoteMessages[900] = StoredMessage(localMessageId: 900, messageUid: 900, conversationType: .single, target: "them", from: "them", content: .video(thumbnail: nil, remoteURL: "https://x/v.mp4", localPath: nil, duration: 12), timestamp: 10, status: .read, direction: .receive)
        let quote = QuoteInfo(messageUid: 900, userId: "them", userDisplayName: "t", digest: "[视频]", contentType: 6)
        XCTAssertNil(viewModel.quotedRow(quote))

        var loaded: StoredMessageRow?
        viewModel.loadQuotedOriginal(quote) { loaded = $0 }

        XCTAssertEqual(remote.fetchCalls, [900])
        XCTAssertEqual(loaded?.imageRemoteURL, "https://x/v.mp4")
        XCTAssertEqual(loaded?.videoDuration, 12)
        // 取回的只放内存：不入库，也不能「定位到聊天位置」
        XCTAssertNil(try storage.messages.message(uid: 900))
        XCTAssertFalse(viewModel.canLocateQuoted(quote))
        // 再次点击直接用缓存
        viewModel.loadQuotedOriginal(quote) { _ in }
        XCTAssertEqual(remote.fetchCalls, [900])
    }

    func test_loadQuotedOriginal_localOriginalSkipsServer() throws {
        try insertMessage(uid: 7, text: "hi", timestamp: 70)
        var loaded: StoredMessageRow?
        viewModel.loadQuotedOriginal(QuoteInfo(messageUid: 7, userId: "them", userDisplayName: "t", digest: "hi", contentType: 1)) { loaded = $0 }
        XCTAssertEqual(loaded?.text, "hi")
        XCTAssertTrue(remote.fetchCalls.isEmpty)
    }

    func test_loadQuotedOriginal_otherConversationIsIgnored() throws {
        remote.remoteMessages[901] = StoredMessage(localMessageId: 901, messageUid: 901, conversationType: .single, target: "someoneElse", from: "someoneElse", content: .text("x"), timestamp: 10, status: .read, direction: .receive)
        let quote = QuoteInfo(messageUid: 901, userId: "someoneElse", userDisplayName: "s", digest: "x", contentType: 1)
        var called = false
        viewModel.loadQuotedOriginal(quote) { row in called = true; XCTAssertNil(row) }
        XCTAssertTrue(called)
        // 取不到的不再请求
        viewModel.loadQuotedOriginal(quote) { _ in }
        XCTAssertEqual(remote.fetchCalls, [901])
    }

    func test_quote_worksForPulledDownHistory() throws {
        for i in 0..<6 { try insertMessage(uid: Int64(i + 1), text: "msg\(i)", timestamp: Int64(1_000 + i)) }
        waitForFirstNonEmptyRows()
        viewModel.loadMoreHistory { _ in }

        let oldest = viewModel.rows.compactMap { row -> StoredMessageRow? in
            if case .message(let m) = row { return m } else { return nil }
        }.first
        XCTAssertEqual(oldest?.text, "msg0")
        XCTAssertEqual(viewModel.quote(forStorageId: oldest!.storageId)?.messageUid, 1)
    }
}
