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
        SettingsLayout.addRow(SettingsLayout.navigationRow("主题", icon: "paintpalette", color: Theme.magenta) { [weak self] in
            self?.onThemeTapped?()
        }, to: options)

        let toggle = UISwitch()
        toggle.accessibilityLabel = "自动转文字"
        toggle.isOn = autoTranscribe?.get() ?? false
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let toggle else { return }
            self?.autoTranscribe?.set(toggle.isOn)
        }, for: .valueChanged)
        SettingsLayout.addRow(SettingsLayout.row("自动转文字", icon: "waveform", color: Theme.orange, accessory: toggle), to: options)
        SettingsLayout.addRow(SettingsLayout.navigationRow("关于", icon: "info.circle", color: Theme.violet) { [weak self] in
            self?.onAboutTapped?()
        }, to: options)

        stack.addArrangedSubview(SettingsLayout.destructiveButton("退出登录") { [weak self] in self?.logoutTapped() })
    }

    private func logoutTapped() {
        let alert = AppDialog(title: "退出登录", message: "确定要退出当前账号吗？")
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "确认退出", style: .destructive) { [weak self] _ in
            self?.onLogoutConfirmed?()
        }
        present(alert, animated: true)
    }
}
