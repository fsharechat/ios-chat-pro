import UIKit

enum SettingsLayout {
    private static let inset: CGFloat = 16
    /// 图标放在 34pt 圆形色块里（图标色 16% 底），对应参考图里的圆形图标按钮。
    private static let iconWidth: CGFloat = 34
    private static let iconSpacing: CGFloat = 12

    /// Ember 不用行分割线（DESIGN.md §7），卡片内的行直接相接，靠 56pt 行高与留白区分。
    static func addRow(_ row: UIView, to card: UIStackView) {
        card.addArrangedSubview(row)
    }

    /// 可可色卡片：surface 底、22pt 连续圆角、6% 发丝描边。
    static func card() -> UIStackView {
        let stack = HairlineCardStack()
        stack.axis = .vertical
        stack.backgroundColor = Theme.popupCard
        stack.layer.cornerRadius = Ember.Radius.statTile
        stack.layer.cornerCurve = .continuous
        stack.layer.borderWidth = 1
        stack.clipsToBounds = true
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
        return stack
    }

    /// 带丝带的分区标题（标题 + 渐隐细丝带），用于设置类页面分组。
    static func sectionHeader(_ title: String, trailing: String? = nil) -> UIView {
        let header = RibbonSectionHeaderView(title: title, trailing: trailing)
        let wrapper = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 4),
            header.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            header.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: Ember.Spacing.sectionTop - 16),
            header.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: Ember.Spacing.sectionBottom - 16),
        ])
        return wrapper
    }

    /// 次要的珊瑚色危险按钮（退出登录等）：珊瑚 14% 底 + 珊瑚字，不用整块红色。
    static func destructiveButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Ember.Typography.button.font]))
        config.baseForegroundColor = Theme.destructive
        config.background.backgroundColor = Theme.destructive.withAlphaComponent(0.14)
        config.cornerStyle = .capsule
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    private final class HairlineCardStack: UIStackView {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.borderColor = Ember.Color.hairline.resolvedColor(with: traitCollection).cgColor
        }

        override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
            super.traitCollectionDidChange(previousTraitCollection)
            setNeedsLayout()
        }
    }

    static func installStack(in view: UIView) -> UIStackView {
        view.backgroundColor = Theme.backgroundSecondary
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Ember.Spacing.margin
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        return stack
    }

    static func navigationRow(_ title: String, icon: String, color: UIColor, action: @escaping () -> Void) -> UIView {
        return row(title, icon: icon, color: color, accessory: chevron(), action: action)
    }

    static func chevron() -> UIImageView {
        let arrow = UIImageView(image: UIImage(systemName: "chevron.forward"))
        arrow.tintColor = Theme.textSecondary
        arrow.contentMode = .center
        arrow.setContentHuggingPriority(.required, for: .horizontal)
        arrow.setContentCompressionResistancePriority(.required, for: .horizontal)
        return arrow
    }

    static func row(_ title: String, icon: String, color: UIColor, accessory: UIView,
                    action: (() -> Void)? = nil) -> UIView {
        let image = UIImageView(image: UIImage(systemName: icon,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)))
        image.tintColor = color
        image.contentMode = .center
        image.backgroundColor = color.withAlphaComponent(0.16)
        image.layer.cornerRadius = iconWidth / 2
        image.widthAnchor.constraint(equalToConstant: iconWidth).isActive = true
        image.heightAnchor.constraint(equalToConstant: iconWidth).isActive = true
        let label = UILabel()
        label.font = .roundedPreferred(forTextStyle: .body, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.textPrimary
        label.text = title
        label.numberOfLines = 0
        label.isAccessibilityElement = false
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return contentRow(title, leading: image, label: label, accessory: accessory, action: action)
    }

    static func avatarRow(_ title: String, avatar: UIView, label: UILabel, action: @escaping () -> Void) -> UIView {
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 56),
            avatar.heightAnchor.constraint(equalToConstant: 56)
        ])
        label.font = Ember.Typography.section.font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.textPrimary
        return contentRow(title, leading: avatar, label: label, accessory: chevron(), action: action)
    }

    private static func contentRow(_ title: String, leading: UIView, label: UILabel, accessory: UIView,
                                   action: (() -> Void)?) -> UIView {
        accessory.setContentHuggingPriority(.required, for: .horizontal)
        accessory.setContentCompressionResistancePriority(.required, for: .horizontal)
        let content = UIStackView(arrangedSubviews: [leading, label, accessory])
        content.alignment = .center
        content.spacing = iconSpacing
        content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins = .init(top: 12, leading: inset, bottom: 12, trailing: inset)
        content.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        guard let action else { return content }

        let button = UIButton(type: .custom)
        button.accessibilityLabel = title
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            content.topAnchor.constraint(equalTo: button.topAnchor),
            content.bottomAnchor.constraint(equalTo: button.bottomAnchor)
        ])
        button.configurationUpdateHandler = { button in
            button.backgroundColor = button.isHighlighted ? Theme.backgroundTertiary : .clear
        }
        return button
    }
}
