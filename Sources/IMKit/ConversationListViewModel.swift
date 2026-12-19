import Foundation
import Combine
import IMStorage

/// **Threading contract:** like the rest of this codebase, this has no
/// internal locking and must be called from a single consistent queue.
public final class ConversationListViewModel {
    @Published public private(set) var rows: [ConversationRow] = []
    /// 所有非免打扰会话的未读数总和，供「消息」tab 角标使用。
    /// 免打扰会话不计入 —— 与 Android 端及微信一致，静音会话不推高 tab 数字。
    @Published public private(set) var totalUnreadCount: Int = 0
    /// 首次登录拉取首屏期间为 true（由 `SceneDelegate` 从 `AppEnvironment` 转发）。
    /// 列表为空时，界面据此显示骨架屏而不是「暂无会话」。
    @Published public var isInitialSyncing: Bool = false

    private let storage: IMStorage
    private let contactSync: ContactInfoFetching?
    private let groupSync: GroupSyncing?
    private let currentUserId: String
    private let userSettingWriting: UserSettingWriting?
    private var cancellable: AnyCancellable?

    public init(storage: IMStorage, contactSync: ContactInfoFetching?, groupSync: GroupSyncing? = nil, currentUserId: String = "", userSettingWriting: UserSettingWriting? = nil) {
        self.storage = storage
        self.contactSync = contactSync
        self.groupSync = groupSync
        self.currentUserId = currentUserId
        self.userSettingWriting = userSettingWriting

        // A row's displayName/avatarURL is derived from `UserStore`/
        // `GroupStore`, not just `StoredConversation` — and that profile
        // commonly resolves *asynchronously*, well after the conversation
        // itself was first written (a `UPUI`/`gpgi` round trip following
        // this view model's own `fetchUserInfo`/`refreshGroup` call below).
        // Driving off `conversationsPublisher()` alone means that once it
        // fires, nothing ever re-derives the rows again — so a profile that
        // arrives later leaves the row frozen on its uid-fallback
        // placeholder forever. Combining with `usersPublisher()`/
        // `groupsPublisher()` re-runs the same derivation whenever a
        // profile resolves, using the latest known conversations.
        cancellable = storage.conversations.conversationsPublisher()
            .replaceError(with: [])
            .combineLatest(
                storage.users.usersPublisher().replaceError(with: []),
                storage.groups.groupsPublisher().replaceError(with: [])
            )
            .map { conversations, _, _ in conversations }
            .sink { [weak self] conversations in self?.handleConversationsUpdate(conversations) }
    }

    private func handleConversationsUpdate(_ conversations: [StoredConversation]) {
        var unresolvedUids: [String] = []
        var unresolvedGroupIds: [String] = []

        totalUnreadCount = conversations
            .filter { !$0.isMuted }
            .reduce(0) { $0 + $1.unreadCount }

        // If either lookup fails, this silently falls back to "no last
        // message"/"no profile" with no diagnostic trail — accepted for
        // Phase 1 since there's no logging facility yet, same as
        // ReceiveMessageHandler/CredentialsStore/FriendSyncHandler/UserInfoSyncHandler.
        rows = conversations.map { conversation in
            let lastMessage = (try? storage.messages.messages(
                conversationType: conversation.conversationType,
                target: conversation.target,
                line: conversation.line,
                limit: 1
            ))?.first

            if conversation.conversationType == .group {
                return makeGroupRow(conversation: conversation, lastMessage: lastMessage, unresolvedGroupIds: &unresolvedGroupIds)
            }

            let user = try? storage.users.user(uid: conversation.target)
            if user?.displayName == nil && user?.name == nil {
                unresolvedUids.append(conversation.target)
            }
            return ConversationRow(
                conversationType: conversation.conversationType,
                target: conversation.target,
                line: conversation.line,
                displayName: user?.preferredName ?? conversation.target,
                avatarURL: user?.portrait,
                previewText: conversation.draft.map { "[草稿] \($0)" }
                    ?? recalledPreviewText(for: lastMessage)
                    ?? lastMessage.map { mutedPrefix(conversation) + digest(for: $0) } ?? "",
                timestamp: conversation.timestamp,
                unreadCount: conversation.unreadCount,
                hasUnreadMention: conversation.unreadMentionCount > 0,
                isTop: conversation.isTop,
                isMuted: conversation.isMuted,
                lastMessageStatus: lastMessage?.status
            )
        }

        if !unresolvedUids.isEmpty {
            contactSync?.fetchUserInfo(uids: unresolvedUids, forceRefresh: false)
        }
        // No batched "many uids at once" call here, unlike `fetchUserInfo`
        // above — `GroupSyncing.refreshGroup(targetId:)` only ever pulls one
        // group at a time (mirrors every other call site, e.g.
        // `GroupInfoViewModel`), and the conversation list realistically has
        // only a handful of distinct groups, nowhere near the friend-list
        // scale that made batching necessary there.
        for groupId in unresolvedGroupIds {
            groupSync?.refreshGroup(targetId: groupId)
        }
    }

    /// Group rows resolve their name/avatar from `GroupStore`, not
    /// `UserStore` — a group is not a user. The preview text is prefixed
    /// with the last message's sender's display name (per the design
    /// doc's "{sender}: {digest}" format), unlike single chat, which shows
    /// the digest alone.
    private func makeGroupRow(conversation: StoredConversation, lastMessage: StoredMessage?, unresolvedGroupIds: inout [String]) -> ConversationRow {
        let group = try? storage.groups.group(groupId: conversation.target)
        if group == nil {
            unresolvedGroupIds.append(conversation.target)
        }
        let previewText: String
        if let draft = conversation.draft {
            previewText = "[草稿] \(draft)"
        } else if let recalled = recalledPreviewText(for: lastMessage) {
            previewText = recalled
        } else if let lastMessage {
            // 群聊他人消息显示"发送者: 摘要"；自己发的、群提示不加发送者（同微信）
            var text = digest(for: lastMessage)
            if lastMessage.direction == .receive, !Self.isGroupNotification(lastMessage.contentType) {
                let sender = try? storage.users.user(uid: lastMessage.from)
                text = "\(sender?.preferredName ?? lastMessage.from): \(text)"
            }
            previewText = mutedPrefix(conversation) + text
        } else {
            previewText = ""
        }
        return ConversationRow(
            conversationType: .group,
            target: conversation.target,
            line: conversation.line,
            displayName: group?.name ?? conversation.target,
            avatarURL: group?.portrait,
            previewText: previewText,
            timestamp: conversation.timestamp,
            unreadCount: conversation.unreadCount,
            hasUnreadMention: conversation.unreadMentionCount > 0,
            isTop: conversation.isTop,
            isMuted: conversation.isMuted,
            lastMessageStatus: lastMessage?.status
        )
    }

    public func setTop(_ isTop: Bool, for row: ConversationRow) throws {
        try storage.conversations.setTop(isTop, conversationType: row.conversationType, target: row.target, line: row.line)
        userSettingWriting?.updateUserSetting(
            scope: UserSettingKeys.Scope.conversationTop,
            key: UserSettingKeys.conversationKey(conversationType: row.conversationType, line: row.line, target: row.target),
            value: isTop ? "1" : "0")
    }

    public func setMuted(_ isMuted: Bool, for row: ConversationRow) throws {
        try storage.conversations.setMuted(isMuted, conversationType: row.conversationType, target: row.target, line: row.line)
        userSettingWriting?.updateUserSetting(
            scope: UserSettingKeys.Scope.conversationSilent,
            key: UserSettingKeys.conversationKey(conversationType: row.conversationType, line: row.line, target: row.target),
            value: isMuted ? "1" : "0")
    }

    public func clearConversation(_ row: ConversationRow) throws {
        try storage.messages.clearMessages(conversationType: row.conversationType, target: row.target, line: row.line)
        try storage.conversations.resetLastMessage(conversationType: row.conversationType, target: row.target, line: row.line)
        try storage.conversations.clearUnread(conversationType: row.conversationType, target: row.target, line: row.line)
    }

    public func deleteConversation(_ row: ConversationRow) throws {
        try storage.messages.clearMessages(conversationType: row.conversationType, target: row.target, line: row.line)
        try storage.conversations.deleteConversation(conversationType: row.conversationType, target: row.target, line: row.line)
    }

    /// 免打扰且未读多于 1 条时，预览前加"[N条] "（未读数改由头像红点提示）。
    private func mutedPrefix(_ conversation: StoredConversation) -> String {
        conversation.isMuted && conversation.unreadCount > 1 ? "[\(conversation.unreadCount)条] " : ""
    }

    private static func isGroupNotification(_ type: MessageContentType) -> Bool {
        switch type {
        case .createGroup, .addGroupMember, .kickoffGroupMember, .quitGroup, .dismissGroup, .changeGroupName, .changeGroupPortrait:
            return true
        default:
            return false
        }
    }

    /// 会话列表里的最后一条消息摘要：文本显示原文，其余只显示类型（同微信）。
    private func digest(for message: StoredMessage) -> String {
        switch message.contentType {
        case .text: return message.searchableContent ?? ""
        case .voice: return "[语音]"
        case .image: return "[图片]"
        case .location: return "[位置]"
        case .file: return "[文件]"
        case .video: return "[视频]"
        case .callStart: return "[网络电话]"
        case .recalled: return recalledPreviewText(for: message) ?? ""
        case .createGroup, .addGroupMember, .kickoffGroupMember, .quitGroup, .dismissGroup, .changeGroupName, .changeGroupPortrait:
            return groupNotificationText(message)
        }
    }

    private func displayName(_ uid: String) -> String {
        if uid == currentUserId { return "您" }
        return (try? storage.users.user(uid: uid))?.preferredName ?? uid
    }

    /// 与聊天页系统提示同样的措辞（ConversationViewModel.renderSystemTipText）。
    private func groupNotificationText(_ message: StoredMessage) -> String {
        let operatorName = displayName(message.groupNotificationOperator ?? message.from)
        let names = message.groupNotificationMembers.map(displayName).joined(separator: "、")
        switch message.contentType {
        case .createGroup: return "\(operatorName)创建了群组"
        case .addGroupMember: return "\(operatorName)邀请\(names)加入了群组"
        case .kickoffGroupMember: return "\(operatorName)将\(names)移出了群组"
        case .quitGroup: return "\(operatorName)退出了群组"
        case .dismissGroup: return "\(operatorName)解散了群组"
        case .changeGroupName: return "\(operatorName)修改群名为「\(message.groupNotificationValue ?? "")」"
        case .changeGroupPortrait: return "\(operatorName)修改了群头像"
        default: return message.searchableContent ?? ""
        }
    }

    /// Returns a recall notice string if `lastMessage` is a recalled message,
    /// `nil` otherwise. Caller falls through to normal preview text on `nil`.
    /// Uses "您" for the current user (matching Android's convention) and the
    /// operator's resolved display name for anyone else.
    private func recalledPreviewText(for lastMessage: StoredMessage?) -> String? {
        guard let msg = lastMessage, msg.contentType == .recalled else { return nil }
        let operatorId = msg.textContent ?? ""
        if operatorId == currentUserId { return "您撤回了一条消息" }
        let user = try? storage.users.user(uid: operatorId)
        let name = user?.preferredName ?? operatorId
        return "\(name)撤回了一条消息"
    }
}
