// App/SettingsViewController.swift
import UIKit

final class SettingsViewController: UIViewController {
    /// Set by `SceneDelegate` — pushes `ThemeViewController`.
    var onThemeTapped: (() -> Void)?

    /// Set by `SceneDelegate` — pushes `AboutViewController`.
    var onAboutTapped: (() -> Void)?

    /// Set by `SceneDelegate` — fired only after the user confirms the
    /// "退出登录" alert below, never on the bare tap.
    var onLogoutConfirmed: (() -> Void)?

    /// Set by `SceneDelegate` — 读写转文字引擎的自动转文字开关
    var autoTranscribe: (get: () -> Bool, set: (Bool) -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "设置"
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = SettingsLayout.installStack(in: view)
        let options = SettingsLayout.card()
        stack.addArrangedSubview(options)
        SettingsLayout.addRow(SettingsLayout.navigationRow("主题", icon: "paintpalette", color: .systemPurple) { [weak self] in
            self?.onThemeTapped?()
        }, to: options)

        let toggle = UISwitch()
        toggle.accessibilityLabel = "自动转文字"
        toggle.isOn = autoTranscribe?.get() ?? false
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let toggle else { return }
            self?.autoTranscribe?.set(toggle.isOn)
        }, for: .valueChanged)
        SettingsLayout.addRow(SettingsLayout.row("自动转文字", icon: "waveform", color: .systemGreen, accessory: toggle), to: options)
        SettingsLayout.addRow(SettingsLayout.navigationRow("关于", icon: "info.circle", color: Theme.accent) { [weak self] in
            self?.onAboutTapped?()
        }, to: options)

        var config = UIButton.Configuration.filled()
        config.title = "退出登录"
        config.baseBackgroundColor = logoutRed
        config.baseForegroundColor = .white
        config.cornerStyle = .fixed
        config.background.cornerRadius = 16
        let logout = UIButton(configuration: config)
        logout.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        logout.addAction(UIAction { [weak self] _ in self?.logoutTapped() }, for: .primaryActionTriggered)
        stack.addArrangedSubview(logout)
    }

    private func logoutTapped() {
        let alert = LogoutConfirmationController()
        alert.modalPresentationStyle = .overFullScreen
        alert.modalTransitionStyle = .crossDissolve
        alert.onConfirm = onLogoutConfirmed
        present(alert, animated: true)
    }
}

private let logoutRed = UIColor(red: 0.78, green: 0.15, blue: 0.15, alpha: 1)

private final class LogoutConfirmationController: UIViewController {
    var onConfirm: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        view.accessibilityViewIsModal = true

        let title = UILabel()
        title.font = .preferredFont(forTextStyle: .headline)
        title.text = "退出登录"
        let message = UILabel()
        message.font = .preferredFont(forTextStyle: .body)
        message.text = "确定要退出当前账号吗？"
        for label in [title, message] {
            label.textAlignment = .center
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            label.textColor = Theme.textPrimary
        }
        let cancel = button("取消", background: Theme.backgroundTertiary, foreground: Theme.textPrimary)
        cancel.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .primaryActionTriggered)
        let confirm = button("确认退出", background: logoutRed, foreground: .white)
        confirm.addAction(UIAction { [weak self] _ in
            guard let self, !self.isBeingDismissed else { return }
            self.dismiss(animated: true, completion: self.onConfirm)
        }, for: .primaryActionTriggered)
        let actions = UIStackView(arrangedSubviews: [cancel, confirm])
        actions.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        actions.distribution = .fillEqually
        actions.spacing = 12
        let card = UIStackView(arrangedSubviews: [title, message, actions])
        card.axis = .vertical
        card.spacing = 12
        card.setCustomSpacing(24, after: message)
        card.backgroundColor = Theme.popupCard
        card.layer.cornerRadius = 18
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = .init(top: 24, leading: 20, bottom: 20, trailing: 20)
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        let width = card.widthAnchor.constraint(equalToConstant: 332)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, constant: -32),
            width
        ])
    }

    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }

    private func button(_ title: String, background: UIColor, foreground: UIColor) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = background
        config.baseForegroundColor = foreground
        config.cornerStyle = .medium
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        return button
    }
}
