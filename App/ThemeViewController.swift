// App/ThemeViewController.swift
import UIKit
import AppCore

final class ThemeViewController: UIViewController {
    private let store: ThemePreferenceStore
    private var choices: [ThemeMode: (row: UIView, check: UIImageView)] = [:]

    private static let titles: [ThemeMode: String] = [.light: "浅色", .dark: "深色", .system: "跟随系统"]

    /// Fired immediately after the user picks a new mode, so `SceneDelegate`
    /// can apply `window.overrideUserInterfaceStyle` without this view
    /// controller needing a `UIWindow` reference of its own.
    var onModeChanged: ((ThemeMode) -> Void)?

    init(store: ThemePreferenceStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
        title = "主题"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = SettingsLayout.installStack(in: view)
        let options = SettingsLayout.card()
        stack.addArrangedSubview(options)
        for mode in ThemeMode.allCases {
            let icon: String
            let color: UIColor
            switch mode {
            case .light: (icon, color) = ("sun.max.fill", .systemOrange)
            case .dark: (icon, color) = ("moon.fill", .systemIndigo)
            case .system: (icon, color) = ("circle.lefthalf.filled", Theme.accent)
            }
            let check = UIImageView(image: UIImage(systemName: "checkmark"))
            check.tintColor = Theme.accent
            let row = SettingsLayout.row(Self.titles[mode]!, icon: icon, color: color, accessory: check) { [weak self] in
                guard let self else { return }
                self.store.mode = mode
                self.refreshSelection()
                self.onModeChanged?(mode)
            }
            choices[mode] = (row, check)
            SettingsLayout.addRow(row, to: options)
        }
        refreshSelection()
    }

    private func refreshSelection() {
        for (mode, choice) in choices {
            let selected = mode == store.mode
            choice.check.isHidden = !selected
            choice.row.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }
}
