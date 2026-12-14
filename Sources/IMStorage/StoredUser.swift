import GRDB

/// Static contact-list cache. Only the fields Phase 1's contact list and
/// message sender display actually need (`name`, `displayName`, `portrait`,
/// `mobile`, `gender`, `updateDt`) — `ProtoUserInfo`'s richer profile fields
/// (`email`, `address`, `company`, `social`, `extra`, `friendAlias`,
/// `groupAlias`) are deliberately omitted (YAGNI); add them later if a
/// future phase's profile screen needs them — purely additive, no migration
/// of existing columns required.
///
/// `isFriend` (Plan F) tracks contact-list membership, populated by
/// `UserStore.replaceFriendList(uids:)` only — never touched by
/// `upsertProfile(...)`, which only ever writes the profile columns. A row
/// can exist with `isFriend == false` (e.g. someone who messaged you but
/// isn't a friend, whose profile got resolved for display purposes) or with
/// every profile field still `nil` (a friend-list UID not yet resolved via
/// `UPUI`) — both are valid, expected states, not bugs.
public struct StoredUser: Codable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "user"

    public var uid: String
    public var name: String?
    public var displayName: String?
    public var portrait: String?
    public var mobile: String?
    public var gender: Int
    public var updateDt: Int64
    public var isFriend: Bool
    /// 好友别名（备注）。只由好友列表同步（`replaceFriendList(entries:)`）
    /// 和设置别名（`setFriendAlias`）写入，资料刷新不会覆盖。
    public var friendAlias: String?
    /// 邮箱。邮箱注册的用户 `mobile` 为空，联系方式在这里。
    public var email: String?

    /// 界面上显示的名字：好友别名 → 昵称 → 账号，与 Android
    /// `ChatManager.getUserDisplayName` 一致。都没有时返回 nil，由调用方回退到 uid。
    /// 资料页显示的联系方式：手机号优先，没有则用邮箱。空字符串视为没有。
    public var contact: String? {
        if let mobile, !mobile.isEmpty { return mobile }
        if let email, !email.isEmpty { return email }
        return nil
    }

    public var preferredName: String? {
        if let alias = friendAlias, !alias.isEmpty { return alias }
        return displayName ?? name
    }

    public init(uid: String, name: String?, displayName: String?, portrait: String?, mobile: String?, gender: Int, updateDt: Int64, isFriend: Bool = false, friendAlias: String? = nil, email: String? = nil) {
        self.uid = uid
        self.name = name
        self.displayName = displayName
        self.portrait = portrait
        self.mobile = mobile
        self.gender = gender
        self.updateDt = updateDt
        self.isFriend = isFriend
        self.friendAlias = friendAlias
        self.email = email
    }
}
