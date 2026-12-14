// Sources/IMContacts/FriendAliasHandler.swift
import IMClient
import IMTransport

/// 设置好友别名（`PUBLISH`/`.fals`）的应答：body 只有 1 字节错误码，
/// 与 `.mmi` 相同，所以复用 `ProfileUpdateTracker` 做请求 / 应答关联。
/// 对齐 Android `SetFriendAliasHandler`。
///
/// **Threading contract:** like the rest of this codebase, this has no
/// internal locking and must be called from a single consistent queue.
public final class FriendAliasHandler: MessageHandler {
    private let tracker: ProfileUpdateTracker

    public init(tracker: ProfileUpdateTracker) {
        self.tracker = tracker
    }

    public func canHandle(signal: Signal, subSignal: SubSignal) -> Bool {
        signal == .pubAck && subSignal == .fals
    }

    public func handle(frame: Frame) {
        guard let errorCode = frame.body.first else { return }
        if errorCode == 0 {
            tracker.resolve(wireMessageId: frame.header.messageId, result: .success(()))
        } else {
            tracker.resolve(wireMessageId: frame.header.messageId, result: .failure(.serverError(errorCode: Int32(errorCode))))
        }
    }
}
