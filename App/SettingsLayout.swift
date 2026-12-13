import UIKit

enum SettingsLayout {
    private static let inset: CGFloat = 16
    private static let iconWidth: CGFloat = 22
    private static let iconSpacing: CGFloat = 12

    static func addRow(_ row: UIView, to card: UIStackView) {
        if !card.arrangedSubviews.isEmpty {
            let divider = UIView()
            divider.backgroundColor = Theme.separator
            divider.isUserInteractionEnabled = false
            divider.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.topAnchor.constraint(equalTo: row.topAnchor),
                divider.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: inset + iconWidth + iconSpacing),
                divider.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -inset),
                divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale)
            ])
        }
        card.addArrangedSubview(row)
    }

    static func card() -> UIStackView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.backgroundColor = Theme.popupCard
        stack.layer.cornerRadius = 16
        stack.layer.cornerCurve = .continuous
        stack.clipsToBounds = true
        return stack
    }

    static func installStack(in view: UIView) -> UIStackView {
        view.backgroundColor = Theme.backgroundSecondary
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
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
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 24),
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
        let image = UIImageView(image: UIImage(systemName: icon))
        image.tintColor = color
        image.contentMode = .scaleAspectFit
        image.widthAnchor.constraint(equalToConstant: iconWidth).isActive = true
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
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
        label.font = .preferredFont(forTextStyle: .headline)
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
