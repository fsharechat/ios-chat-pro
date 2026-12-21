import XCTest
import Combine
import IMStorage
import IMMedia
@testable import IMKit

private final class FakeMessageSending: MessageSending {
    private(set) var sentTexts: [(target: String, text: String)] = []
    private(set) var sentImages: [(target: String, thumbnail: Data?, remoteURL: String)] = []
    private(set) var resentLocalMessageIds: [Int64] = []
    private(set) var lastMentionedType: Int32?
    private(set) var lastMentionedTargets: [String]?
    private(set) var lastQuote: QuoteInfo?

    func sendText(to target: String, conversationType: ConversationType, line: Int, text: String, mentionedType: Int32, mentionedTargets: [String], quote: QuoteInfo?) throws {
        sentTexts.append((target, text))
        lastMentionedType = mentionedType
        lastMentionedTargets = mentionedTargets
        lastQuote = quote
    }

    func sendImage(to target: String, conversationType: ConversationType, line: Int, thumbnail: Data?, remoteURL: String) throws {
        sentImages.append((target, thumbnail, remoteURL))
    }

    private(set) var sentVoices: [(target: String, remoteURL: String, duration: Int)] = []

    func sendVoice(to target: String, conversationType: ConversationType, line: Int, remoteURL: String, duration: Int) throws {
        sentVoices.append((target, remoteURL, duration))
    }

    func sendFile(to target: String, conversationType: ConversationType, line: Int, name: String, size: Int, remoteURL: String) throws {}

    private(set) var sentVideos: [(target: String, thumbnail: Data?, remoteURL: String, duration: Int)] = []

    func sendVideo(to target: String, conversationType: ConversationType, line: Int, thumbnail: Data?, remoteURL: String, duration: Int) throws {
        sentVideos.append((target, thumbnail, remoteURL, duration))
    }

    func sendLocation(to target: String, conversationType: ConversationType, line: Int, lat: Double, lng: Double, title: String, thumbnail: Data?) throws {}

    func resend(localMessageId: Int64) throws {
        resentLocalMessageIds.append(localMessageId)
    }

    private(set) var recallCalls: [(messageUid: Int64, storageId: Int64)] = []
    var nextRecallSuccess = true

    func recall(messageUid: Int64, storageId: Int64, conversationType: ConversationType, target: String, line: Int, completion: @escaping (Bool) -> Void) {
        recallCalls.append((messageUid, storageId))
        completion(nextRecallSuccess)
    }
}

private final class FakeVideoUploading: VideoUploading {
    var nextResult: Result<String, MediaUploadError> = .failure(.invalidUploadURL)
    var completesSynchronously = true
    private(set) var uploadedData: [Data] = []
    private(set) var pendingCompletions: [(Result<String, MediaUploadError>) -> Void] = []

    func uploadVideo(_ data: Data, fileName: String, completion: @escaping (Result<String, MediaUploadError>) -> Void) {
        uploadedData.append(data)
        if completesSynchronously {
            completion(nextResult)
        } else {
            pendingCompletions.append(completion)
        }
    }
}

private final class FakeVoiceUploading: VoiceUploading {
    var nextResult: Result<String, MediaUploadError> = .failure(.invalidUploadURL)
    var completesSynchronously = true
    private(set) var uploadedData: [Data] = []
    private(set) var pendingCompletions: [(Result<String, MediaUploadError>) -> Void] = []

    func uploadVoice(_ data: Data, fileName: String, completion: @escaping (Result<String, MediaUploadError>) -> Void) {
        uploadedData.append(data)
        if completesSynchronously {
            completion(nextResult)
        } else {
            pendingCompletions.append(completion)
        }
    }
}

private final class FakeImageUploading: ImageUploading {
    var nextResult: Result<String, MediaUploadError> = .failure(.invalidUploadURL)
    // The real `MediaUploadService` always completes asynchronously (network
    // round-trip); this fake defaults to completing inline for the tests
    // that assert the post-completion state with no wait. Setting this to
    // `false` lets a test observe the synchronously-published pending row
    // before any completion fires, matching production's actual timing.
    var completesSynchronously = true
    private(set) var uploadedData: [Data] = []
    private(set) var pendingCompletions: [(Result<String, MediaUploadError>) -> Void] = []

    func uploadImage(_ data: Data, completion: @escaping (Result<String, MediaUploadError>) -> Void) {
        uploadedData.append(data)
        if completesSynchronously {
            completion(nextResult)
        } else {
            pendingCompletions.append(completion)
        }
    }
}

final class ConversationViewModelTests: XCTestCase {
    private var storage: IMStorage!
    private var sending: FakeMessageSending!
    private var uploading: FakeImageUploading!
    private var viewModel: ConversationViewModel!
    private var cancellables: Set<AnyCancellable> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        storage = try IMStorage.openInMemory()
        sending = FakeMessageSending()
        uploading = FakeImageUploading()
        viewModel = ConversationViewModel(storage: storage, messageSending: sending, imageUploading: uploading, target: "them", pageSize: 3, currentUserId: "me")
    }

    private func waitForFirstNonEmptyRows() {
        guard viewModel.rows.isEmpty else { return }
        let expectation = expectation(description: "row appears")
        // Multiple inserts can each trigger their own scheduled emission past
        // the synchronous-first-value guarantee of `.immediate` scheduling
        // (see MessageStore.messagesPublisher's doc comment), so this can
        // legitimately fire more than once — only the first occurrence is
        // significant here, but over-fulfillment must not crash the test.
        expectation.assertForOverFulfill = false
        viewModel.$rows.dropFirst().sink { rows in if !rows.isEmpty { expectation.fulfill() } }.store(in: &cancellables)
        wait(for: [expectation], timeout: 2)
    }

    func test_initialState_emptyRows() {
        XCTAssertEqual(viewModel.rows, [])
    }

    func test_existingMessage_loadsOnInit() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 1, conversationType: .single, target: "them", from: "them", content: .text("hi"), timestamp: 1_000, status: .unread, direction: .receive))

        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "hi")
        XCTAssertFalse(row.isOutgoing)
    }

    func test_sendText_callsMessageSendingWithFixedTarget() {
        viewModel.sendText("hello")
        XCTAssertEqual(sending.sentTexts.map { $0.text }, ["hello"])
        XCTAssertEqual(sending.sentTexts.map { $0.target }, ["them"])
    }

    func test_sendImage_showsPendingBubbleImmediately() {
        uploading.completesSynchronously = false // simulates the in-flight window before the (real, async) upload resolves

        viewModel.sendImage(fullImageData: Data([0x01]), thumbnail: Data([0x02]))

        guard case .pendingImage(let pending)? = viewModel.rows.first else { return XCTFail("expected a pending image row") }
        XCTAssertEqual(pending.thumbnail, Data([0x02]))
        XCTAssertEqual(pending.state, .uploading)
    }

    func test_sendImage_uploadSucceeds_removesPendingBubbleAndCallsSendImage() {
        uploading.nextResult = .success("https://example.com/img.png")

        viewModel.sendImage(fullImageData: Data([0x01]), thumbnail: Data([0x02]))

        XCTAssertTrue(viewModel.rows.isEmpty) // pending row removed; FakeMessageSending doesn't insert into storage, so no real row appears here
        XCTAssertEqual(sending.sentImages.count, 1)
        XCTAssertEqual(sending.sentImages.first?.remoteURL, "https://example.com/img.png")
        XCTAssertEqual(sending.sentImages.first?.thumbnail, Data([0x02]))
    }

    func test_sendImage_uploadFails_marksPendingBubbleAsFailed() {
        uploading.nextResult = .failure(.invalidUploadURL)

        viewModel.sendImage(fullImageData: Data([0x01]), thumbnail: Data([0x02]))

        guard case .pendingImage(let pending)? = viewModel.rows.first else { return XCTFail("expected a pending image row") }
        XCTAssertEqual(pending.state, .failed)
    }

    func test_retry_onFailedPendingImage_reUploadsWithSameData() {
        uploading.nextResult = .failure(.invalidUploadURL)
        viewModel.sendImage(fullImageData: Data([0x01]), thumbnail: Data([0x02]))
        guard case .pendingImage(let failedRow)? = viewModel.rows.first else { return XCTFail("expected a pending image row") }

        uploading.nextResult = .success("https://example.com/retried.png")
        viewModel.retry(row: .pendingImage(failedRow))

        XCTAssertEqual(uploading.uploadedData, [Data([0x01]), Data([0x01])])
        XCTAssertEqual(sending.sentImages.last?.remoteURL, "https://example.com/retried.png")
        XCTAssertTrue(viewModel.rows.isEmpty)
    }

    func test_retry_onFailedStoredMessage_callsResend() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 9, conversationType: .single, target: "them", from: "me", content: .text("oops"), timestamp: 1_000, status: .sendFailure, direction: .send))
        waitForFirstNonEmptyRows()

        guard case .message(let failedRow)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        viewModel.retry(row: .message(failedRow))

        XCTAssertEqual(sending.resentLocalMessageIds, [9])
    }

    func test_retry_onNonFailedMessage_isANoOp() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 9, conversationType: .single, target: "them", from: "me", content: .text("ok"), timestamp: 1_000, status: .sent, direction: .send))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        viewModel.retry(row: .message(row))

        XCTAssertTrue(sending.resentLocalMessageIds.isEmpty)
    }

    func test_loadMore_prependsOlderHistory() throws {
        for i in 0..<5 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), conversationType: .single, target: "them", from: "them", content: .text("msg\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        waitForFirstNonEmptyRows()

        XCTAssertEqual(viewModel.rows.count, 3) // pageSize: 3 — newest 3 of 5

        viewModel.loadMore()

        XCTAssertEqual(viewModel.rows.count, 5)
        guard case .message(let first)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(first.text, "msg0")
    }

    // MARK: - 引用定位

    func test_loadUntilLoaded_pagesBackUntilQuotedMessageIsInRows() throws {
        for i in 0..<10 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), messageUid: Int64(100 + i), conversationType: .single, target: "them", from: "them", content: .text("msg\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        waitForFirstNonEmptyRows()
        XCTAssertEqual(viewModel.rows.count, 3) // pageSize: 3 — msg0 不在第一页

        XCTAssertTrue(viewModel.loadUntilLoaded(messageUid: 100))

        let uids = viewModel.rows.compactMap { row -> Int64? in if case .message(let m) = row { return m.messageUid } else { return nil } }
        XCTAssertTrue(uids.contains(100))
    }

    func test_loadUntilLoaded_falseForMessageOfAnotherConversation() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 200, conversationType: .single, target: "other", from: "other", content: .text("x"), timestamp: 1_000, status: .unread, direction: .receive))
        try storage.messages.insert(StoredMessage(localMessageId: 2, messageUid: 201, conversationType: .single, target: "them", from: "them", content: .text("y"), timestamp: 1_001, status: .unread, direction: .receive))
        waitForFirstNonEmptyRows()

        XCTAssertFalse(viewModel.loadUntilLoaded(messageUid: 200))
        XCTAssertFalse(viewModel.loadUntilLoaded(messageUid: 999))
        let quote = QuoteInfo(messageUid: 200, userId: "other", userDisplayName: "o", digest: "x", contentType: 1)
        XCTAssertFalse(viewModel.canLocateQuoted(quote))
        XCTAssertEqual(viewModel.quotedFullText(quote), "x") // 不在本会话：退回摘要
    }

    func test_quotedFullText_usesLocalOriginalEvenWhenNotLoaded() throws {
        let long = String(repeating: "长", count: 150)
        try storage.messages.insert(StoredMessage(localMessageId: 0, messageUid: 300, conversationType: .single, target: "them", from: "them", content: .text(long), timestamp: 900, status: .unread, direction: .receive))
        for i in 1..<6 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), messageUid: Int64(300 + i), conversationType: .single, target: "them", from: "them", content: .text("m\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        waitForFirstNonEmptyRows()
        let quote = QuoteInfo(messageUid: 300, userId: "them", userDisplayName: "t", digest: QuoteInfo.textDigest(long), contentType: 1)

        XCTAssertEqual(viewModel.quotedFullText(quote), long)
        XCTAssertTrue(viewModel.canLocateQuoted(quote))
    }

    func test_quotedRow_exposesMediaOfLocalOriginal() throws {
        let thumb = Data([1, 2, 3])
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 400, conversationType: .single, target: "them", from: "them", content: .image(thumbnail: thumb, remoteURL: "https://x/a.jpg", localPath: nil), timestamp: 1_000, status: .unread, direction: .receive))
        try storage.messages.insert(StoredMessage(localMessageId: 2, messageUid: 401, conversationType: .single, target: "them", from: "them", content: .video(thumbnail: thumb, remoteURL: "https://x/v.mp4", localPath: nil, duration: 5), timestamp: 1_001, status: .unread, direction: .receive))
        waitForFirstNonEmptyRows()

        let image = viewModel.quotedRow(QuoteInfo(messageUid: 400, userId: "them", userDisplayName: "t", digest: "[图片]", contentType: 3))
        XCTAssertEqual(image?.imageThumbnail, thumb)
        XCTAssertEqual(image?.imageRemoteURL, "https://x/a.jpg")
        XCTAssertNil(image?.videoDuration)

        let video = viewModel.quotedRow(QuoteInfo(messageUid: 401, userId: "them", userDisplayName: "t", digest: "[视频]", contentType: 6))
        XCTAssertEqual(video?.videoDuration, 5)
        XCTAssertEqual(video?.imageRemoteURL, "https://x/v.mp4")

        XCTAssertNil(viewModel.quotedRow(QuoteInfo(messageUid: 999, userId: "them", userDisplayName: "t", digest: "[图片]", contentType: 3)))
    }

    func test_loadMore_setsCanLoadMoreFalseWhenFewerThanAPageRemains() throws {
        for i in 0..<4 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), conversationType: .single, target: "them", from: "them", content: .text("msg\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        waitForFirstNonEmptyRows()

        XCTAssertTrue(viewModel.canLoadMore)
        viewModel.loadMore() // only 1 older message exists beyond the initial page of 3

        XCTAssertFalse(viewModel.canLoadMore)
    }

    func test_newLiveMessageArrivingAfterLoadMore_doesNotDropThePreviouslyVisibleOldestLiveRow() throws {
        for i in 0..<5 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), conversationType: .single, target: "them", from: "them", content: .text("msg\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        waitForFirstNonEmptyRows()
        viewModel.loadMore() // olderRows now holds msg0,msg1; liveRows holds msg2,msg3,msg4

        let expectation = expectation(description: "new message arrives")
        expectation.assertForOverFulfill = false
        viewModel.$rows.dropFirst().sink { rows in if rows.count == 6 { expectation.fulfill() } }.store(in: &cancellables)
        try storage.messages.insert(StoredMessage(localMessageId: 5, conversationType: .single, target: "them", from: "them", content: .text("msg5"), timestamp: 1_005, status: .unread, direction: .receive))
        wait(for: [expectation], timeout: 2)

        XCTAssertEqual(viewModel.rows.compactMap { row -> String? in if case .message(let m) = row { return m.text } else { return nil } }, ["msg0", "msg1", "msg2", "msg3", "msg4", "msg5"])
    }

    func test_systemTipRowEvictedFromLiveWindow_migratesIntoOlderRowsDuringPaging() throws {
        let groupViewModel = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, target: "g1", conversationType: .group, pageSize: 3, currentUserId: "me")
        try storage.users.upsertProfile(uid: "u1", name: nil, displayName: "Alice", portrait: nil, mobile: nil, gender: 0, updateDt: 0)

        try storage.messages.insert(StoredMessage(localMessageId: 0, messageUid: 0, conversationType: .group, target: "g1", from: "them", content: .text("msg0"), timestamp: 1_000, status: .unread, direction: .receive))
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "u1",
            content: .groupNotification(type: .createGroup, operatorUid: "u1", memberUids: [], value: nil),
            timestamp: 1_001, status: .unread, direction: .receive
        ))
        for i in 2..<5 {
            try storage.messages.insert(StoredMessage(localMessageId: Int64(i), messageUid: Int64(i), conversationType: .group, target: "g1", from: "them", content: .text("msg\(i)"), timestamp: Int64(1_000 + i), status: .unread, direction: .receive))
        }
        let expectationFirst = expectation(description: "row appears")
        expectationFirst.assertForOverFulfill = false
        groupViewModel.$rows.dropFirst().sink { rows in if !rows.isEmpty { expectationFirst.fulfill() } }.store(in: &cancellables)
        wait(for: [expectationFirst], timeout: 2)

        groupViewModel.loadMore() // olderRows now holds msg0,(systemTip); liveRows holds msg2,msg3,msg4

        let expectation = expectation(description: "new message arrives")
        expectation.assertForOverFulfill = false
        groupViewModel.$rows.dropFirst().sink { rows in if rows.count == 6 { expectation.fulfill() } }.store(in: &cancellables)
        try storage.messages.insert(StoredMessage(localMessageId: 5, messageUid: 5, conversationType: .group, target: "g1", from: "them", content: .text("msg5"), timestamp: 1_005, status: .unread, direction: .receive))
        wait(for: [expectation], timeout: 2)

        XCTAssertEqual(groupViewModel.rows.count, 6)
        guard case .systemTip(let tip) = groupViewModel.rows[1] else { return XCTFail("expected the createGroup notification to have migrated into olderRows as a .systemTip row, in timestamp order between msg0 and msg2") }
        XCTAssertEqual(tip.text, "Alice创建了群组")
        XCTAssertEqual(groupViewModel.rows.compactMap { row -> String? in
            switch row {
            case .message(let m): return m.text
            case .systemTip: return "<systemTip>"
            case .pendingImage, .pendingVideo, .pendingVoice, .timeHeader, .streaming: return nil
            }
        }, ["msg0", "<systemTip>", "msg2", "msg3", "msg4", "msg5"])
    }

    func test_groupTextMessage_received_populatesSenderDisplayNameAndAvatar() throws {
        try storage.users.upsertProfile(uid: "sender1", name: nil, displayName: "Alice", portrait: "http://x/a.png", mobile: nil, gender: 0, updateDt: 0)
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "sender1", content: .text("hi"), timestamp: 1_000, status: .unread, direction: .receive))
        let viewModel = makeGroupViewModel(target: "g1")

        let row = try waitForFirstRow(viewModel)

        guard case .message(let message) = row else { return XCTFail("expected .message") }
        XCTAssertEqual(message.senderDisplayName, "Alice")
        XCTAssertEqual(message.senderAvatarURL, "http://x/a.png")
    }

    func test_groupTextMessage_sentByMe_hasNilSenderFields() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "me", content: .text("hi"), timestamp: 1_000, status: .sent, direction: .send))
        let viewModel = makeGroupViewModel(target: "g1")

        let row = try waitForFirstRow(viewModel)

        guard case .message(let message) = row else { return XCTFail("expected .message") }
        XCTAssertNil(message.senderDisplayName)
    }

    func test_singleChatTextMessage_neverHasSenderFields() throws {
        try storage.messages.insert(StoredMessage(localMessageId: 1, messageUid: 1, conversationType: .single, target: "u2", from: "u2", content: .text("hi"), timestamp: 1_000, status: .unread, direction: .receive))
        let viewModel = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, target: "u2", conversationType: .single, currentUserId: "me")

        let row = try waitForFirstRow(viewModel)

        guard case .message(let message) = row else { return XCTFail("expected .message") }
        XCTAssertNil(message.senderDisplayName)
    }

    func test_groupNotificationMessage_rendersAsSystemTipWithChineseText() throws {
        try storage.users.upsertProfile(uid: "u1", name: nil, displayName: "Alice", portrait: nil, mobile: nil, gender: 0, updateDt: 0)
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "u1",
            content: .groupNotification(type: .createGroup, operatorUid: "u1", memberUids: [], value: nil),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        let viewModel = makeGroupViewModel(target: "g1")

        let row = try waitForFirstRow(viewModel)

        guard case .systemTip(let tip) = row else { return XCTFail("expected .systemTip") }
        XCTAssertEqual(tip.text, "Alice创建了群组")
    }

    func test_groupNotificationMessage_operatorIsMe_substitutesNin() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "me",
            content: .groupNotification(type: .quitGroup, operatorUid: "me", memberUids: [], value: nil),
            timestamp: 1_000, status: .sent, direction: .send
        ))
        let viewModel = makeGroupViewModel(target: "g1")

        let row = try waitForFirstRow(viewModel)

        guard case .systemTip(let tip) = row else { return XCTFail("expected .systemTip") }
        XCTAssertEqual(tip.text, "您退出了群组")
    }

    func test_groupNotificationMessage_changeGroupName_includesNewNameInQuotes() throws {
        try storage.users.upsertProfile(uid: "u1", name: nil, displayName: "Alice", portrait: nil, mobile: nil, gender: 0, updateDt: 0)
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "u1",
            content: .groupNotification(type: .changeGroupName, operatorUid: "u1", memberUids: [], value: "新群名"),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        let viewModel = makeGroupViewModel(target: "g1")

        let row = try waitForFirstRow(viewModel)

        guard case .systemTip(let tip) = row else { return XCTFail("expected .systemTip") }
        XCTAssertEqual(tip.text, "Alice修改群名为「新群名」")
    }

    func test_retry_onSystemTipRow_isNoOp() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 1, conversationType: .group, target: "g1", from: "u1",
            content: .groupNotification(type: .dismissGroup, operatorUid: "u1", memberUids: [], value: nil),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        let viewModel = makeGroupViewModel(target: "g1")
        let row = try waitForFirstRow(viewModel)

        viewModel.retry(row: row) // must not crash
    }

    func test_sendText_withMentionParams_forwardsThemToMessageSending() throws {
        // Uses the file's existing `sending` fixture (the updated
        // `FakeMessageSending` from this task's Step 3) rather than
        // constructing a separate one.
        viewModel.sendText("hi @u2", mentionedType: 1, mentionedTargets: ["u2"])

        XCTAssertEqual(sending.lastMentionedType, 1)
        XCTAssertEqual(sending.lastMentionedTargets, ["u2"])
    }

    func test_groupMemberCandidatesForMention_returnsActiveMembersWithDisplayNames() throws {
        try storage.groups.upsertMember(StoredGroupMember(groupId: "g1", memberId: "u2", memberType: .normal, updateDt: 0))
        try storage.groups.upsertMember(StoredGroupMember(groupId: "g1", memberId: "u3", memberType: .removed, updateDt: 0))
        try storage.users.upsertProfile(uid: "u2", name: nil, displayName: "Bob", portrait: "http://p/u2.png", mobile: nil, gender: 0, updateDt: 0)
        let viewModel = makeGroupViewModel(target: "g1")

        let candidates = viewModel.groupMemberCandidatesForMention()

        XCTAssertEqual(candidates.map(\.uid), ["u2"])
        XCTAssertEqual(candidates.map(\.displayName), ["Bob"])
        XCTAssertEqual(candidates.map(\.avatarURL), ["http://p/u2.png"])
    }

    func test_groupMemberCandidatesForMention_onSingleChat_returnsEmpty() throws {
        let viewModel = ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, target: "u2", conversationType: .single, currentUserId: "me")

        XCTAssertEqual(viewModel.groupMemberCandidatesForMention().count, 0)
    }

    func test_incomingGroupMessage_rowCarriesSenderUid() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .group, target: "g1", from: "u1",
            content: .text("hi"), timestamp: 1_000, status: .unread, direction: .receive
        ))
        let viewModel = makeGroupViewModel(target: "g1")

        guard case .message(let row) = try waitForFirstRow(viewModel) else { return XCTFail("expected .message") }
        XCTAssertEqual(row.senderUid, "u1")
    }

    func test_outgoingMessage_rowSenderUidIsNil() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .group, target: "g1", from: "me",
            content: .text("hi"), timestamp: 1_000, status: .sent, direction: .send
        ))
        let viewModel = makeGroupViewModel(target: "g1")

        guard case .message(let row) = try waitForFirstRow(viewModel) else { return XCTFail("expected .message") }
        XCTAssertNil(row.senderUid)
    }

    func test_recalledBySelf_rendersAsSystemTipWithNin() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 10, messageUid: 500,
            conversationType: .single, target: "them", from: "me",
            content: .recalled(operatorId: "me"),
            timestamp: 5_000, status: .sent, direction: .send
        ))
        try storage.conversations.recordIncomingMessage(
            conversationType: .single, target: "them", line: 0,
            messageUid: 500, timestamp: 5_000, incrementUnread: false
        )

        waitForFirstNonEmptyRows()

        let tipRows = viewModel.rows.compactMap { row -> SystemTipRow? in
            if case .systemTip(let tip) = row { return tip }
            return nil
        }
        XCTAssertTrue(tipRows.contains { $0.text == "您撤回了一条消息" }, "rows: \(viewModel.rows)")
    }

    func test_recalledByOther_rendersAsSystemTipWithDisplayName() throws {
        try storage.users.upsertProfile(uid: "them", name: nil, displayName: "Alice", portrait: nil, mobile: nil, gender: 0, updateDt: 0)
        try storage.messages.insert(StoredMessage(
            localMessageId: 11, messageUid: 501,
            conversationType: .single, target: "them", from: "them",
            content: .recalled(operatorId: "them"),
            timestamp: 5_001, status: .unread, direction: .receive
        ))
        try storage.conversations.recordIncomingMessage(
            conversationType: .single, target: "them", line: 0,
            messageUid: 501, timestamp: 5_001, incrementUnread: true
        )

        waitForFirstNonEmptyRows()

        let tipRows = viewModel.rows.compactMap { row -> SystemTipRow? in
            if case .systemTip(let tip) = row { return tip }
            return nil
        }
        XCTAssertTrue(tipRows.contains { $0.text == "Alice撤回了一条消息" }, "rows: \(viewModel.rows)")
    }

    func test_recalledByOtherWithNoProfile_fallsBackToUid() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 12, messageUid: 502,
            conversationType: .single, target: "unknown-uid", from: "unknown-uid",
            content: .recalled(operatorId: "unknown-uid"),
            timestamp: 5_002, status: .unread, direction: .receive
        ))
        try storage.conversations.recordIncomingMessage(
            conversationType: .single, target: "unknown-uid", line: 0,
            messageUid: 502, timestamp: 5_002, incrementUnread: true
        )

        let unknownUidViewModel = ConversationViewModel(storage: storage, messageSending: sending, imageUploading: uploading, target: "unknown-uid", pageSize: 3, currentUserId: "me")
        let expectation = expectation(description: "row appears for unknown-uid")
        expectation.assertForOverFulfill = false
        unknownUidViewModel.$rows.dropFirst().sink { rows in if !rows.isEmpty { expectation.fulfill() } }.store(in: &cancellables)
        wait(for: [expectation], timeout: 2)

        let tipRows = unknownUidViewModel.rows.compactMap { row -> SystemTipRow? in
            if case .systemTip(let tip) = row { return tip }
            return nil
        }
        XCTAssertTrue(tipRows.contains { $0.text == "unknown-uid撤回了一条消息" }, "rows: \(unknownUidViewModel.rows)")
    }

    func test_sendVideo_whileUploading_showsPendingVideoRow() {
        let fakeVideo = FakeVideoUploading()
        fakeVideo.completesSynchronously = false
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            videoUploading: fakeVideo, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVideo(videoData: Data([0x01, 0x02]), thumbnail: Data([0x03]), duration: 10)
        XCTAssertEqual(vm.rows.count, 1)
        guard case .pendingVideo(let p) = vm.rows.first else {
            return XCTFail("Expected .pendingVideo, got \(String(describing: vm.rows.first))")
        }
        XCTAssertEqual(p.state, .uploading)
        XCTAssertEqual(p.duration, 10)
    }

    func test_sendVideo_onUploadSuccess_removePendingAndSendsMessage() {
        let fakeVideo = FakeVideoUploading()
        fakeVideo.nextResult = .success("https://example.com/v.mp4")
        fakeVideo.completesSynchronously = true
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            videoUploading: fakeVideo, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVideo(videoData: Data([0x01]), thumbnail: Data([0x02]), duration: 5)
        // pendingVideo removed after successful upload
        XCTAssertTrue(vm.rows.allSatisfy { if case .pendingVideo = $0 { return false }; return true })
        XCTAssertEqual(sending.sentVideos.first?.remoteURL, "https://example.com/v.mp4")
        XCTAssertEqual(sending.sentVideos.first?.duration, 5)
    }

    func test_sendVideo_onUploadFailure_showsFailedPendingRow() {
        let fakeVideo = FakeVideoUploading()
        fakeVideo.nextResult = .failure(.invalidUploadURL)
        fakeVideo.completesSynchronously = true
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            videoUploading: fakeVideo, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVideo(videoData: Data([0x01]), thumbnail: Data([0x02]), duration: 5)
        guard case .pendingVideo(let p) = vm.rows.first else {
            return XCTFail("Expected .pendingVideo")
        }
        XCTAssertEqual(p.state, .failed)
    }

    func test_sendVoice_whileUploading_showsPendingVoiceRow() {
        let fakeVoice = FakeVoiceUploading()
        fakeVoice.completesSynchronously = false
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            voiceUploading: fakeVoice, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVoice(audioData: Data([0x01, 0x02]), duration: 7, fileName: "a.amr")
        XCTAssertEqual(vm.rows.count, 1)
        guard case .pendingVoice(let p) = vm.rows.first else {
            return XCTFail("Expected .pendingVoice, got \(String(describing: vm.rows.first))")
        }
        XCTAssertEqual(p.state, .uploading)
        XCTAssertEqual(p.duration, 7)
    }

    func test_sendVoice_onUploadSuccess_removePendingAndSendsMessage() {
        let fakeVoice = FakeVoiceUploading()
        fakeVoice.nextResult = .success("https://example.com/a.amr")
        fakeVoice.completesSynchronously = true
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            voiceUploading: fakeVoice, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVoice(audioData: Data([0x01]), duration: 7, fileName: "a.amr")
        XCTAssertTrue(vm.rows.allSatisfy { if case .pendingVoice = $0 { return false }; return true })
        XCTAssertEqual(sending.sentVoices.first?.remoteURL, "https://example.com/a.amr")
        XCTAssertEqual(sending.sentVoices.first?.duration, 7)
    }

    func test_sendVoice_onUploadFailure_showsFailedPendingRow() {
        let fakeVoice = FakeVoiceUploading()
        fakeVoice.nextResult = .failure(.invalidUploadURL)
        fakeVoice.completesSynchronously = true
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            voiceUploading: fakeVoice, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVoice(audioData: Data([0x01]), duration: 7, fileName: "a.amr")
        guard case .pendingVoice(let p) = vm.rows.first else {
            return XCTFail("Expected .pendingVoice")
        }
        XCTAssertEqual(p.state, .failed)
    }

    func test_retryPendingVoice_reuploadsAndSends() {
        let fakeVoice = FakeVoiceUploading()
        fakeVoice.nextResult = .failure(.invalidUploadURL)
        fakeVoice.completesSynchronously = true
        let vm = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            voiceUploading: fakeVoice, target: "them", pageSize: 3, currentUserId: "me"
        )
        vm.sendVoice(audioData: Data([0x01]), duration: 7, fileName: "a.amr")
        guard case .pendingVoice(let failed)? = vm.rows.first, failed.state == .failed else {
            return XCTFail("Expected failed .pendingVoice")
        }

        fakeVoice.nextResult = .success("https://example.com/a.amr")
        vm.retry(row: .pendingVoice(failed))

        XCTAssertTrue(vm.rows.allSatisfy { if case .pendingVoice = $0 { return false }; return true })
        XCTAssertEqual(sending.sentVoices.first?.remoteURL, "https://example.com/a.amr")
        XCTAssertEqual(fakeVoice.uploadedData.count, 2)
    }

    func testMakeRow_video_setsVideoDuration() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "them",
            content: .video(thumbnail: Data([0xFF]), remoteURL: "https://example.com/v.mp4", localPath: nil, duration: 42),
            timestamp: 1_000, status: .unread, direction: .receive
        ))

        waitForFirstNonEmptyRows()

        guard case .message(let m)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(m.videoDuration, 42)
    }

    private func makeGroupViewModel(target: String) -> ConversationViewModel {
        ConversationViewModel(storage: storage, messageSending: nil, imageUploading: nil, target: target, conversationType: .group, currentUserId: "me")
    }

    private func waitForFirstRow(_ viewModel: ConversationViewModel) throws -> ChatMessageRow {
        try XCTUnwrap(viewModel.rows.first)
    }

    func test_callRecordRow_audioOnlyConnected_showsDurationText() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "me",
            content: .callRecord(callId: "call-1", targetId: "them", audioOnly: true, status: 2, connectTime: 5_000, endTime: 65_000),
            timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📞 语音通话 01:00")
    }

    func test_callRecordRow_videoConnected_showsDurationTextWithVideoIcon() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "me",
            content: .callRecord(callId: "call-1", targetId: "them", audioOnly: false, status: 2, connectTime: 5_000, endTime: 35_000),
            timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📹 视频通话 00:30")
    }

    func test_callRecordRow_neverConnected_outgoing_showsCancelledText() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "me",
            content: .callRecord(callId: "call-1", targetId: "them", audioOnly: true, status: 2, connectTime: 0, endTime: 0),
            timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📞 已取消")
    }

    func test_callRecordRow_neverConnected_incoming_showsMissedText() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "them",
            content: .callRecord(callId: "call-1", targetId: "me", audioOnly: false, status: 2, connectTime: 0, endTime: 0),
            timestamp: 1_000, status: .read, direction: .receive
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📹 未接听")
    }

    func test_callRecordRow_inProgress_showsPlainKindTextNoDuration() throws {
        // status 0/1 rows are only ever momentarily on screen mid-call in
        // production (this device's own CallManager updates them to status
        // 2 the instant the call ends) — but the rendering function itself
        // is a pure mapping that can still receive these values, so this
        // closes the one branch the other 3 tests don't reach.
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "me",
            content: .callRecord(callId: "call-1", targetId: "them", audioOnly: true, status: 1, connectTime: 5_000, endTime: 0),
            timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📞 语音通话")
    }

    /// Status 3 == `CallManager.endSession`'s `.acceptedElsewhere` outcome
    /// (对齐 Android `VoipMessageViewHolder`)——本端还在响铃时账号的另一
    /// 台设备接听了,不能显示"未接听"。
    func test_callRecordRow_acceptedOnOtherDevice_showsAcceptedElsewhereText() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "them",
            content: .callRecord(callId: "call-1", targetId: "me", audioOnly: false, status: 3, connectTime: 0, endTime: 0),
            timestamp: 1_000, status: .read, direction: .receive
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(row.text, "📹 已在其他设备接听")
    }

    func testMakeRow_location_setsLocationCoordinatesAndTitle() throws {
        let thumbnail = Data([0xAA])
        try storage.messages.insert(StoredMessage(
            localMessageId: 1, conversationType: .single, target: "them", from: "them",
            content: .location(lat: 31.23, lng: 121.47, title: "上海市中心", thumbnail: thumbnail),
            timestamp: 1_000, status: .unread, direction: .receive
        ))

        waitForFirstNonEmptyRows()

        guard case .message(let m)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertEqual(m.locationLat, 31.23)
        XCTAssertEqual(m.locationLng, 121.47)
        XCTAssertEqual(m.text, "上海市中心")
        XCTAssertEqual(m.imageThumbnail, thumbnail)
    }

    func testMakeRow_location_nilThumbnail_locationLatNonNil() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 2, conversationType: .single, target: "them", from: "them",
            content: .location(lat: 22.5, lng: 114.1, title: "深圳", thumbnail: nil),
            timestamp: 1_000, status: .unread, direction: .receive
        ))

        waitForFirstNonEmptyRows()

        guard case .message(let m)? = viewModel.rows.first else { return XCTFail("expected a message row") }
        XCTAssertNotNil(m.locationLat)
        XCTAssertNil(m.imageThumbnail)
    }

    // MARK: - canRecall

    func test_canRecall_outgoingAckedMessage_returnsTrue() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 200, messageUid: 1001,
            conversationType: .single, target: "them", from: "me",
            content: .text("hi"), timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }
        XCTAssertTrue(viewModel.canRecall(row: row))
    }

    func test_canRecall_outgoingUnackedMessage_returnsFalse() throws {
        // messageUid == 0 means not yet acked
        try storage.messages.insert(StoredMessage(
            localMessageId: 201, messageUid: 0,
            conversationType: .single, target: "them", from: "me",
            content: .text("pending"), timestamp: 1_000, status: .sending, direction: .send
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }
        XCTAssertFalse(viewModel.canRecall(row: row))
    }

    func test_canRecall_incomingSingleChatMessage_returnsFalse() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 202, messageUid: 1002,
            conversationType: .single, target: "them", from: "them",
            content: .text("their msg"), timestamp: 1_000, status: .unread, direction: .receive
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }
        XCTAssertFalse(viewModel.canRecall(row: row))
    }

    // MARK: - deleteMessage

    func test_deleteMessage_removesRowFromStorageAndPublisher() throws {
        _ = try storage.messages.insert(StoredMessage(
            localMessageId: 300, conversationType: .single, target: "them", from: "them",
            content: .text("delete me"), timestamp: 1_000, status: .unread, direction: .receive
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }

        let disappearExpectation = expectation(description: "rows becomes empty")
        disappearExpectation.assertForOverFulfill = false
        viewModel.$rows.dropFirst().sink { rows in
            if rows.isEmpty { disappearExpectation.fulfill() }
        }.store(in: &cancellables)

        viewModel.deleteMessage(row: row)
        wait(for: [disappearExpectation], timeout: 2)

        XCTAssertNil(try storage.messages.message(localMessageId: 300))
    }

    // MARK: - recallMessage

    func test_recallMessage_callsSendingRecallWithCorrectUid() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 400, messageUid: 2000,
            conversationType: .single, target: "them", from: "me",
            content: .text("recall me"), timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }

        var completionFired = false
        viewModel.recallMessage(row: row) { _ in completionFired = true }

        XCTAssertEqual(sending.recallCalls.last?.messageUid, 2000)
        XCTAssertTrue(completionFired)
    }

    // MARK: - forward

    func test_forward_textMessage_callsSendTextOnTarget() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 500, messageUid: 3000,
            conversationType: .single, target: "them", from: "me",
            content: .text("forward this"), timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }

        let targetConv = ConversationRow(
            conversationType: .single, target: "other", line: 0,
            displayName: "Other", avatarURL: nil, previewText: "",
            timestamp: 0, unreadCount: 0, hasUnreadMention: false,
            isTop: false, isMuted: false, lastMessageStatus: nil
        )
        viewModel.forward(row: row, to: targetConv, note: nil)

        XCTAssertEqual(sending.sentTexts.last?.target, "other")
        XCTAssertEqual(sending.sentTexts.last?.text, "forward this")
    }

    func test_forward_withNote_sendsTwoMessages() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 501, messageUid: 3001,
            conversationType: .single, target: "them", from: "me",
            content: .text("msg"), timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()
        guard case .message(let row) = viewModel.rows.first else { return XCTFail() }

        let targetConv = ConversationRow(
            conversationType: .single, target: "other", line: 0,
            displayName: "Other", avatarURL: nil, previewText: "",
            timestamp: 0, unreadCount: 0, hasUnreadMention: false,
            isTop: false, isMuted: false, lastMessageStatus: nil
        )
        viewModel.forward(row: row, to: targetConv, note: "check this out")

        XCTAssertEqual(sending.sentTexts.count, 2)
        XCTAssertEqual(sending.sentTexts[0].text, "msg")
        XCTAssertEqual(sending.sentTexts[1].text, "check this out")
    }

    func test_voiceMessage_rowHasVoiceDuration() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 50, conversationType: .single, target: "them", from: "them",
            content: .voice(remoteURL: "https://cdn/v.amr", localPath: nil, duration: 12),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row) = viewModel.rows.first else { return XCTFail("expected message row") }
        XCTAssertEqual(row.voiceDuration, 12)
        XCTAssertEqual(row.imageRemoteURL, "https://cdn/v.amr")
    }

    func test_fileMessage_rowHasFileNameAndSize() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 51, conversationType: .single, target: "them", from: "them",
            content: .file(name: "report.pdf", size: 204800, remoteURL: "https://cdn/r.pdf", localPath: nil),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row) = viewModel.rows.first else { return XCTFail("expected message row") }
        XCTAssertEqual(row.fileName, "report.pdf")
        XCTAssertEqual(row.fileSize, 204800)
        XCTAssertEqual(row.imageRemoteURL, "https://cdn/r.pdf")
    }

    func test_sentMessage_rowHasMessageUid() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 52, messageUid: 9999,
            conversationType: .single, target: "them", from: "me",
            content: .text("hi"), timestamp: 1_000, status: .sent, direction: .send
        ))
        waitForFirstNonEmptyRows()

        guard case .message(let row) = viewModel.rows.first else { return XCTFail("expected message row") }
        XCTAssertEqual(row.messageUid, 9999)
    }

    /// 群资料页切换「显示群成员昵称」后返回,会话页靠 reprocessMessages
    /// 重建行来立即反映开关——锁住这条链路:开关翻转 + reprocess 后,
    /// **所有**消息行(包括 loadMore 分页进来的老历史)的 senderDisplayName
    /// 必须跟着翻转。此前 reprocess 只重建 live 窗口,分页行保持旧昵称,
    /// 表现为"要重开会话页才生效"。
    func test_reprocessMessages_reflectsNicknameToggleFlip_includingPagedHistory() throws {
        let groupId = "group-nick"
        let defaultsKey = "showMemberNicknames_\(groupId)"
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: defaultsKey) }

        try storage.users.upsertProfile(uid: "u1", name: nil, displayName: "Alice", portrait: nil, mobile: nil, gender: 0, updateDt: 0)
        // 6 条消息、pageSize 3:后 3 条进 live 窗口,前 3 条留给 loadMore。
        for index in 0..<6 {
            try storage.messages.insert(StoredMessage(
                localMessageId: Int64(60 + index), conversationType: .group, target: groupId, from: "u1",
                content: .text("msg\(index)"), timestamp: Int64(1_000 + index), status: .unread, direction: .receive
            ))
        }

        let groupViewModel = ConversationViewModel(
            storage: storage, messageSending: sending, imageUploading: uploading,
            target: groupId, conversationType: .group, pageSize: 3, currentUserId: "me"
        )
        if groupViewModel.rows.isEmpty {
            let expectation = expectation(description: "group rows appear")
            expectation.assertForOverFulfill = false
            groupViewModel.$rows.dropFirst().sink { rows in if !rows.isEmpty { expectation.fulfill() } }.store(in: &cancellables)
            wait(for: [expectation], timeout: 2)
        }
        groupViewModel.loadMore()

        func nicknameStates() -> [String?] {
            groupViewModel.rows.compactMap { row -> String?? in
                if case .message(let m) = row { return .some(m.senderDisplayName) }
                return nil
            }.map { $0 }
        }
        XCTAssertEqual(nicknameStates().count, 6, "live 3 条 + 分页 3 条应全部在场")
        XCTAssertTrue(nicknameStates().allSatisfy { $0 == "Alice" }, "开关默认打开,全部行应显示昵称")

        UserDefaults.standard.set(false, forKey: defaultsKey)
        groupViewModel.reprocessMessages()
        XCTAssertTrue(nicknameStates().allSatisfy { $0 == nil }, "关闭开关 + reprocess 后,分页行的昵称也必须消失: \(nicknameStates())")

        UserDefaults.standard.set(true, forKey: defaultsKey)
        groupViewModel.reprocessMessages()
        XCTAssertTrue(nicknameStates().allSatisfy { $0 == "Alice" }, "重新打开开关 + reprocess 后全部行应恢复昵称")
    }

    func test_markPlayed_setsIncomingVoiceToPlayed() throws {
        let inserted = try storage.messages.insert(StoredMessage(
            localMessageId: 1, messageUid: 900, conversationType: .single, target: "them", from: "them",
            content: .voice(remoteURL: "http://x/a.amr", localPath: nil, duration: 3),
            timestamp: 1_000, status: .unread, direction: .receive
        ))
        let row = StoredMessageRow(storageId: inserted.id!, localMessageId: 1, messageUid: 900, isOutgoing: false,
                                   status: .unread, timestamp: 1_000, text: "[语音]", imageThumbnail: nil,
                                   imageRemoteURL: "http://x/a.amr", voiceDuration: 3)

        viewModel.markPlayed(row: row)

        XCTAssertEqual(try storage.messages.message(uid: 900)?.status, .played)
    }
}
