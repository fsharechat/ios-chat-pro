// App/MeViewController.swift
import UIKit
import Combine
import IMKit

final class MeViewController: UIViewController {
    private let viewModel: MyProfileViewModel
    private var cancellables = Set<AnyCancellable>()

    private let avatarImageView = AvatarImageView(loader: AvatarLoader.shared)
    private let displayNameLabel = UILabel()

    /// Set by `SceneDelegate` — pushes `MyProfileViewController`.
    var onProfileCardTapped: (() -> Void)?

    /// Set by `SceneDelegate` — pushes `SettingsViewController`.
    var onSettingsTapped: (() -> Void)?

    init(viewModel: MyProfileViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
        title = "我的"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = SettingsLayout.installStack(in: view)
        let profile = SettingsLayout.card()
        let profileRow = SettingsLayout.avatarRow("我的资料", avatar: avatarImageView, label: displayNameLabel) { [weak self] in
            self?.onProfileCardTapped?()
        }
        SettingsLayout.addRow(profileRow, to: profile)
        stack.addArrangedSubview(profile)

        let settings = SettingsLayout.card()
        SettingsLayout.addRow(SettingsLayout.navigationRow("设置", icon: "gearshape", color: Theme.accent) { [weak self] in
            self?.onSettingsTapped?()
        }, to: settings)
        stack.addArrangedSubview(settings)

        viewModel.$displayName
            .combineLatest(viewModel.$avatarURL)
            .sink { [weak self, weak profileRow] name, url in
                self?.displayNameLabel.text = name
                self?.avatarImageView.setAvatar(urlString: url, displayName: name)
                profileRow?.accessibilityValue = name
            }
            .store(in: &cancellables)
    }
}
