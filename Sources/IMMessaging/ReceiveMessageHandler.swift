import Foundation
import IMClient
import IMTransport
import IMProto
import IMStorage
import GRDB

/// Parses a `PUB_ACK`/`MP` pulled-message batch, persists new messages,
/// updates the affected conversations, and advances the local sync state.
///
/// **Wire format:** like every `PUB_ACK` response, the body is 1 byte error
/// code followed by the `Im_PullMessageResult` protobuf.
///
/// **Threading contract:** like the rest of this codebase, this has no
/// internal locking and must be called from a single consistent queue.
public final class ReceiveMessageHandler: MessageHandler {
    /// 同一批 pulled message 里,通话相关事件(400 落库 / 401-406 透传)必须
    /// 按 wire 到达的原始顺序派发,而不是先发完所有 CallStart 再发完所有
    /// Signal —— 否则同批 `[Bye(call-1), CallStart(call-2)]` 会被错误地
    /// 颠倒成"先收到 CallStart(call-2)",这时本机可能仍以为在跟 call-1
    /// 通话(Bye 还没处理),对新来的 call-2 误判忙线并回发 Bye,把对方刚
    /// 发起的重拨挂断。
    private enum CallEvent {
        case callStart(StoredMessage)
        case signal(Im_Message)
    }

    private let storage: IMStorage
    private let myUserId: () -> String
    /// 已转发过的 401-406 信令 messageUid(去重用,见 persist 内注释)。
    /// FIFO 上限 256 —— 一通视频通话全部信令实测 ~30 条,绰绰有余。
    private var seenCallSignalUids: Set<Int64> = []
    private var seenCallSignalUidOrder: [Int64] = []
    private static let seenCallSignalCapacity = 256

    /// Fired after persisting any message whose decoded content is
    /// `.groupNotification`, with the conversation `target` (the group id)
    /// — the app wires this to `GroupSyncService.refreshGroup(targetId:)`
    /// so a group neither tracked locally nor yet refreshed gets its
    /// metadata/member list populated the first time any notification for
    /// it arrives. Not fired for ordinary text/image messages.
    public var onGroupNotificationMessage: ((String) -> Void)?

    /// Fired after persisting a *received* (never my own echoed-back) 400
    /// CallStart message — `IMCall.CallManager` wires this to learn about
    /// an incoming call. Carries the full `StoredMessage` (not just the
    /// caller's uid) so the caller has the row's `id` on hand for later
    /// `MessageStore.updateContent` calls without a second lookup.
    public var onCallStartMessage: ((StoredMessage) -> Void)?

    /// Fired for every 401/402/403/404/405/406 (Answer/Bye/Signal/Modify/
    /// AnswerT/CallTaken) message — these are intentionally **never persisted** (see this type's
    /// `persist(_:)` doc comment below), so this is the only way `IMCall`
    /// ever sees them. Carries the raw wire `Im_Message` rather than a
    /// decoded type, because decoding these 4 signal shapes is `IMCall`'s
    /// job (`CallSignalCodec`) — `IMMessaging` only needs to know "this is
    /// call signaling, don't persist it."
    public var onCallSignal: ((Im_Message) -> Void)?

    /// Fired after persisting any *received*, non-suppressed message that
    /// should produce a local vibrate/sound alert. Never fired for
    /// `.recalled` content (a recall is a system event, not a new message),
    /// own echoed-back sends, or messages absorbed into an initial-sync/
    /// catch-up pull (`suppressUnreadIncrement == true`). `isMuted`/
    /// `isActiveConversation` are the exact same signals `recordIncomingMessage`
    /// uses to decide the unread badge; `isGroupNotification` tells the
    /// consumer (`App.MessageAlertPlayer`) to cap the alert at vibrate-only
    /// even when the other two signals would otherwise call for a full
    /// vibrate+sound alert.
    public var onIncomingMessageAlert: ((_ isMuted: Bool, _ isActiveConversation: Bool, _ isGroupNotification: Bool) -> Void)?

    /// 新收到的他人语音（不含首次登录全量拉取），写库事务结束后按条派发。
    public var onIncomingVoiceMessage: ((_ messageUid: Int64, _ serverTimestamp: Int64) -> Void)?

    /// Set to `true` before an initial-sync pull (localHead == 0) so that
    /// historical messages don't generate unread badges on first login.
    /// Automatically reset to `false` after the first batch is processed.
    public var suppressUnreadIncrement = false

    /// 每处理完一个 MP 应答（含解析失败、错误码非 0）后触发，`MessagingService`
    /// 据此结束「首次同步中」状态。
    public var onBatchProcessed: (() -> Void)?

    /// 用户正停留在哪个会话详情页(离开时置回 nil)。命中的会话收到新消息
    /// 不递增未读数/@提醒数 —— 用户正在看,不算未读;否则退回会话列表时
    /// 该会话和「消息」tab 角标会对刚看过的消息重复计数。
    public var activeConversation: (conversationType: ConversationType, target: String, line: Int)?

    public init(storage: IMStorage, myUserId: @escaping () -> String) {
        self.storage = storage
        self.myUserId = myUserId
    }

    public func canHandle(signal: Signal, subSignal: SubSignal) -> Bool {
        signal == .pubAck && subSignal == .mp
    }

    public func handle(frame: Frame) {
        // 所有出口都要通知，否则首次拉取失败时会话列表会一直停在骨架屏
        defer { onBatchProcessed?() }
        guard let errorCode = frame.body.first, errorCode == 0 else { return }
        guard let result = try? Im_PullMessageResult(serializedBytes: frame.body.dropFirst()) else { return }
        print("[DEBUG-FP][\({ let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f.string(from: Date()) }())] ReceiveMessageHandler: mp frame parsed, messages=\(result.message.count) head=\(result.head)")
        // One write transaction for the whole pulled batch, not one per
        // message — a first-login (or long-offline) pull can return
        // hundreds of messages in a single MP response, and per-message
        // transactions would re-trigger conversationsPublisher once per
        // message, each causing a full conversation-list re-sort downstream
        // in ConversationListViewModel (visible as UI lag right after
        // login), plus a redundant UPUI re-fetch for any uid still
        // unresolved at that snapshot.
        let shouldSuppressUnread = suppressUnreadIncrement
        suppressUnreadIncrement = false
        var groupNotificationTargets: Set<String> = []
        var callEvents: [CallEvent] = []
        var alertCandidates: [(isMuted: Bool, isActiveConversation: Bool, isGroupNotification: Bool)] = []
        var incomingVoices: [(uid: Int64, timestamp: Int64)] = []
        let t0 = ProcessInfo.processInfo.systemUptime
        try? storage.write { db in
            for wireMessage in result.message {
                persist(wireMessage, db: db, suppressUnread: shouldSuppressUnread, groupNotificationTargets: &groupNotificationTargets, callEvents: &callEvents, alertCandidates: &alertCandidates, incomingVoices: &incomingVoices)
            }
            // 服务端截断的会话：与消息、syncHead 同一事务记录断层，否则 head
            // 推进后被截掉的那段消息再也不会出现在增量同步里
            for gap in result.gap {
                guard let conversationType = ConversationType(rawValue: Int(gap.conversation.type)) else { continue }
                try? storage.gaps.record(
                    conversationType: conversationType,
                    target: gap.conversation.target,
                    line: Int(gap.conversation.line),
                    beforeUid: gap.beforeUid,
                    db: db
                )
            }
            advanceSyncHead(to: result.head, db: db)
        }
        print("[DEBUG-FP][\({ let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f.string(from: Date()) }())] ReceiveMessageHandler: write done, elapsed=\(String(format:"%.3f",ProcessInfo.processInfo.systemUptime-t0))s")
        // Fired only once the write transaction above has released the
        // GRDB serial queue: both callbacks can themselves trigger further
        // synchronous database access (`GroupSyncService.refreshGroup` reads,
        // `CallManager`'s call-bubble updates write) — GRDB's queue isn't
        // reentrant, so calling these from inside `storage.write` crashes
        // (`GRDBPrecondition` fatal error) the first time either fires
        // during a batch, e.g. a group-notification message in the
        // historical pull right after logging into a different account.
        for target in groupNotificationTargets {
            onGroupNotificationMessage?(target)
        }
        for candidate in alertCandidates {
            onIncomingMessageAlert?(candidate.isMuted, candidate.isActiveConversation, candidate.isGroupNotification)
        }
        for voice in incomingVoices {
            onIncomingVoiceMessage?(voice.uid, voice.timestamp)
        }
        // 单循环按原始 wire 顺序派发 —— 见 CallEvent 的注释,不能拆成两个
        // "先 callStart 全部、再 signal 全部"的循环。
        for event in callEvents {
            switch event {
            case .callStart(let message):
                onCallStartMessage?(message)
            case .signal(let wireMessage):
                onCallSignal?(wireMessage)
            }
        }
    }

    /// Wire types 401-406 (Answer/Bye/Signal/Modify/AnswerT/CallTaken) are
    /// intentionally never persisted to `storage.messages` — on Android
    /// these are `PersistFlag.No_Persist`/`.Transparent`, and at the volume
    /// ICE candidates/SDP exchanges happen during call setup, writing each
    /// one as a chat message row would spam the conversation's last-message
    /// preview. They're appended to `callEvents` (as `.signal`) instead and
    /// returned from early, before this method's normal persist-and-update-
    /// conversation flow runs. Type 400 (CallStart) is the one call-related
    /// type that *does* persist — it's the call-record bubble — so it falls
    /// through to the same path as every other message type below, and its
    /// resulting `StoredMessage` is appended to `callEvents` as `.callStart`.
    /// Both are appended to the **same** array, in wire order, so a mixed
    /// batch replays in the order it arrived (see `CallEvent`'s doc comment).
    private func persist(_ wireMessage: Im_Message, db: Database, suppressUnread: Bool, groupNotificationTargets: inout Set<String>, callEvents: inout [CallEvent], alertCandidates: inout [(isMuted: Bool, isActiveConversation: Bool, isGroupNotification: Bool)], incomingVoices: inout [(uid: Int64, timestamp: Int64)]) {
        guard wireMessage.messageID != 0 else { return }
        if (try? storage.messages.message(uid: wireMessage.messageID, db: db)) != nil {
            return // already have it via server uid — pull windows can overlap
        }

        if [401, 402, 403, 404, 405, 406].contains(wireMessage.content.type) {
            // pull 窗口重叠会把同一条信令重复投递:持久化消息靠上面的 DB
            // messageUid 查询挡掉了,信令不落库,必须在这里用内存集合去重。
            // 重复的 offer 会让 Plan B 对端(Android)误判重协商并发出第二个
            // answer,重复的 answer 会让本端 setRemoteDescription 报
            // "wrong state: stable" —— 视频通话建立期直接被打死。
            guard !seenCallSignalUids.contains(wireMessage.messageID) else { return }
            seenCallSignalUids.insert(wireMessage.messageID)
            seenCallSignalUidOrder.append(wireMessage.messageID)
            if seenCallSignalUidOrder.count > Self.seenCallSignalCapacity {
                seenCallSignalUids.remove(seenCallSignalUidOrder.removeFirst())
            }
            // 不能在这里(写事务内)直接回调 —— CallManager 的信令处理会同步
            // 写库(更新通话气泡),GRDB 串行队列不可重入;与 callStart 事件
            // 相同的"事务后再发"模式。
            callEvents.append(.signal(wireMessage))
            return
        }

        let direction: MessageDirection = wireMessage.fromUser == myUserId() ? .send : .receive

        if direction == .send, wireMessage.localMessageID != 0,
           (try? storage.messages.message(localMessageId: wireMessage.localMessageID, db: db)) != nil {
            try? storage.messages.updateMessageUid(localMessageId: wireMessage.localMessageID, messageUid: wireMessage.messageID, db: db)
            try? storage.messages.updateStatus(localMessageId: wireMessage.localMessageID, status: .sent, db: db)
            return
        }

        guard var content = try? MessageContentCodec.decode(wireMessage.content) else { return }
        // The server's group-notification fallback payload sometimes omits
        // (or, for quitGroup, never reliably carries) the operator uid —
        // `fromUser` is always the true actor regardless, so it's used
        // whenever the decoded payload came back empty.
        if case .groupNotification(let type, let operatorUid, let memberUids, let value) = content, operatorUid.isEmpty {
            content = .groupNotification(type: type, operatorUid: wireMessage.fromUser, memberUids: memberUids, value: value)
        }
        // Recalled messages: Android puts operatorId in payload.content; fall
        // back to fromUser (the original sender, identical to the operator in
        // the self-recall case that covers 99% of recalls) when absent.
        if case .recalled(let operatorId) = content, operatorId.isEmpty {
            content = .recalled(operatorId: wireMessage.fromUser)
        }

        let conversationType = ConversationType(rawValue: Int(wireMessage.conversation.type)) ?? .single
        // For single-chat, the server always sets conversation.target to the
        // *recipient* uid (i.e. the current user when receiving). The correct
        // conversation key is the *other* party — fromUser when receiving,
        // conversation.target when sending. This mirrors Android's
        // convertProtoMessage logic (AbstractProtoService.java lines 739-747).
        // System-notification pushes set fromUser = "SystemNotification" and
        // target = ""; the receiving branch below handles that correctly too.
        let target: String
        if conversationType == .single && direction == .receive {
            target = wireMessage.fromUser
        } else {
            target = wireMessage.conversation.target
        }
        let line = Int(wireMessage.conversation.line)
        let mentionedType = Int(wireMessage.content.mentionedType)
        let mentionedTargets = wireMessage.content.mentionedTarget
        let isMentioned = conversationType == .group && direction == .receive
            && (mentionedType == 2 || (mentionedType == 1 && mentionedTargets.contains(myUserId())))

        // Pulled/catch-up voice is history, not fresh: mark it played so it
        // doesn't show the unplayed red dot (real-time voice stays .unread).
        var incomingStatus: MessageStatus = .unread
        if suppressUnread, direction == .receive, case .voice = content { incomingStatus = .played }

        do {
            // Server-generated messages (group notifications, etc.) have
            // localMessageID == 0 because the client never assigned one.
            // Inserting multiple such messages as direction=.send would violate
            // the partial unique index on (localMessageId) WHERE direction=send.
            // Use the server-assigned messageUID as a unique surrogate in that case.
            let storedLocalMessageId = (direction == .send && wireMessage.localMessageID == 0)
                ? wireMessage.messageID
                : wireMessage.localMessageID
            let inserted = try storage.messages.insert(StoredMessage(
                localMessageId: storedLocalMessageId,
                messageUid: wireMessage.messageID,
                conversationType: conversationType,
                target: target,
                line: line,
                from: wireMessage.fromUser,
                content: content,
                timestamp: wireMessage.serverTimestamp,
                status: direction == .send ? .sent : incomingStatus,
                direction: direction,
                mentionedType: mentionedType,
                mentionedTargets: mentionedTargets,
                quote: MessageContentCodec.decodeQuote(wireMessage.content)
            ), db: db)
            let isActiveConversation = activeConversation.map {
                $0.conversationType == conversationType && $0.target == target && $0.line == line
            } ?? false
            let isMuted = try storage.conversations.recordIncomingMessage(
                conversationType: conversationType,
                target: target,
                line: line,
                messageUid: wireMessage.messageID,
                timestamp: wireMessage.serverTimestamp,
                incrementUnread: direction == .receive && !suppressUnread && !isActiveConversation,
                incrementMention: isMentioned && !suppressUnread && !isActiveConversation,
                db: db
            )
            // 撤回是对已有消息的修正、不是新消息，不触发提醒；其余类型
            // （含 `.groupNotification`、`.callRecord`）按 onIncomingMessageAlert
            // 的决策表交给消费方分档 —— 这里只负责收集信号。
            if direction == .receive, !suppressUnread, !isRecalledContent(content) {
                let isGroupNotification: Bool
                if case .groupNotification = content {
                    isGroupNotification = true
                } else {
                    isGroupNotification = false
                }
                alertCandidates.append((isMuted: isMuted, isActiveConversation: isActiveConversation, isGroupNotification: isGroupNotification))
            }
            if direction == .receive, !suppressUnread, case .voice = content {
                incomingVoices.append((uid: wireMessage.messageID, timestamp: wireMessage.serverTimestamp))
            }
            if case .groupNotification(let notificationType, _, let memberUids, _) = content {
                groupNotificationTargets.insert(target)
                if shouldDeleteLocalGroupConversation(type: notificationType, direction: direction, memberUids: memberUids) {
                    try? storage.messages.clearMessages(conversationType: conversationType, target: target, line: line, db: db)
                    try? storage.conversations.deleteConversation(conversationType: conversationType, target: target, line: line, db: db)
                }
            }
            if case .callRecord = content, direction == .receive {
                callEvents.append(.callStart(inserted))
            }
        } catch {
            // Best-effort: one malformed/unexpected row shouldn't abort the rest of the batch.
        }
    }

    private func isRecalledContent(_ content: MessageContent) -> Bool {
        if case .recalled = content { return true }
        return false
    }

    /// 群通知消息落库后是否要连带清掉本地会话——规则对齐 Android
    /// `ConversationListViewModel.onReceiveMessage` 里对 `DismissGroupNotificationContent`
    /// 和 `fromSelf` 的 `QuitGroupNotificationContent` 的处理（`fromSelf` 即
    /// `消息发送者 == 当前用户`，对应这里的 `direction == .send`）。
    /// `kickoffGroupMember` 命中自己是 Android 没做的行为，是本次专门为
    /// iOS 加的——群解散/自己退群/自己被踢，会话都失去意义,不该继续留在列表里。
    private func shouldDeleteLocalGroupConversation(type: MessageContentType, direction: MessageDirection, memberUids: [String]) -> Bool {
        switch type {
        case .dismissGroup:
            return true
        case .quitGroup:
            return direction == .send
        case .kickoffGroupMember:
            return memberUids.contains(myUserId())
        default:
            return false
        }
    }

    private func advanceSyncHead(to head: Int64, db: Database) {
        guard let current = try? storage.syncState.get(db: db), head > current.msgHead else { return }
        try? storage.syncState.set(StoredSyncState(
            msgHead: head,
            friendHead: current.friendHead,
            friendRequestHead: current.friendRequestHead,
            settingHead: current.settingHead
        ), db: db)
    }
}
