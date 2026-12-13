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
        let hero = makeHeroCard()
        stack.addArrangedSubview(hero)

        stack.addArrangedSubview(SettingsLayout.sectionHeader("常用"))
        let settings = SettingsLayout.card()
        SettingsLayout.addRow(SettingsLayout.navigationRow("我的资料", icon: "person.crop.circle", color: Theme.orange) { [weak self] in
            self?.onProfileCardTapped?()
        }, to: settings)
        SettingsLayout.addRow(SettingsLayout.navigationRow("设置", icon: "gearshape", color: Theme.violet) { [weak self] in
            self?.onSettingsTapped?()
        }, to: settings)
        stack.addArrangedSubview(settings)

        viewModel.$displayName
            .combineLatest(viewModel.$avatarURL)
            .sink { [weak self, weak hero] name, url in
                guard let self else { return }
                self.displayNameLabel.attributedText = NSAttributedString(
                    string: name, attributes: Ember.Typography.display.attributes(color: Ember.Night.text))
                self.avatarImageView.setAvatar(urlString: url, displayName: name)
                hero?.accessibilityValue = name
            }
            .store(in: &cancellables)
    }

    /// 英雄卡（DESIGN.md §4 Hero card）：熔岩丝带铺满、34pt 圆角、18pt 内边距；
    /// 顶部玻璃 eyebrow，底部头像 + 昵称 + 琥珀主按钮与玻璃图标按钮。
    /// 丝带是深色舞台，卡片内文字日夜都用 Night 色。
    private func makeHeroCard() -> UIView {
        let card = UIControl()
        // 丝带是深色舞台：卡片内部固定按深色解析，浅色模式下也是一块暗色英雄卡。
        card.overrideUserInterfaceStyle = .dark
        card.layer.cornerRadius = Ember.Radius.hero
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
        card.clipsToBounds = true
        card.isAccessibilityElement = false
        card.addAction(UIAction { [weak self] _ in self?.onProfileCardTapped?() }, for: .touchUpInside)

        let field = RibbonFieldView()
        field.seed = 0.7
        field.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(field)

        let eyebrow = EyebrowLabel(text: "我的 · 飞享IM", glass: true, color: Ember.Night.text)
        eyebrow.isUserInteractionEnabled = false

        avatarImageView.layer.borderWidth = 2
        avatarImageView.layer.borderColor = Ember.Night.gold.cgColor
        avatarImageView.isUserInteractionEnabled = false

        displayNameLabel.numberOfLines = 1
        displayNameLabel.adjustsFontSizeToFitWidth = true
        displayNameLabel.minimumScaleFactor = 0.55

        let meta = UILabel()
        meta.text = "点击查看并编辑我的资料"
        meta.font = Ember.Typography.meta.font
        meta.textColor = Ember.Color.textOnRibbon

        let profileButton = AmberButton(title: "我的资料", systemImage: "person.fill")
        profileButton.addAction(UIAction { [weak self] _ in self?.onProfileCardTapped?() }, for: .primaryActionTriggered)

        let qrButton = GlassIconButton(systemImage: "qrcode")
        qrButton.accessibilityLabel = "我的二维码"
        qrButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.navigationController?.pushViewController(MyQRCodeViewController(uid: self.viewModel.myUid), animated: true)
        }, for: .primaryActionTriggered)

        let settingsButton = GlassIconButton(systemImage: "gearshape.fill")
        settingsButton.accessibilityLabel = "设置"
        settingsButton.addAction(UIAction { [weak self] _ in self?.onSettingsTapped?() }, for: .primaryActionTriggered)

        let spacer = UIView()
        let actions = UIStackView(arrangedSubviews: [profileButton, qrButton, settingsButton, spacer])
        actions.alignment = .center
        actions.spacing = 10

        let nameStack = UIStackView(arrangedSubviews: [displayNameLabel, meta])
        nameStack.axis = .vertical
        nameStack.spacing = 4
        nameStack.isUserInteractionEnabled = false
        nameStack.isAccessibilityElement = true
        nameStack.accessibilityLabel = "我的资料"
        nameStack.accessibilityTraits = .button

        let bottom = UIStackView(arrangedSubviews: [avatarImageView, nameStack, actions])
        bottom.axis = .vertical
        bottom.alignment = .leading
        bottom.spacing = 12
        bottom.setCustomSpacing(16, after: nameStack)

        [eyebrow, bottom].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview($0)
        }
        let padding = Ember.Spacing.heroPadding
        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalToConstant: 320),
            field.topAnchor.constraint(equalTo: card.topAnchor),
            field.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            eyebrow.topAnchor.constraint(equalTo: card.topAnchor, constant: padding),
            eyebrow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: padding),

            avatarImageView.widthAnchor.constraint(equalToConstant: 64),
            avatarImageView.heightAnchor.constraint(equalToConstant: 64),
            nameStack.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            actions.widthAnchor.constraint(equalTo: bottom.widthAnchor),

            bottom.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: padding),
            bottom.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -padding),
            bottom.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -padding),
        ])
        return card
    }
}
