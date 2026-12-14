// App/UserInfoViewController.swift
import UIKit
import Combine
import IMStorage
import IMKit

/// Dual-state profile page, aligned with Android's `UserInfoActivity`:
/// friends get "发消息/视频聊天", strangers (e.g. reached via QR scan) get
/// "添加到通讯录" instead. State follows `StoredUser.isFriend` reactively,
/// so a remote `fetchUserInfo` refresh or an accepted friend request
/// re-renders the page in place.
final class UserInfoViewController: UIViewController {

    var onSendMessage: (() -> Void)?
    var onVideoCall: (() -> Void)?

    /// Set by `SceneDelegate` for stranger-reachable contexts — performs the
    /// actual friend-request send. The add button only shows when non-nil.
    var sendFriendRequest: ((_ reason: String, _ completion: @escaping (Result<Void, Error>) -> Void) -> Void)?

    /// 设置好友备注（别名），由 `SceneDelegate` 接到 `ContactSyncService.setFriendAlias`。
    /// 为 nil 时不显示「设置备注」入口。
    var setFriendAlias: ((_ alias: String, _ completion: @escaping (Result<Void, Error>) -> Void) -> Void)?

    /// Prefilled verification message ("我是 xxx"), aligned with Android.
    var friendRequestDefaultReason = ""

    private let userId: String
    private let storage: IMStorage
    private let isSelf: Bool
    private var cancellables = Set<AnyCancellable>()

    private let scrollView = UIScrollView()
    private let avatarImageView = AvatarImageView(loader: AvatarLoader.shared)
    private let nameLabel = UILabel()
    private let mobileLabel = UILabel()
    /// 设置了备注时显示原昵称
    private let nicknameLabel = UILabel()
    private let aliasRow = UIControl()
    private let aliasValueLabel = UILabel()
    private var aliasRowHeightConstraint: NSLayoutConstraint?
    private var currentAlias: String?
    private let sendMessageButton = UIButton(type: .system)
    private let videoCallButton = UIButton(type: .system)
    private let addFriendButton = UIButton(type: .system)

    init(userId: String, storage: IMStorage, isSelf: Bool = false) {
        self.userId = userId
        self.storage = storage
        self.isSelf = isSelf
        super.init(nibName: nil, bundle: nil)
        title = "用户信息"
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.backgroundPrimary
        layoutViews()
        observeUser()
    }

    private func layoutViews() {
        avatarImageView.layer.cornerRadius = 40
        avatarImageView.clipsToBounds = true
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = Ember.Typography.title.font
        nameLabel.textColor = Theme.textPrimary
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        mobileLabel.font = .rounded(ofSize: 14)
        mobileLabel.textColor = Theme.textSecondary
        mobileLabel.translatesAutoresizingMaskIntoConstraints = false

        nicknameLabel.font = .rounded(ofSize: 14)
        nicknameLabel.textColor = Theme.textSecondary
        nicknameLabel.translatesAutoresizingMaskIntoConstraints = false

        setupAliasRow()

        sendMessageButton.setTitle("发消息", for: .normal)
        sendMessageButton.setTitleColor(Theme.textOnAccent, for: .normal)
        sendMessageButton.backgroundColor = Theme.accent
        sendMessageButton.layer.cornerRadius = 24
        Ember.Shadow.applyAmberGlow(to: sendMessageButton.layer)
        sendMessageButton.titleLabel?.font = Ember.Typography.button.font
        sendMessageButton.translatesAutoresizingMaskIntoConstraints = false
        sendMessageButton.addTarget(self, action: #selector(sendMessageTapped), for: .touchUpInside)

        videoCallButton.setTitle("视频聊天", for: .normal)
        videoCallButton.setTitleColor(Theme.textPrimary, for: .normal)
        videoCallButton.backgroundColor = Theme.surface
        videoCallButton.layer.cornerRadius = 24
        videoCallButton.layer.borderWidth = 1
        videoCallButton.layer.borderColor = Ember.Night.hairline.cgColor
        videoCallButton.titleLabel?.font = Ember.Typography.button.font
        videoCallButton.translatesAutoresizingMaskIntoConstraints = false
        videoCallButton.addTarget(self, action: #selector(videoCallTapped), for: .touchUpInside)

        addFriendButton.setTitle("添加到通讯录", for: .normal)
        addFriendButton.setTitleColor(Theme.textOnAccent, for: .normal)
        addFriendButton.backgroundColor = Theme.accent
        addFriendButton.layer.cornerRadius = 24
        Ember.Shadow.applyAmberGlow(to: addFriendButton.layer)
        addFriendButton.titleLabel?.font = Ember.Typography.button.font
        addFriendButton.translatesAutoresizingMaskIntoConstraints = false
        addFriendButton.addTarget(self, action: #selector(addFriendTapped), for: .touchUpInside)

        let infoStack = UIStackView(arrangedSubviews: [nameLabel, nicknameLabel, mobileLabel])
        infoStack.axis = .vertical
        infoStack.spacing = 4
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        let headerStack = UIStackView(arrangedSubviews: [avatarImageView, infoStack])
        headerStack.axis = .horizontal
        headerStack.spacing = 16
        headerStack.alignment = .center
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        let separator = UIView()
        separator.backgroundColor = .clear
        separator.translatesAutoresizingMaskIntoConstraints = false

        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.addSubview(headerStack)
        scrollView.addSubview(separator)
        scrollView.addSubview(aliasRow)
        scrollView.addSubview(sendMessageButton)
        scrollView.addSubview(videoCallButton)
        scrollView.addSubview(addFriendButton)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            avatarImageView.widthAnchor.constraint(equalToConstant: 80),
            avatarImageView.heightAnchor.constraint(equalToConstant: 80),

            headerStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 24),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            separator.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 24),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            aliasRow.topAnchor.constraint(equalTo: separator.bottomAnchor),
            aliasRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            aliasRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            sendMessageButton.topAnchor.constraint(equalTo: aliasRow.bottomAnchor, constant: 24),
            sendMessageButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            sendMessageButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            sendMessageButton.heightAnchor.constraint(equalToConstant: 48),

            videoCallButton.topAnchor.constraint(equalTo: sendMessageButton.bottomAnchor, constant: 12),
            videoCallButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            videoCallButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            videoCallButton.heightAnchor.constraint(equalToConstant: 48),

            addFriendButton.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 24),
            addFriendButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            addFriendButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            addFriendButton.heightAnchor.constraint(equalToConstant: 48),

            // videoCallButton 恒为最低元素（隐藏也参与布局），用它定出 contentSize 高度
            scrollView.bottomAnchor.constraint(equalTo: videoCallButton.bottomAnchor, constant: 24),
        ])
        aliasRowHeightConstraint = aliasRow.heightAnchor.constraint(equalToConstant: 0)
        aliasRowHeightConstraint?.isActive = true
    }

    /// 「设置备注」行：卡片底，左侧标题，右侧当前备注 + 箭头
    private func setupAliasRow() {
        aliasRow.backgroundColor = Theme.surface
        aliasRow.layer.cornerRadius = 16
        aliasRow.clipsToBounds = true
        aliasRow.translatesAutoresizingMaskIntoConstraints = false
        aliasRow.addTarget(self, action: #selector(aliasRowTapped), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.text = "设置备注"
        titleLabel.font = .rounded(ofSize: 16)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        aliasValueLabel.font = .rounded(ofSize: 15)
        aliasValueLabel.textColor = Theme.textSecondary
        aliasValueLabel.textAlignment = .right
        aliasValueLabel.lineBreakMode = .byTruncatingTail
        aliasValueLabel.translatesAutoresizingMaskIntoConstraints = false

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = Theme.textSecondary
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        chevron.translatesAutoresizingMaskIntoConstraints = false

        [titleLabel, aliasValueLabel, chevron].forEach {
            $0.isUserInteractionEnabled = false
            aliasRow.addSubview($0)
        }
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: aliasRow.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: aliasRow.centerYAnchor),
            chevron.trailingAnchor.constraint(equalTo: aliasRow.trailingAnchor, constant: -16),
            chevron.centerYAnchor.constraint(equalTo: aliasRow.centerYAnchor),
            aliasValueLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -8),
            aliasValueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            aliasValueLabel.centerYAnchor.constraint(equalTo: aliasRow.centerYAnchor),
        ])
    }

    private func observeUser() {
        apply(user: try? storage.users.user(uid: userId))
        storage.users.usersPublisher()
            .replaceError(with: [])
            .sink { [weak self] users in
                guard let self else { return }
                self.apply(user: users.first { $0.uid == self.userId })
            }
            .store(in: &cancellables)
    }

    private func apply(user: StoredUser?) {
        let displayName = user?.preferredName ?? userId
        // 手机号为空（邮箱注册）时显示邮箱
        let contact = user?.contact
        avatarImageView.setAvatar(urlString: user?.portrait, displayName: displayName)
        nameLabel.text = displayName

        // 名字显示备注（没有则昵称），原昵称始终另起一行显示
        let alias = (user?.friendAlias?.isEmpty ?? true) ? nil : user?.friendAlias
        currentAlias = alias
        let nickname = user?.displayName ?? user?.name
        nicknameLabel.text = nickname.map { "昵称：\($0)" }
        nicknameLabel.isHidden = nickname?.isEmpty ?? true
        aliasValueLabel.text = alias
        mobileLabel.text = contact.map { "电话/邮箱: \($0)" }
        mobileLabel.isHidden = contact == nil

        let isFriend = user?.isFriend ?? false
        sendMessageButton.isHidden = !(isFriend && !isSelf)
        videoCallButton.isHidden = !(isFriend && !isSelf)
        addFriendButton.isHidden = isSelf || isFriend || sendFriendRequest == nil

        // 只有好友才能设置备注（服务端按好友关系存储）
        let showAliasRow = isFriend && !isSelf && setFriendAlias != nil
        aliasRow.isHidden = !showAliasRow
        aliasRowHeightConstraint?.constant = showAliasRow ? 52 : 0
    }

    @objc private func aliasRowTapped() {
        let alert = AppDialog(title: "设置备注", message: nil)
        alert.addTextField { [weak self] textField in
            textField.text = self?.currentAlias
            textField.placeholder = "备注名（留空则清除）"
        }
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "保存", style: .default) { [weak self] text in
            let alias = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, alias != (self.currentAlias ?? "") else { return }
            self.setFriendAlias?(alias) { result in
                DispatchQueue.main.async {
                    if case .failure = result {
                        self.presentResultAlert(title: "设置失败", message: "请稍后重试")
                    }
                }
            }
        }
        present(alert, animated: true)
    }

    @objc private func sendMessageTapped() { onSendMessage?() }
    @objc private func videoCallTapped() { onVideoCall?() }

    @objc private func addFriendTapped() {
        let alert = AppDialog(title: "添加朋友", message: "向 \(nameLabel.text ?? userId) 发送好友请求")
        alert.addTextField { [weak self] textField in
            textField.placeholder = "验证消息（可选）"
            textField.text = self?.friendRequestDefaultReason
        }
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "发送", style: .default) { [weak self] reason in
            self?.performSendFriendRequest(reason: reason)
        }
        present(alert, animated: true)
    }

    private func performSendFriendRequest(reason: String) {
        addFriendButton.isEnabled = false
        sendFriendRequest?(reason) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.addFriendButton.isEnabled = true
                switch result {
                case .success:
                    self.presentResultAlert(title: "已发送", message: "好友请求已发送")
                case .failure:
                    self.presentResultAlert(title: "发送失败", message: "请稍后重试")
                }
            }
        }
    }

    private func presentResultAlert(title: String, message: String) {
        let alert = AppDialog(title: title, message: message)
        alert.addAction(title: "好", style: .default)
        present(alert, animated: true)
    }
}
