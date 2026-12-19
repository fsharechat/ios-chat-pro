import XCTest
import Combine
import IMClient
import IMTransport
import IMProto
import IMStorage
@testable import IMMessaging

final class MessagingServiceTests: XCTestCase {
    private var fakeTransport: FakeTransportConnection!
    private var scheduler: ManualScheduler!
    /// `IMClient` 自己的定时器(握手超时/心跳/退避重连)走独立 scheduler,
    /// 这样 `scheduler` 上排的就只有 `MessagingService` 的定时器,
    /// `fireNext()` 的顺序不会被连接层的内部计时打乱。
    private var clientScheduler: ManualScheduler!
    private var imClient: IMClient!
    private var storage: IMStorage!
    private var service: MessagingService!
    private var cancellables: Set<AnyCancellable> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        fakeTransport = FakeTransportConnection()
        scheduler = ManualScheduler()
        clientScheduler = ManualScheduler()
        storage = try IMStorage.openInMemory()

        let plaintext = Data("\(Data("password".utf8).base64EncodedString())|mySecretKey12345|ignored".utf8)
        let token = try WireCrypto.encrypt(plaintext, key: WireCrypto.defaultKey).base64EncodedString()
        let configuration = IMClientConfiguration(hosts: "host", port: 6789, userId: "me", token: token, clientIdentifier: "device-1")
        imClient = try IMClient(configuration: configuration, scheduler: clientScheduler, transportFactory: { [unowned self] _, _ in self.fakeTransport })
        service = MessagingService(imClient: imClient, storage: storage, scheduler: scheduler)

        imClient.connect()
        fakeTransport.simulate(.connected)
        fakeTransport.completeOldestSend() // CONNECT message send completes; transport is now ready for business messages
    }

    private func decodeOnlySentFrame() throws -> Frame {
        let frame = try XCTUnwrap(FrameDecoder().feed(fakeTransport.sentFrames.last!).first)
        return frame
    }

    func test_sendText_insertsLocalEchoAndSendsCorrectWireFrame() throws {
        try service.sendText(to: "them", text: "hello")

        let echo = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(echo?.content, .text("hello"))
        XCTAssertEqual(echo?.status, .sending)

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.signal, .publish)
        XCTAssertEqual(frame.header.subSignal, .ms)
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(wireMessage.fromUser, "me")
        XCTAssertEqual(wireMessage.conversation.target, "them")
        XCTAssertEqual(try MessageContentCodec.decode(wireMessage.content), .text("hello"))
        XCTAssertEqual(wireMessage.localMessageID, echo?.localMessageId)
    }

    func test_sendText_ackArrival_updatesStatusAndMessageUid() throws {
        try service.sendText(to: "them", text: "hello")
        let sentFrame = try decodeOnlySentFrame()

        var ackBody: [UInt8] = [0x00]
        let uidBytes = (0..<8).map { UInt8((UInt64(bitPattern: 999) >> (8 * (7 - $0))) & 0xFF) }
        let tsBytes = (0..<8).map { UInt8((UInt64(bitPattern: 1_234) >> (8 * (7 - $0))) & 0xFF) }
        ackBody += uidBytes + tsBytes
        let ackFrameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .ms, messageId: sentFrame.header.messageId, body: Data(ackBody))
        fakeTransport.simulateReceivedData(ackFrameBytes)

        let updated = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(updated?.status, .sent)
        XCTAssertEqual(updated?.messageUid, 999)
    }

    /// 会话列表的「发送中.../发送失败」前缀由 conversationsPublisher 驱动;
    /// ack 只更新 messages 表的话该 publisher 不会再发布,列表就永远停在
    /// 「发送中...」(本用例守护的回归)—— ack 落地必须同事务 touch 会话行。
    func test_sendText_ackArrival_touchesConversationRowSoTheListPublisherFires() throws {
        try service.sendText(to: "them", text: "hello")
        let sentFrame = try decodeOnlySentFrame()

        let initialSnapshot = expectation(description: "initial conversations snapshot")
        let postAckEmission = expectation(description: "conversations re-published after ack")
        var emissions = 0
        storage.conversations.conversationsPublisher()
            .replaceError(with: [])
            .sink { _ in
                emissions += 1
                if emissions == 1 { initialSnapshot.fulfill() }
                if emissions == 2 { postAckEmission.fulfill() }
            }
            .store(in: &cancellables)
        wait(for: [initialSnapshot], timeout: 2)

        var ackBody: [UInt8] = [0x00]
        ackBody += (0..<8).map { UInt8((UInt64(bitPattern: 999) >> (8 * (7 - $0))) & 0xFF) }
        ackBody += (0..<8).map { UInt8((UInt64(bitPattern: 1_234) >> (8 * (7 - $0))) & 0xFF) }
        let ackFrameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .ms, messageId: sentFrame.header.messageId, body: Data(ackBody))
        fakeTransport.simulateReceivedData(ackFrameBytes)

        wait(for: [postAckEmission], timeout: 2)
        XCTAssertEqual(try storage.messages.messages(conversationType: .single, target: "them").first?.status, .sent)
    }

    func test_sendText_timeout_marksSendFailure() throws {
        try service.sendText(to: "them", text: "hello")

        XCTAssertTrue(scheduler.scheduledDelays.contains(5))
        scheduler.fireNext() // fires the 5s ack timeout (the only thing scheduled at this point)

        let updated = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(updated?.status, .sendFailure)
    }

    func test_receivingPullResult_isHandledEndToEnd() throws {
        var pullResult = Im_PullMessageResult()
        var wireMessage = Im_Message()
        wireMessage.messageID = 100
        wireMessage.fromUser = "them"
        wireMessage.conversation.type = 0 // single — `required` on the wire
        wireMessage.conversation.target = "them"
        wireMessage.conversation.line = 0 // `required` on the wire
        wireMessage.content = MessageContentCodec.encode(.text("incoming"))
        wireMessage.serverTimestamp = 1_000
        pullResult.message = [wireMessage]
        pullResult.current = 100 // `required` on the wire
        pullResult.head = 100
        var body = Data([0x00]) // success error-code byte — every PUB_ACK response has this prefix, enforced server-side
        body += try pullResult.serializedData()
        let frameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        XCTAssertEqual(try storage.messages.message(uid: 100)?.content, .text("incoming"))
        XCTAssertEqual(try storage.syncState.get().msgHead, 100)
    }

    func test_receivingNotify_sendsAPullRequest() throws {
        var notify = Im_NotifyMessage()
        notify.head = 50
        notify.type = 0
        let body = try notify.serializedData()
        let frameBytes = FrameEncoder.encode(signal: .publish, subSignal: .mn, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.signal, .publish)
        XCTAssertEqual(frame.header.subSignal, .mp)
        let request = try Im_PullMessageRequest(serializedBytes: frame.body)
        XCTAssertEqual(request.id, 49) // head - 1
    }

    func test_pullMessagesSinceLastSync_seedsRequestFromTheLocallyPersistedHead() throws {
        try storage.syncState.set(StoredSyncState(msgHead: 77, friendHead: 0, friendRequestHead: 0, settingHead: 0))

        service.pullMessagesSinceLastSync()

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.subSignal, .mp)
        let request = try Im_PullMessageRequest(serializedBytes: frame.body)
        XCTAssertEqual(request.id, 77)
    }

    /// The regression this guards against: using the CONNECT_ACK payload's
    /// `msgHead` (the server's *current* head) as the first pull's cursor
    /// instead of the locally persisted one always comes back empty, even
    /// when the account has real history — see `pullMessagesSinceLastSync`'s
    /// doc comment.
    func test_pullMessagesSinceLastSync_onFreshDevice_seedsRequestFromZeroNotFromAnyServerHead() throws {
        service.pullMessagesSinceLastSync()

        let frame = try decodeOnlySentFrame()
        let request = try Im_PullMessageRequest(serializedBytes: frame.body)
        XCTAssertEqual(request.id, 0)
    }

    // MARK: - 首次同步状态（会话列表骨架屏）

    private func simulatePullResult(head: Int64) throws {
        var result = Im_PullMessageResult()
        result.head = head
        result.current = head
        var body = Data([0])
        body.append(try result.serializedData())
        fakeTransport.simulateReceivedData(FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 0, body: body))
    }

    func test_initialSyncing_onFreshDevice_isTrueUntilFirstPullResultIsProcessed() throws {
        var changes: [Bool] = []
        service.onInitialSyncingChange = { changes.append($0) }

        service.pullMessagesSinceLastSync()
        XCTAssertTrue(service.isInitialSyncing)

        // 新用户没有任何消息，应答为 head=0 也要结束
        try simulatePullResult(head: 0)
        XCTAssertFalse(service.isInitialSyncing)
        XCTAssertEqual(changes, [true, false])
    }

    func test_initialSyncing_withLocalHistory_staysFalse() throws {
        try storage.syncState.set(StoredSyncState(msgHead: 77, friendHead: 0, friendRequestHead: 0, settingHead: 0))
        service.beginInitialSyncIfNeeded()
        service.pullMessagesSinceLastSync()
        XCTAssertFalse(service.isInitialSyncing)
    }

    func test_initialSyncing_endsWhenTheConnectionDrops() {
        service.beginInitialSyncIfNeeded()
        XCTAssertTrue(service.isInitialSyncing)

        fakeTransport.simulate(.cancelled)
        XCTAssertFalse(service.isInitialSyncing)
    }

    func test_initialSyncing_fallsBackToFalseAfterTimeout() {
        service.beginInitialSyncIfNeeded()
        XCTAssertEqual(scheduler.scheduledDelays.last, MessagingService.initialSyncTimeoutSeconds)

        XCTAssertTrue(scheduler.fireNext())
        XCTAssertFalse(service.isInitialSyncing)
    }

    func test_resend_afterSendFailure_resetsStatusAndSendsNewWireFrame() throws {
        try service.sendText(to: "them", text: "hello")
        scheduler.fireNext() // 5s ack timeout fires -> .sendFailure
        let failed = try storage.messages.messages(conversationType: .single, target: "them").first!
        XCTAssertEqual(failed.status, .sendFailure)

        try service.resend(localMessageId: failed.localMessageId)

        let resending = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(resending?.status, .sending)

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.signal, .publish)
        XCTAssertEqual(frame.header.subSignal, .ms)
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(wireMessage.localMessageID, failed.localMessageId)
        XCTAssertEqual(try MessageContentCodec.decode(wireMessage.content), .text("hello"))
    }

    func test_resend_ackArrival_updatesStatusAndMessageUid() throws {
        try service.sendText(to: "them", text: "hello")
        scheduler.fireNext()
        let failed = try storage.messages.messages(conversationType: .single, target: "them").first!

        try service.resend(localMessageId: failed.localMessageId)
        let resendFrame = try decodeOnlySentFrame()

        var ackBody: [UInt8] = [0x00]
        let uidBytes = (0..<8).map { UInt8((UInt64(bitPattern: 999) >> (8 * (7 - $0))) & 0xFF) }
        let tsBytes = (0..<8).map { UInt8((UInt64(bitPattern: 1_234) >> (8 * (7 - $0))) & 0xFF) }
        ackBody += uidBytes + tsBytes
        let ackFrameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .ms, messageId: resendFrame.header.messageId, body: Data(ackBody))
        fakeTransport.simulateReceivedData(ackFrameBytes)

        let updated = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(updated?.status, .sent)
        XCTAssertEqual(updated?.messageUid, 999)
    }

    func test_resend_unknownLocalMessageId_isANoOp() throws {
        let countBefore = fakeTransport.sentFrames.count

        try service.resend(localMessageId: 99999)

        XCTAssertEqual(fakeTransport.sentFrames.count, countBefore)
    }

    func test_resend_onMessageNotInSendFailureState_isANoOp() throws {
        try service.sendText(to: "them", text: "hello") // status is .sending, not .sendFailure
        let pending = try storage.messages.messages(conversationType: .single, target: "them").first!
        let countBefore = fakeTransport.sentFrames.count

        try service.resend(localMessageId: pending.localMessageId)

        XCTAssertEqual(fakeTransport.sentFrames.count, countBefore)
        XCTAssertEqual(try storage.messages.messages(conversationType: .single, target: "them").first?.status, .sending)
    }

    func test_sendText_withMention_encodesMentionedTypeAndTargetsOnTheWireMessage() throws {
        try service.sendText(to: "g1", conversationType: .group, text: "hi @u2", mentionedType: 1, mentionedTargets: ["u2"])

        let frame = try decodeOnlySentFrame()
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(wireMessage.content.mentionedType, 1)
        XCTAssertEqual(wireMessage.content.mentionedTarget, ["u2"])
    }

    func test_sendText_withMention_alsoPersistsMentionFieldsLocally() throws {
        try service.sendText(to: "g1", conversationType: .group, text: "hi @u2", mentionedType: 1, mentionedTargets: ["u2"])

        let stored = try storage.messages.messages(conversationType: .group, target: "g1").first
        XCTAssertEqual(stored?.mentionedType, 1)
        XCTAssertEqual(stored?.mentionedTargets, ["u2"])
    }

    func test_onGroupNotificationMessage_forwardsToTheInternalReceiveMessageHandler() throws {
        var capturedGroupId: String?
        service.onGroupNotificationMessage = { capturedGroupId = $0 }

        var wireMessage = Im_Message()
        wireMessage.messageID = 500
        wireMessage.fromUser = "them"
        wireMessage.conversation.type = 1
        wireMessage.conversation.target = "g1"
        wireMessage.conversation.line = 0
        var wireContent = Im_MessageContent()
        wireContent.type = 108 // dismissGroup
        wireContent.data = Data("""
        {"g":"g1","o":"them"}
        """.utf8)
        wireMessage.content = wireContent
        wireMessage.serverTimestamp = 1_000

        var result = Im_PullMessageResult()
        result.message = [wireMessage]
        result.current = 500 // `required` on the wire
        result.head = 500
        let body = Data([0x00]) + (try result.serializedData())
        let frameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        XCTAssertEqual(capturedGroupId, "g1")
    }

    func test_onIncomingMessageAlert_forwardsToTheInternalReceiveMessageHandler() throws {
        var captured: (isMuted: Bool, isActiveConversation: Bool, isGroupNotification: Bool)?
        service.onIncomingMessageAlert = { isMuted, isActiveConversation, isGroupNotification in
            captured = (isMuted, isActiveConversation, isGroupNotification)
        }

        var wireMessage = Im_Message()
        wireMessage.messageID = 960
        wireMessage.fromUser = "them"
        wireMessage.conversation.type = 0
        wireMessage.conversation.target = "them"
        wireMessage.conversation.line = 0
        wireMessage.content.type = 1
        wireMessage.content.searchableContent = "hi"
        wireMessage.serverTimestamp = 1_000

        var result = Im_PullMessageResult()
        result.message = [wireMessage]
        result.current = 960
        result.head = 960
        let body = Data([0x00]) + (try result.serializedData())
        let frameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        XCTAssertEqual(captured?.isMuted, false)
        XCTAssertEqual(captured?.isActiveConversation, false)
        XCTAssertEqual(captured?.isGroupNotification, false)
    }

    func test_sendCallStart_insertsLocalEchoAndSendsWireFrame() throws {
        let echo = try service.sendCallStart(targetId: "them", callId: "call-1", audioOnly: false)

        XCTAssertEqual(echo.content, .callRecord(callId: "call-1", targetId: "them", audioOnly: false, status: 0, connectTime: 0, endTime: 0))
        XCTAssertNotNil(echo.id)

        let frame = try decodeOnlySentFrame()
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(wireMessage.content.type, 400)
        XCTAssertEqual(try MessageContentCodec.decode(wireMessage.content), .callRecord(callId: "call-1", targetId: "them", audioOnly: false, status: 0, connectTime: 0, endTime: 0))
    }

    func test_sendCallControlMessage_doesNotInsertAnyLocalRow() throws {
        let countBefore = try storage.messages.messages(conversationType: .single, target: "them").count

        try service.sendCallControlMessage(to: "them", wireType: 402, callId: "call-1", dataPayload: nil)

        XCTAssertEqual(try storage.messages.messages(conversationType: .single, target: "them").count, countBefore)
    }

    func test_sendCallControlMessage_sendsCorrectWireFrame() throws {
        try service.sendCallControlMessage(to: "them", wireType: 403, callId: "call-1", dataPayload: Data("""
        {"type":"offer","sdp":"v=0..."}
        """.utf8))

        let frame = try decodeOnlySentFrame()
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(wireMessage.fromUser, "me")
        XCTAssertEqual(wireMessage.conversation.target, "them")
        XCTAssertEqual(wireMessage.content.type, 403)
        // Android SignalMessage.decode 从 payload.content 读 callId。
        XCTAssertEqual(wireMessage.content.content, "call-1")
        XCTAssertTrue(wireMessage.content.data.starts(with: Data("{\"type\":\"offer\"".utf8)))
    }

    func test_onCallStartMessage_forwardsToTheInternalReceiveMessageHandler() throws {
        var captured: StoredMessage?
        service.onCallStartMessage = { captured = $0 }

        var wireMessage = Im_Message()
        wireMessage.messageID = 700
        wireMessage.fromUser = "them"
        wireMessage.conversation.type = 0
        wireMessage.conversation.target = "them"
        wireMessage.conversation.line = 0
        wireMessage.content = MessageContentCodec.encode(.callRecord(callId: "call-3", targetId: "me", audioOnly: false, status: 0, connectTime: 0, endTime: 0))
        wireMessage.serverTimestamp = 1_000
        var result = Im_PullMessageResult()
        result.message = [wireMessage]
        result.current = 700
        result.head = 700
        let body = Data([0x00]) + (try result.serializedData())
        let frameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        XCTAssertEqual(captured?.from, "them")
    }

    func test_onCallSignal_forwardsToTheInternalReceiveMessageHandler() throws {
        var captured: Im_Message?
        service.onCallSignal = { captured = $0 }

        var wireMessage = Im_Message()
        wireMessage.messageID = 701
        wireMessage.fromUser = "them"
        wireMessage.conversation.type = 0
        wireMessage.conversation.target = "them"
        wireMessage.conversation.line = 0
        var wireContent = Im_MessageContent()
        wireContent.type = 402
        wireContent.content = "call-3"
        wireMessage.content = wireContent
        wireMessage.serverTimestamp = 1_000
        var result = Im_PullMessageResult()
        result.message = [wireMessage]
        result.current = 701
        result.head = 701
        let body = Data([0x00]) + (try result.serializedData())
        let frameBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mp, messageId: 1, body: body)

        fakeTransport.simulateReceivedData(frameBytes)

        XCTAssertEqual(captured?.content.type, 402)
    }

    func test_recall_sendsPublishMRWithMessageUid() throws {
        try storage.messages.insert(StoredMessage(
            localMessageId: 99, messageUid: 500,
            conversationType: .single, target: "them", from: "me",
            content: .text("hello"), timestamp: 1_000, status: .sent, direction: .send
        ))
        try storage.conversations.recordIncomingMessage(
            conversationType: .single, target: "them", line: 0,
            messageUid: 500, timestamp: 1_000, incrementUnread: false
        )
        let inserted = try XCTUnwrap(storage.messages.message(localMessageId: 99))

        service.recall(messageUid: 500, storageId: inserted.id!, conversationType: .single, target: "them", line: 0) { _ in }

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.signal, .publish)
        XCTAssertEqual(frame.header.subSignal, .mr)
        let buf = try Im_INT64Buf(serializedBytes: frame.body)
        XCTAssertEqual(buf.id, 500)
    }

    func test_recall_ackSuccess_updatesLocalMessageToRecalled() throws {
        try storage.conversations.recordIncomingMessage(
            conversationType: .single, target: "them", line: 0,
            messageUid: 0, timestamp: 1_000, incrementUnread: false
        )
        let inserted = try storage.messages.insert(StoredMessage(
            localMessageId: 100, messageUid: 501,
            conversationType: .single, target: "them", from: "me",
            content: .text("bye"), timestamp: 1_000, status: .sent, direction: .send
        ))

        var capturedSuccess: Bool?
        service.recall(messageUid: 501, storageId: inserted.id!, conversationType: .single, target: "them", line: 0) { capturedSuccess = $0 }

        let sentFrame = try decodeOnlySentFrame()
        let ackBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mr, messageId: sentFrame.header.messageId, body: Data([0x00]))
        fakeTransport.simulateReceivedData(ackBytes)

        XCTAssertEqual(capturedSuccess, true)
        let updated = try storage.messages.message(localMessageId: 100)
        XCTAssertEqual(updated?.content, .recalled(operatorId: "me"))
    }

    func test_recall_ackFailure_doesNotUpdateMessageAndCallsCompletionFalse() throws {
        let inserted = try storage.messages.insert(StoredMessage(
            localMessageId: 101, messageUid: 502,
            conversationType: .single, target: "them", from: "me",
            content: .text("keep me"), timestamp: 1_000, status: .sent, direction: .send
        ))

        var capturedSuccess: Bool?
        service.recall(messageUid: 502, storageId: inserted.id!, conversationType: .single, target: "them", line: 0) { capturedSuccess = $0 }

        let sentFrame = try decodeOnlySentFrame()
        let ackBytes = FrameEncoder.encode(signal: .pubAck, subSignal: .mr, messageId: sentFrame.header.messageId, body: Data([0x06]))
        fakeTransport.simulateReceivedData(ackBytes)

        XCTAssertEqual(capturedSuccess, false)
        let unchanged = try storage.messages.message(localMessageId: 101)
        XCTAssertEqual(unchanged?.content, .text("keep me"))
    }

    func test_sendLocation_insertsLocalEchoAndSendsCorrectWireFrame() throws {
        let thumbnail = Data([0xAB, 0xCD])
        try service.sendLocation(to: "them", lat: 31.23, lng: 121.47, title: "上海", thumbnail: thumbnail)

        let echo = try storage.messages.messages(conversationType: .single, target: "them").first
        XCTAssertEqual(echo?.content, .location(lat: 31.23, lng: 121.47, title: "上海", thumbnail: thumbnail))
        XCTAssertEqual(echo?.status, .sending)

        let frame = try decodeOnlySentFrame()
        let wireMessage = try Im_Message(serializedBytes: frame.body)
        XCTAssertEqual(try MessageContentCodec.decode(wireMessage.content),
                       .location(lat: 31.23, lng: 121.47, title: "上海", thumbnail: thumbnail))
    }

    // MARK: - SAI 流式状态机

    private func simulateSai(_ json: String) {
        let body = Data(json.utf8)
        fakeTransport.simulateReceivedData(FrameEncoder.encode(signal: .publish, subSignal: .sai, messageId: 0, body: body))
    }

    func test_saiStream_stateMachine_accumulatesTextAndMarksDone() {
        simulateSai(#"{"i":"s1","d":"","f":false,"t":"agent"}"#)
        XCTAssertEqual(service.activeStream, StreamingState(streamId: "s1", target: "agent", accumulatedText: "", done: false))

        simulateSai(#"{"i":"s1","d":"你","f":false,"t":"agent"}"#)
        simulateSai(#"{"i":"s1","d":"好","f":false,"t":"agent"}"#)
        XCTAssertEqual(service.activeStream?.accumulatedText, "你好")
        XCTAssertEqual(service.activeStream?.done, false)

        simulateSai(#"{"i":"s1","d":"","f":true,"t":"agent"}"#)
        XCTAssertEqual(service.activeStream?.accumulatedText, "你好")
        XCTAssertEqual(service.activeStream?.done, true)
    }

    func test_saiStream_mismatchedStreamId_ignoredByStateMachine_butStillForwarded() {
        var forwarded: [String] = []
        service.onSaiToken = { streamId, _, _, _ in forwarded.append(streamId) }

        simulateSai(#"{"i":"s1","d":"","f":false,"t":"agent"}"#)
        simulateSai(#"{"i":"s2","d":"x","f":false,"t":"agent"}"#)

        XCTAssertEqual(service.activeStream, StreamingState(streamId: "s1", target: "agent", accumulatedText: "", done: false))
        XCTAssertEqual(forwarded, ["s1", "s2"])
    }

    func test_saiStream_clearActiveStream_resetsState() {
        simulateSai(#"{"i":"s1","d":"","f":false,"t":"agent"}"#)
        service.clearActiveStream()
        XCTAssertNil(service.activeStream)
    }

    func test_speechToText_sendsPublishAsrWithUid() throws {
        service.speechToText(messageUid: 777) { _ in }

        let frame = try decodeOnlySentFrame()
        XCTAssertEqual(frame.header.signal, .publish)
        XCTAssertEqual(frame.header.subSignal, .asr)
        XCTAssertEqual(try Im_SpeechToTextRequest(serializedBytes: frame.body).messageUid, 777)
    }

    func test_speechToText_ackDeliversText() throws {
        var captured: String??
        service.speechToText(messageUid: 777) { captured = .some($0) }
        let sent = try decodeOnlySentFrame()
        var result = Im_SpeechToTextResult()
        result.text = "hi"
        let ack = FrameEncoder.encode(signal: .pubAck, subSignal: .asr, messageId: sent.header.messageId, body: Data([0x00]) + (try result.serializedData()))

        fakeTransport.simulateReceivedData(ack)

        XCTAssertEqual(captured, .some("hi"))
    }

    func test_speechToText_errorAckDeliversNil() throws {
        var captured: String??
        service.speechToText(messageUid: 777) { captured = .some($0) }
        let sent = try decodeOnlySentFrame()

        fakeTransport.simulateReceivedData(FrameEncoder.encode(signal: .pubAck, subSignal: .asr, messageId: sent.header.messageId, body: Data([0xF8])))

        XCTAssertEqual(captured, .some(nil))
    }

    func test_speechToText_disconnectFailsPending() throws {
        var captured: String??
        service.speechToText(messageUid: 777) { captured = .some($0) }

        imClient.onDisconnected?()

        XCTAssertEqual(captured, .some(nil))
    }
}
