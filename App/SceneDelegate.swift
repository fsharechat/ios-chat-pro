// App/SceneDelegate.swift
import UIKit
import Combine
import AppCore
import IMStorage
import IMKit
import IMCall
import IMClient

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var environment: AppEnvironment!
    private lazy var transcriptEngine = TranscriptEngine(
        fetcher: { [weak self] in self?.environment.messagingService },
        persistence: UserDefaultsTranscriptPersistence(),
        schedule: { delay, block in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block) }
    )
    private var cancellables = Set<AnyCancellable>()
    private var presentedCallViewController: CallViewController?
    /// environment.callManager 为 nil(未登录)时 no-op,登录成功回调里会再
    /// 调一次;用 cancellables 里已有订阅做幂等门(callManager 重建仅发生在
    /// 重新登录,那时 SceneDelegate 也会重走这里)。
    private var callManagerWired = false
    /// 固定顶栏的加号菜单要复用「消息」tab 上已 wire 好的三个入口动作。
    private weak var conversationListViewController: ConversationListViewController?
    /// 在场的连接服务弹窗。连接状态变化时要同步刷新它的状态 1，
    /// 与顶栏标题同源。
    private weak var aboutController: AboutViewController?
    private weak var presentedServerInfoViewController: ServerInfoViewController?
    private let themePreferenceStore = ThemePreferenceStore()
    private let ringtonePlayer = CallRingtonePlayer()
    private let messageAlertPlayer = MessageAlertPlayer()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let storage: IMStorage
        do {
            storage = try IMStorage.open(atPath: AppEnvironment.defaultDatabasePath())
        } catch {
            // Phase 1 has no DB-corruption-recovery UX yet — fail loudly
            // rather than silently falling back to an in-memory store,
            // which would silently lose the user's message history with no
            // indication anything went wrong.
            fatalError("Failed to open local database: \(error)")
        }
        environment = AppEnvironment(storage: storage)
        environment.onIncomingMessageAlert = { [weak self] isMuted, isActiveConversation, isGroupNotification in
            self?.messageAlertPlayer.handle(isMuted: isMuted, isActiveConversation: isActiveConversation, isGroupNotification: isGroupNotification)
        }
        environment.onIncomingVoiceMessage = { [weak self] uid, serverTimestamp, delta in
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            guard VoiceTranscriptRules.isRealtime(serverTimestamp: serverTimestamp, serverDelta: delta, now: now) else { return }
            self?.transcriptEngine.enqueueAuto(uid)
        }

        Theme.applyGlobalBarAppearance()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = rootViewController()
        window.overrideUserInterfaceStyle = themePreferenceStore.mode.userInterfaceStyle
        // 系统按钮、选中光标等默认 tint 统一为 Ember 金色，不再出现系统蓝。
        window.tintColor = Theme.accent
        wireCallManagerIfReady()
        window.makeKeyAndVisible()
        self.window = window
    }

    /// iOS 后台冻结期间 TCP 几乎必死且不会有失败回调，回前台主动校验：
    /// 未连接立即重连（重置退避计数），已连接发心跳探活。
    func sceneWillEnterForeground(_ scene: UIScene) {
        environment?.ensureConnected()
    }

    /// 放在 didBecomeActive 而不是 willEnterForeground：解锁、从多任务切回
    /// 这些系统手势在 App 变为 active 前都可能还压着触摸。
    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? MainTabBarController)?.resetTouchStateAfterBackground()
    }

    private func rootViewController() -> UIViewController {
        environment.connectIfPossible() ? makeMainTabBarController() : makeLoginViewController()
    }

    /// Three tabs: conversations (default landing tab), contacts, and
    /// "我的" (Phase 4). All three are independent `UINavigationController`s.
    private func makeMainTabBarController() -> UIViewController {
        let tabBarController = MainTabBarController()

        let conversationListViewModel = ConversationListViewModel(storage: environment.storage, contactSync: environment.contactSyncService, groupSync: environment.groupSyncService, currentUserId: environment.imClient?.userId ?? "", userSettingWriting: environment.userSettingSyncService)
        let conversationListNav = makeConversationListNavigationController(viewModel: conversationListViewModel)
        conversationListNav.tabBarItem = UITabBarItem(title: "消息", image: UIImage(systemName: "message"), selectedImage: UIImage(systemName: "message.fill"))
        conversationListNav.tabBarItem.tag = 0
        conversationListViewModel.isInitialSyncing = environment.isInitialSyncing
        conversationListViewModel.$totalUnreadCount
            .sink { [weak tabBarController] count in
                tabBarController?.setBadge(count > 0 ? (count > 99 ? "99+" : "\(count)") : nil, forTabAt: 0)
            }
            .store(in: &cancellables)

        let contactListViewModel = ContactListViewModel(storage: environment.storage, contactSync: environment.contactSyncService)
        let contactListNav = makeContactListNavigationController(viewModel: contactListViewModel)
        contactListNav.tabBarItem = UITabBarItem(title: "联系人", image: UIImage(systemName: "person.2"), selectedImage: UIImage(systemName: "person.2.fill"))
        contactListNav.tabBarItem.tag = 1
        contactListViewModel.$unreadFriendRequestCount
            .sink { [weak tabBarController] count in
                tabBarController?.setBadge(count > 0 ? "\(count)" : nil, forTabAt: 1)
            }
            .store(in: &cancellables)

        let myProfileViewModel = MyProfileViewModel(
            myUid: environment.imClient?.userId ?? "",
            storage: environment.storage,
            profileUpdating: environment.contactSyncService,
            contactSync: environment.contactSyncService
        )
        let meNav = makeMeNavigationController(viewModel: myProfileViewModel)
        meNav.tabBarItem = UITabBarItem(title: "我的", image: UIImage(systemName: "person.crop.circle"), selectedImage: UIImage(systemName: "person.crop.circle.fill"))
        meNav.tabBarItem.tag = 2

        tabBarController.viewControllers = [conversationListNav, contactListNav, meNav]

        // 加号菜单挂在共用顶栏上，动作仍复用「消息」tab 已 wire 好的闭包。
        tabBarController.onPlusTapped = { [weak tabBarController, weak self] in
            guard let tabBarController, let listViewController = self?.conversationListViewController else { return }
            listViewController.showPlusMenu(in: tabBarController.view, anchorRect: tabBarController.headerPlusButtonFrame)
        }

        // 点顶栏标题弹出连接服务弹窗。依赖全部按值/闭包传入，弹窗不认识
        // AppEnvironment。
        let serverNodes = environment.config.serverNodes
        tabBarController.onTitleTapped = { [weak self, weak tabBarController] in
            guard let self, let tabBarController else { return }
            let serverInfoViewController = ServerInfoViewController(
                nodes: serverNodes,
                port: self.environment.config.imPort,
                pinnedHost: { [weak self] in self?.environment.serverNodeStore.pinnedHost(nodes: serverNodes) },
                connectedHost: { [weak self] in self?.environment.connectedHost },
                connectionStatus: { [weak self] in self?.environment.connectionStatus ?? .disconnected },
                onSwitch: { [weak self] host in self?.environment.switchServerNode(pinnedHost: host) }
            )
            self.presentedServerInfoViewController = serverInfoViewController
            tabBarController.present(serverInfoViewController, animated: true)
        }

        // 对齐 Android：连接状态体现在共用顶栏的标题上（tab bar 文字不变）。
        // 根页面的导航栏已隐藏，原先挂在「消息」页 navigationItem 上的状态
        // 提示改由顶栏承接。
        let applyConnectionStatus: (IMConnectionStatus) -> Void = { [weak self, weak tabBarController] status in
            switch status {
            case .connected:
                // 与 Android 一致：首次登录拉取首屏期间提示正在加载
                let syncing = self?.environment.isInitialSyncing ?? false
                tabBarController?.headerTitle = syncing ? "飞享IM(正在加载中...)" : "飞享IM"
            case .connecting: tabBarController?.headerTitle = "飞享IM(正在连接...)"
            case .disconnected: tabBarController?.headerTitle = "飞享IM(连接断开)"
            }
            self?.presentedServerInfoViewController?.refreshStatus(status)
            self?.aboutController?.refreshConnection()
        }
        environment.onConnectionStatusChange = applyConnectionStatus
        environment.onInitialSyncingChange = { [weak self, weak conversationListViewModel] syncing in
            conversationListViewModel?.isInitialSyncing = syncing
            guard let self else { return }
            applyConnectionStatus(self.environment.connectionStatus)
        }
        applyConnectionStatus(environment.connectionStatus)

        return tabBarController
    }

    /// Builds the「我的」tab's nav stack and wires its 2 push destinations
    /// (`MyProfileViewController` from the profile card, `SettingsViewController`
    /// from the settings row) plus `SettingsViewController`'s own 3
    /// destinations — same "closure wired from SceneDelegate" pattern as
    /// `makeContactListNavigationController`/`wireGroupInfoNavigation`.
    private func makeMeNavigationController(viewModel: MyProfileViewModel) -> UINavigationController {
        let meViewController = MeViewController(viewModel: viewModel)
        meViewController.onProfileCardTapped = { [weak self, weak meViewController] in
            guard let self, let imageUploading = self.environment.mediaUploadService else { return }
            let profileViewController = MyProfileViewController(viewModel: viewModel, imageUploading: imageUploading)
            meViewController?.navigationController?.pushViewController(profileViewController, animated: true)
        }
        meViewController.onSettingsTapped = { [weak self, weak meViewController] in
            guard let self else { return }
            let settingsViewController = SettingsViewController()
            settingsViewController.onThemeTapped = { [weak self, weak settingsViewController] in
                guard let self else { return }
                let themeViewController = ThemeViewController(store: self.themePreferenceStore)
                themeViewController.onModeChanged = { [weak self] mode in
                    self?.window?.overrideUserInterfaceStyle = mode.userInterfaceStyle
                }
                settingsViewController?.navigationController?.pushViewController(themeViewController, animated: true)
            }
            settingsViewController.onAboutTapped = { [weak self, weak settingsViewController] in
                guard let self else { return }
                let config = self.environment.config
                let about = AboutViewController(config: config,
                    pinnedHost: self.environment.serverNodeStore.pinnedHost(nodes: config.serverNodes),
                    connectedHost: { [weak self] in
                        guard let self, self.environment.connectionStatus == .connected else { return nil }
                        return self.environment.connectedHost
                    })
                self.aboutController = about
                settingsViewController?.navigationController?.pushViewController(about, animated: true)
            }
            settingsViewController.autoTranscribe = (
                get: { [weak self] in self?.transcriptEngine.isAutoTranscribe ?? false },
                set: { [weak self] isOn in self?.transcriptEngine.isAutoTranscribe = isOn }
            )
            settingsViewController.onLogoutConfirmed = { [weak self] in
                self?.performLogout()
            }
            meViewController?.navigationController?.pushViewController(settingsViewController, animated: true)
        }
        return AppNavigationController(rootViewController: meViewController)
    }

    /// Tears down the current session and switches back to the login
    /// screen — the reverse of `makeLoginViewController`'s
    /// `onLoginSucceeded`. Drops every `cancellables` subscription (the
    /// contact-list unread badge, the call-state sink) and resets
    /// `callManagerWired` before switching root: those were bound to view
    /// models / a `CallManager` that `environment.logOut()` is about to
    /// tear down, and `wireCallManagerIfReady()`'s `callManagerWired`
    /// guard must see a clean slate so it actually re-subscribes to the
    /// next login's new `CallManager`.
    private func performLogout() {
        cancellables.removeAll()
        callManagerWired = false
        environment.logOut()
        window?.rootViewController = makeLoginViewController()
    }

    /// 与 `makeContactListNavigationController` 相同的模式：`viewModel` 由
    /// `makeMainTabBarController()` 创建并传入，便于其在 `tabBarItem` 赋值后
    /// 订阅 `$totalUnreadCount` 驱动「消息」tab 角标。
    private func makeConversationListNavigationController(viewModel: ConversationListViewModel) -> UIViewController {
        let listViewController = ConversationListViewController(viewModel: viewModel)
        conversationListViewController = listViewController
        listViewController.onConversationSelected = { [weak self, weak listViewController] row in
            guard let self else { return }
            let conversationViewModel = ConversationViewModel(
                storage: self.environment.storage,
                messageSending: self.environment.messagingService,
                imageUploading: self.environment.mediaUploadService,
                contactSync: self.environment.contactSyncService,
                voiceUploading: self.environment.mediaUploadService,
                fileUploading: self.environment.mediaUploadService,
                videoUploading: self.environment.mediaUploadService,
                remoteHistory: self.environment.messagingService,
                activeTracking: self.environment.messagingService,
                streaming: self.environment.messagingService,
                target: row.target,
                conversationType: row.conversationType,
                line: row.line,
                currentUserId: self.environment.imClient?.userId ?? "",
                transcripts: self.transcriptEngine
            )
            let conversationViewController = ConversationViewController(row: row, viewModel: conversationViewModel)
            self.wireGroupInfoNavigation(on: conversationViewController, groupId: row.target)
            if row.conversationType == .single {
                self.wireContactInfoNavigation(on: conversationViewController, userId: row.target)
            }
            conversationViewController.onCallTapped = { [weak self] audioOnly in
                self?.startCallIfAuthorized(to: row.target, audioOnly: audioOnly)
            }
            conversationViewController.forwardViewModelFactory = { [weak self] in
                guard let self else { return ConversationListViewModel(storage: (try? IMStorage.openInMemory()) ?? (try! IMStorage.openInMemory()), contactSync: nil, currentUserId: "") }
                return ConversationListViewModel(
                    storage: self.environment.storage,
                    contactSync: self.environment.contactSyncService,
                    groupSync: self.environment.groupSyncService,
                    currentUserId: self.environment.imClient?.userId ?? "",
                    userSettingWriting: self.environment.userSettingSyncService
                )
            }
            listViewController?.navigationController?.pushViewController(conversationViewController, animated: true)
        }
        listViewController.onStartChatTapped = { [weak self, weak listViewController] in
            guard let self else { return }
            self.switchToConversationTab()
            let createGroupViewModel = CreateGroupViewModel(
                storage: self.environment.storage,
                groupActing: self.environment.groupSyncService,
                groupSyncing: self.environment.groupSyncService
            )
            let createGroupViewController = CreateGroupViewController(viewModel: createGroupViewModel)
            createGroupViewController.onSinglePicked = { [weak self, weak listViewController] uid in
                self?.openSingleConversation(uid: uid, via: listViewController)
            }
            createGroupViewController.onGroupCreated = { [weak self, weak listViewController] groupId, name in
                guard let self else { return }
                let conversationViewModel = ConversationViewModel(
                    storage: self.environment.storage,
                    messageSending: self.environment.messagingService,
                    imageUploading: self.environment.mediaUploadService,
                    contactSync: self.environment.contactSyncService,
                    voiceUploading: self.environment.mediaUploadService,
                    fileUploading: self.environment.mediaUploadService,
                    videoUploading: self.environment.mediaUploadService,
                    remoteHistory: self.environment.messagingService,
                    activeTracking: self.environment.messagingService,
                    streaming: self.environment.messagingService,
                    target: groupId,
                    conversationType: .group,
                    currentUserId: self.environment.imClient?.userId ?? "",
                    transcripts: self.transcriptEngine
                )
                let conversationRow = ConversationRow(
                    conversationType: .group, target: groupId, line: 0,
                    displayName: name, avatarURL: nil, previewText: "",
                    timestamp: 0, unreadCount: 0, hasUnreadMention: false,
                    isTop: false, isMuted: false, lastMessageStatus: nil
                )
                let conversationViewController = ConversationViewController(row: conversationRow, viewModel: conversationViewModel)
                self.wireGroupInfoNavigation(on: conversationViewController, groupId: groupId)
                conversationViewController.forwardViewModelFactory = { [weak self] in
                    guard let self else { return ConversationListViewModel(storage: (try? IMStorage.openInMemory()) ?? (try! IMStorage.openInMemory()), contactSync: nil, currentUserId: "") }
                    return ConversationListViewModel(
                        storage: self.environment.storage,
                        contactSync: self.environment.contactSyncService,
                        groupSync: self.environment.groupSyncService,
                        currentUserId: self.environment.imClient?.userId ?? "",
                        userSettingWriting: self.environment.userSettingSyncService
                    )
                }
                listViewController?.navigationController?.popToRootViewController(animated: false)
                listViewController?.navigationController?.pushViewController(conversationViewController, animated: true)
            }
            listViewController?.navigationController?.pushViewController(createGroupViewController, animated: true)
        }
        listViewController.onAddFriendTapped = { [weak self, weak listViewController] in
            guard let self else { return }
            self.switchToConversationTab()
            listViewController?.navigationController?.pushViewController(self.makeSearchUserViewController(), animated: true)
        }
        listViewController.onScanTapped = { [weak self, weak listViewController] in
            guard let self else { return }
            self.switchToConversationTab()
            let scanViewController = ScanQRCodeViewController()
            scanViewController.hidesBottomBarWhenPushed = true
            scanViewController.onScanned = { [weak self, weak scanViewController, weak listViewController] raw in
                guard let self, let scanViewController else { return }
                self.dispatchScannedCode(raw, from: scanViewController, via: listViewController)
            }
            listViewController?.navigationController?.pushViewController(scanViewController, animated: true)
        }
        return AppNavigationController(rootViewController: listViewController)
    }

    /// Routes a scanned QR payload the same way Android's
    /// `MainActivity.onScanPcQrCode` does for the code types iOS supports;
    /// anything unrecognized is surfaced as raw text and scanning resumes.
    /// 顶栏加号在三个 tab 上都能点，但「发起聊天/添加朋友/扫一扫」及其后续
    /// 流程（建群后进会话、扫码后打开会话）都挂在「消息」tab 的导航栈上，
    /// 所以先切回该 tab；否则页面会被压进后台那条栈里、看起来像没反应。
    private func switchToConversationTab() {
        (window?.rootViewController as? MainTabBarController)?.selectTabWithoutAnimation(0)
    }

    private func dispatchScannedCode(
        _ raw: String,
        from scanViewController: ScanQRCodeViewController,
        via listViewController: ConversationListViewController?
    ) {
        switch QRCodeContent.parse(raw) {
        case .user(let uid):
            environment.contactSyncService?.fetchUserInfo(uids: [uid], forceRefresh: true)
            let userInfoViewController = UserInfoViewController(
                userId: uid,
                storage: environment.storage,
                isSelf: uid == environment.imClient?.userId
            )
            configureUserInfo(userInfoViewController, uid: uid)
            userInfoViewController.sendFriendRequest = { [weak self] reason, completion in
                self?.environment.contactSyncService?.sendFriendRequest(to: uid, reason: reason, completion: completion)
            }
            if let myUid = environment.imClient?.userId,
               let me = try? environment.storage.users.user(uid: myUid),
               let myName = me.displayName ?? me.name, !myName.isEmpty {
                userInfoViewController.friendRequestDefaultReason = "我是 \(myName)"
            }
            userInfoViewController.onSendMessage = { [weak self, weak listViewController] in
                self?.openSingleConversation(uid: uid, via: listViewController)
            }
            userInfoViewController.onVideoCall = { [weak self] in
                self?.startCallIfAuthorized(to: uid, audioOnly: false)
            }
            scanViewController.navigationController?.pushViewController(userInfoViewController, animated: true)
        case .group(let groupId):
            let groupInfoViewModel = GroupInfoViewModel(
                groupId: groupId,
                groupActing: environment.groupSyncService,
                groupSyncing: environment.groupSyncService,
                storage: environment.storage,
                contactSync: environment.contactSyncService,
                currentUserId: environment.imClient?.userId ?? "",
                userSettingWriting: environment.userSettingSyncService
            )
            let groupInfoViewController = GroupInfoViewController(viewModel: groupInfoViewModel)
            groupInfoViewController.presentsAsPreview = true
            groupInfoViewController.onEnterGroupChat = { [weak self, weak listViewController] groupId, name in
                self?.openGroupConversation(groupId: groupId, name: name, via: listViewController)
            }
            scanViewController.navigationController?.pushViewController(groupInfoViewController, animated: true)
        case nil:
            let alert = AppDialog(title: "扫描结果", message: raw)
            alert.addAction(title: "好", style: .default) { [weak scanViewController] _ in
                scanViewController?.resumeScanning()
            }
            scanViewController.present(alert, animated: true)
        }
    }

    private func openSingleConversation(uid: String, via listViewController: ConversationListViewController?) {
        let user = try? environment.storage.users.user(uid: uid)
        let row = ConversationRow(
            conversationType: .single, target: uid, line: 0,
            displayName: user?.preferredName ?? uid,
            avatarURL: user?.portrait, previewText: "",
            timestamp: 0, unreadCount: 0, hasUnreadMention: false,
            isTop: false, isMuted: false, lastMessageStatus: nil
        )
        listViewController?.navigationController?.popToRootViewController(animated: false)
        listViewController?.onConversationSelected?(row)
    }

    private func openGroupConversation(groupId: String, name: String, via listViewController: ConversationListViewController?) {
        let group = try? environment.storage.groups.group(groupId: groupId)
        let row = ConversationRow(
            conversationType: .group, target: groupId, line: 0,
            displayName: group?.name ?? name, avatarURL: group?.portrait, previewText: "",
            timestamp: 0, unreadCount: 0, hasUnreadMention: false,
            isTop: false, isMuted: false, lastMessageStatus: nil
        )
        listViewController?.navigationController?.popToRootViewController(animated: false)
        listViewController?.onConversationSelected?(row)
    }

    private func makeSearchUserViewController() -> SearchUserViewController {
        let searchUserViewModel = SearchUserViewModel(
            userSearching: environment.contactSyncService,
            friendRequestSending: environment.contactSyncService,
            storage: environment.storage,
            currentUserId: environment.imClient?.userId ?? ""
        )
        return SearchUserViewController(viewModel: searchUserViewModel)
    }

    /// Wires the chat screen's tappable group title (see
    /// `ConversationViewController.onGroupInfoTapped`) to push
    /// `GroupInfoViewController` — shared by both the "open an existing
    /// group" and "just created a group" navigation paths above. A no-op
    /// for single chat (`ConversationViewController` only shows a tappable
    /// title view for `conversationType == .group` in the first place).
    private func wireGroupInfoNavigation(on conversationViewController: ConversationViewController, groupId: String) {
        conversationViewController.onGroupInfoTapped = { [weak self, weak conversationViewController] in
            guard let self else { return }
            let groupInfoViewModel = GroupInfoViewModel(
                groupId: groupId,
                groupActing: self.environment.groupSyncService,
                groupSyncing: self.environment.groupSyncService,
                storage: self.environment.storage,
                contactSync: self.environment.contactSyncService,
                currentUserId: self.environment.imClient?.userId ?? "",
                userSettingWriting: self.environment.userSettingSyncService
            )
            let groupInfoViewController = GroupInfoViewController(viewModel: groupInfoViewModel)

            // 添加成员
            groupInfoViewController.onAddMembersTapped = { [weak self, weak groupInfoViewController] in
                guard let self else { return }
                let addVM = AddGroupMemberViewModel(
                    groupId: groupId,
                    storage: self.environment.storage,
                    groupActing: self.environment.groupSyncService,
                    groupSyncing: self.environment.groupSyncService
                )
                let addVC = AddGroupMemberViewController(viewModel: addVM)
                addVC.onMembersAdded = { [weak addVC] in addVC?.dismiss(animated: true) }
                groupInfoViewController?.present(AppNavigationController(rootViewController: addVC), animated: true)
            }

            // 移除成员：多选当前成员后一次移出，与群信息页共用同一个 view model。
            groupInfoViewController.onRemoveMembersTapped = { [weak groupInfoViewController, weak groupInfoViewModel] in
                guard let groupInfoViewModel else { return }
                let removeVC = RemoveGroupMemberViewController(viewModel: groupInfoViewModel)
                removeVC.onMembersRemoved = { [weak removeVC] in removeVC?.dismiss(animated: true) }
                groupInfoViewController?.present(AppNavigationController(rootViewController: removeVC), animated: true)
            }

            // 查看成员资料
            groupInfoViewController.onMemberTapped = { [weak self, weak groupInfoViewController] uid in
                guard let self else { return }
                let userInfoVC = UserInfoViewController(userId: uid, storage: self.environment.storage)
                self.configureUserInfo(userInfoVC, uid: uid)
                userInfoVC.onSendMessage = { [weak self, weak groupInfoViewController] in
                    guard let self else { return }
                    let conversationViewModel = ConversationViewModel(
                        storage: self.environment.storage,
                        messageSending: self.environment.messagingService,
                        imageUploading: self.environment.mediaUploadService,
                        contactSync: self.environment.contactSyncService,
                        voiceUploading: self.environment.mediaUploadService,
                        fileUploading: self.environment.mediaUploadService,
                        videoUploading: self.environment.mediaUploadService,
                        remoteHistory: self.environment.messagingService,
                        activeTracking: self.environment.messagingService,
                        streaming: self.environment.messagingService,
                        target: uid,
                        conversationType: .single,
                        currentUserId: self.environment.imClient?.userId ?? "",
                        transcripts: self.transcriptEngine
                    )
                    let user = try? self.environment.storage.users.user(uid: uid)
                    let conversationRow = ConversationRow(
                        conversationType: .single,
                        target: uid,
                        line: 0,
                        displayName: user?.preferredName ?? uid,
                        avatarURL: user?.portrait,
                        previewText: "",
                        timestamp: 0,
                        unreadCount: 0,
                        hasUnreadMention: false,
                        isTop: false,
                        isMuted: false,
                        lastMessageStatus: nil
                    )
                    let conversationVC = ConversationViewController(row: conversationRow, viewModel: conversationViewModel)
                    conversationVC.onCallTapped = { [weak self] audioOnly in
                        self?.startCallIfAuthorized(to: uid, audioOnly: audioOnly)
                    }
                    self.wireContactInfoNavigation(on: conversationVC, userId: uid)
                    groupInfoViewController?.navigationController?.pushViewController(conversationVC, animated: true)
                }
                userInfoVC.onVideoCall = { [weak self] in
                    self?.startCallIfAuthorized(to: uid, audioOnly: false)
                }
                groupInfoViewController?.navigationController?.pushViewController(userInfoVC, animated: true)
            }

            // 群二维码
            groupInfoViewController.onQRCodeTapped = { [weak self, weak groupInfoViewController] in
                guard let self else { return }
                let group = try? self.environment.storage.groups.group(groupId: groupId)
                let qrVC = GroupQRCodeViewController(
                    groupId: groupId,
                    groupName: group?.name ?? groupId,
                    portraitURL: group?.portrait
                )
                groupInfoViewController?.navigationController?.pushViewController(qrVC, animated: true)
            }

            // 群公告
            groupInfoViewController.onGroupNoticeTapped = { [weak self, weak groupInfoViewController] in
                guard let self else { return }
                let group = try? self.environment.storage.groups.group(groupId: groupId)
                let canEdit = group?.owner == self.environment.imClient?.userId
                let noticeVC = GroupNoticeViewController(notice: nil, canEdit: canEdit)
                groupInfoViewController?.navigationController?.pushViewController(noticeVC, animated: true)
            }

            // 查找聊天记录
            groupInfoViewController.onSearchMessagesTapped = { [weak groupInfoViewController] in
                let searchVC = SearchMessageViewController(searcher: groupInfoViewModel.searchMessages)
                groupInfoViewController?.navigationController?.pushViewController(searchVC, animated: true)
            }

            conversationViewController?.navigationController?.pushViewController(groupInfoViewController, animated: true)
        }
    }

    private func wireContactInfoNavigation(on conversationVC: ConversationViewController, userId: String) {
        conversationVC.onContactInfoTapped = { [weak self, weak conversationVC] in
            guard let self else { return }
            let vm = SingleConversationInfoViewModel(userId: userId, storage: self.environment.storage, userSettingWriting: self.environment.userSettingSyncService)
            let infoVC = SingleConversationInfoViewController(viewModel: vm)

            infoVC.onAvatarTapped = { [weak self, weak infoVC] in
                guard let self else { return }
                let userInfoVC = UserInfoViewController(userId: userId, storage: self.environment.storage)
                self.configureUserInfo(userInfoVC, uid: userId)
                userInfoVC.onSendMessage = { [weak infoVC] in
                    infoVC?.navigationController?.popViewController(animated: true)
                }
                userInfoVC.onVideoCall = { [weak self] in
                    self?.startCallIfAuthorized(to: userId, audioOnly: false)
                }
                infoVC?.navigationController?.pushViewController(userInfoVC, animated: true)
            }

            infoVC.onSearchMessagesTapped = { [weak infoVC] in
                let searchVC = SearchMessageViewController(searcher: vm.searchMessages)
                infoVC?.navigationController?.pushViewController(searchVC, animated: true)
            }

            conversationVC?.navigationController?.pushViewController(infoVC, animated: true)
        }
    }

    /// 资料页公共配置：
    /// - 打开时强制拉一次最新资料（本地缓存可能是旧的，例如升级前没有存邮箱），
    ///   结果写库后页面通过数据库观察自动刷新；
    /// - 「设置备注」走 `ContactSyncService.setFriendAlias`。
    private func configureUserInfo(_ userInfoViewController: UserInfoViewController, uid: String) {
        environment.contactSyncService?.fetchUserInfo(uids: [uid], forceRefresh: true)
        userInfoViewController.setFriendAlias = { [weak self] alias, completion in
            guard let service = self?.environment.contactSyncService else {
                completion(.failure(NSError(domain: "FriendAlias", code: -1)))
                return
            }
            service.setFriendAlias(uid: uid, alias: alias, completion: completion)
        }
    }

    /// `ConversationViewController` requires a `ConversationRow` purely for
    /// its nav-bar title/avatar — it has no backing `StoredConversation` row
    /// yet the first time you message a brand-new contact (one gets created
    /// automatically by `MessagingService.sendText`'s first send). The
    /// placeholder fields below (`previewText`/`timestamp`/etc.) are never
    /// read by `ConversationViewController`, which only uses `displayName`
    /// for its title.
    ///
    /// Takes `viewModel` as a parameter (rather than constructing it
    /// internally) so `makeMainTabBarController()` can subscribe to
    /// `viewModel.$unreadFriendRequestCount` for the tab bar badge after
    /// this method returns and the real `tabBarItem` has been assigned.
    private func makeContactListNavigationController(viewModel: ContactListViewModel) -> UINavigationController {
        let listViewController = ContactListViewController(viewModel: viewModel)
        listViewController.onContactSelected = { [weak self, weak listViewController] row in
            guard let self else { return }
            let userInfoVC = UserInfoViewController(userId: row.uid, storage: self.environment.storage)
            self.configureUserInfo(userInfoVC, uid: row.uid)
            userInfoVC.onSendMessage = { [weak self, weak listViewController] in
                guard let self else { return }
                let conversationViewModel = ConversationViewModel(
                    storage: self.environment.storage,
                    messageSending: self.environment.messagingService,
                    imageUploading: self.environment.mediaUploadService,
                    contactSync: self.environment.contactSyncService,
                    voiceUploading: self.environment.mediaUploadService,
                    fileUploading: self.environment.mediaUploadService,
                    videoUploading: self.environment.mediaUploadService,
                    remoteHistory: self.environment.messagingService,
                    activeTracking: self.environment.messagingService,
                    streaming: self.environment.messagingService,
                    target: row.uid,
                    conversationType: .single,
                    currentUserId: self.environment.imClient?.userId ?? "",
                    transcripts: self.transcriptEngine
                )
                let conversationRow = ConversationRow(
                    conversationType: .single,
                    target: row.uid,
                    line: 0,
                    displayName: row.displayName,
                    avatarURL: row.avatarURL,
                    previewText: "",
                    timestamp: 0,
                    unreadCount: 0,
                    hasUnreadMention: false,
                    isTop: false,
                    isMuted: false,
                    lastMessageStatus: nil
                )
                let conversationVC = ConversationViewController(row: conversationRow, viewModel: conversationViewModel)
                conversationVC.onCallTapped = { [weak self] audioOnly in
                    self?.startCallIfAuthorized(to: row.uid, audioOnly: audioOnly)
                }
                self.wireContactInfoNavigation(on: conversationVC, userId: row.uid)
                listViewController?.navigationController?.pushViewController(conversationVC, animated: true)
            }
            userInfoVC.onVideoCall = { [weak self] in
                self?.startCallIfAuthorized(to: row.uid, audioOnly: false)
            }
            listViewController?.navigationController?.pushViewController(userInfoVC, animated: true)
        }
        listViewController.onGroupEntryTapped = { [weak self, weak listViewController] in
            guard let self else { return }
            let favGroupVC = FavGroupListViewController(storage: self.environment.storage)
            favGroupVC.onGroupTapped = { [weak self, weak listViewController] groupId in
                guard let self else { return }
                let conversationViewModel = ConversationViewModel(
                    storage: self.environment.storage,
                    messageSending: self.environment.messagingService,
                    imageUploading: self.environment.mediaUploadService,
                    contactSync: self.environment.contactSyncService,
                    voiceUploading: self.environment.mediaUploadService,
                    fileUploading: self.environment.mediaUploadService,
                    videoUploading: self.environment.mediaUploadService,
                    remoteHistory: self.environment.messagingService,
                    activeTracking: self.environment.messagingService,
                    streaming: self.environment.messagingService,
                    target: groupId,
                    conversationType: .group,
                    line: 0,
                    currentUserId: self.environment.imClient?.userId ?? "",
                    transcripts: self.transcriptEngine
                )
                let group = try? self.environment.storage.groups.group(groupId: groupId)
                let conversationRow = ConversationRow(
                    conversationType: .group,
                    target: groupId,
                    line: 0,
                    displayName: group?.name ?? groupId,
                    avatarURL: group?.portrait,
                    previewText: "",
                    timestamp: 0,
                    unreadCount: 0,
                    hasUnreadMention: false,
                    isTop: false,
                    isMuted: false,
                    lastMessageStatus: nil
                )
                let conversationVC = ConversationViewController(row: conversationRow, viewModel: conversationViewModel)
                self.wireGroupInfoNavigation(on: conversationVC, groupId: groupId)
                listViewController?.navigationController?.pushViewController(conversationVC, animated: true)
            }
            listViewController?.navigationController?.pushViewController(favGroupVC, animated: true)
        }
        listViewController.onNewFriendsEntryTapped = { [weak self, weak listViewController] in
            guard let self else { return }
            let newFriendsViewModel = NewFriendsViewModel(
                friendRequestSyncing: self.environment.contactSyncService,
                friendRequestSending: self.environment.contactSyncService,
                storage: self.environment.storage
            )
            let newFriendsViewController = NewFriendsViewController(viewModel: newFriendsViewModel)
            newFriendsViewController.onAddFriendTapped = { [weak self, weak newFriendsViewController] in
                guard let self else { return }
                newFriendsViewController?.navigationController?.pushViewController(self.makeSearchUserViewController(), animated: true)
            }
            listViewController?.navigationController?.pushViewController(newFriendsViewController, animated: true)
        }
        return AppNavigationController(rootViewController: listViewController)
    }

    private func makeLoginViewController() -> UIViewController {
        let viewModel = LoginViewModel(
            apiClient: LoginAPIClient(baseURL: environment.config.apiBaseURL),
            credentialsStore: environment.credentialsStore,
            deviceIdentifierProvider: environment.deviceIdentifierProvider
        )
        viewModel.onLoginSucceeded = { [weak self] _ in
            guard let self else { return }
            self.environment.connectIfPossible()
            self.wireCallManagerIfReady()
            self.window?.rootViewController = self.makeMainTabBarController()
        }
        return LoginViewController(viewModel: viewModel)
    }

    private func wireCallManagerIfReady() {
        guard let callManager = environment.callManager, !callManagerWired else { return }
        callManagerWired = true
        callManager.statePublisher
            .removeDuplicates()
            .sink { [weak self] state in self?.handleCallStateChange(state) }
            .store(in: &cancellables)
    }

    /// 任何非 idle 状态都保证通话页在场(incoming 弹应用内来电页 ——
    /// 国行 iPhone 无系统级来电 UI 可用,这是唯一的来电 UI),回到 idle 收掉。
    ///
    /// **竞态场景(挂断后对方立即重拨):** idle 分支的 `dismiss` 有动画,
    /// 动画播放期间一通新来电可能已经到达 —— `state` 从 idle 变回
    /// `.incoming` 时,`presentCallViewControllerIfNeeded` 里的
    /// `topmostPresentedViewController()` 拿到的还是那个正在消失的旧
    /// `CallViewController`(`isBeingDismissed == true`),对它 `present`
    /// 会被 UIKit 静默丢弃 —— 而 `presentedCallViewController` 若在
    /// dismiss 发起时就同步置 nil,这次新来电的弹窗请求就彻底丢失,
    /// 这通电话永远弹不出来。修法:`presentedCallViewController = nil`
    /// 延后到 dismiss 的 completion 里做,并在 completion 里检查此时
    /// `callManager.state` 是否已经不是 idle,是的话立即补弹一次
    /// (那时旧的 CallViewController 已真正消失,`topmostPresentedViewController`
    /// 能拿到正确的顶层)。
    private func handleCallStateChange(_ state: IMCall.CallState) {
        ringtonePlayer.update(for: state)
        guard environment.callManager != nil else { return }
        if state == .idle {
            presentedCallViewController?.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                self.presentedCallViewController = nil
                if let latestState = self.environment.callManager?.state, latestState != .idle {
                    self.presentCallViewControllerIfNeeded(for: latestState)
                }
            }
            return
        }
        presentCallViewControllerIfNeeded(for: state)
    }

    /// 按当前状态弹出通话页,若已有一个在场(`presentedCallViewController`
    /// 非 nil)则什么都不做 —— 由 `handleCallStateChange` 在 idle→非 idle
    /// 的每次转换点调用一次。
    private func presentCallViewControllerIfNeeded(for state: IMCall.CallState) {
        guard presentedCallViewController == nil,
              let callManager = environment.callManager,
              let webRTCClient = environment.webRTCClient,
              let peerUid = callManager.peerUid else { return }
        let peerUser = try? environment.storage.users.user(uid: peerUid)
        let callViewController = CallViewController(
            callManager: callManager,
            webRTCClient: webRTCClient,
            peerDisplayName: peerUser?.preferredName ?? peerUid,
            peerPortrait: peerUser?.portrait
        )
        presentedCallViewController = callViewController
        // Present from whatever's actually on top, not blindly from the
        // root — a call must be able to interrupt any other modal flow
        // (e.g. `CreateGroupViewController`/`AddGroupMemberViewController`)
        // already presented, or `UIKit` silently drops the presentation and
        // this VC would never appear despite `presentedCallViewController`
        // being set (permanently blocking this guard for the rest of the call).
        guard let presenter = topmostPresentedViewController() else { return }
        if presenter.isBeingDismissed {
            // 顶层视图正处于消失动画中(上面提到的挂断后立即重拨竞态)——
            // 直接对它 present 会被 UIKit 静默丢弃,改从它的
            // presentingViewController(这次 dismiss 完成后仍然在场的那层)
            // 弹出,保证新来电这次一定弹得出来。
            presenter.presentingViewController?.present(callViewController, animated: true)
        } else {
            presenter.present(callViewController, animated: true)
        }
    }

    private func topmostPresentedViewController() -> UIViewController? {
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    /// Gates `CallManager.startCall` on the design spec's permission check
    /// (§5 edge-case table) — denied mic/camera access must redirect to
    /// Settings and must NOT enter the dialing state, so `startCall` is only
    /// reached in the `true` branch below.
    private func startCallIfAuthorized(to peerUid: String, audioOnly: Bool) {
        CallPermissions.ensureAuthorized(audioOnly: audioOnly) { [weak self] authorized in
            guard let self else { return }
            guard authorized else {
                self.presentPermissionDeniedAlert(audioOnly: audioOnly)
                return
            }
            try? self.environment.callManager?.startCall(to: peerUid, audioOnly: audioOnly)
        }
    }

    /// Presented instead of starting the call when `CallPermissions`
    /// reports the mic (or, for video calls, camera) is not authorized —
    /// since the system never re-prompts once denied, the only way forward
    /// is the Settings app.
    private func presentPermissionDeniedAlert(audioOnly: Bool) {
        let message = audioOnly
            ? "需要访问麦克风才能进行语音通话,请前往系统设置开启权限"
            : "需要访问麦克风和摄像头才能进行视频通话,请前往系统设置开启权限"
        let alert = AppDialog(title: "无法发起通话", message: message)
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "前往设置", style: .default) { _ in
            guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(settingsURL)
        }
        topmostPresentedViewController()?.present(alert, animated: true)
    }
}
