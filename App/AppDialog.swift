import UIKit

final class AppDialog: UIViewController {
    static let destructiveColor = UIColor(red: 0.78, green: 0.15, blue: 0.15, alpha: 1)

    private let message: String?
    private let actions = UIStackView()
    private var input: UITextField?
    private var requiresText = false
    private weak var submitButton: UIButton?
    private var submitting = false

    init(title: String?, message: String?) {
        self.message = message
        super.init(nibName: nil, bundle: nil)
        self.title = title
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func addTextField(required: Bool = false, _ configure: (UITextField) -> Void) {
        requiresText = required
        let field = UITextField()
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = Theme.textPrimary
        field.tintColor = Theme.accent
        field.backgroundColor = Theme.backgroundSecondary
        field.layer.cornerRadius = 12
        field.layer.cornerCurve = .continuous
        let padding = CGRect(x: 0, y: 0, width: 14, height: 1)
        field.leftView = UIView(frame: padding)
        field.leftViewMode = .always
        field.rightView = UIView(frame: padding)
        field.rightViewMode = .unlessEditing
        field.clearButtonMode = .whileEditing
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        field.returnKeyType = .done
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in
            self?.updateSubmitButton()
        }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in
            self?.updateInputBorder(animated: true)
        }, for: [.editingDidBegin, .editingDidEnd])
        configure(field)
        input = field
        updateSubmitButton()
    }

    private func updateSubmitButton() {
        let text = (input?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        submitButton?.isEnabled = !requiresText || !text.isEmpty
    }

    private func updateInputBorder(animated: Bool) {
        guard let input else { return }
        let focused = input.isFirstResponder
        let color = focused ? Theme.accent : Theme.separator
        let layer = input.layer
        if animated && !UIAccessibility.isReduceMotionEnabled {
            let fade = CABasicAnimation(keyPath: "borderColor")
            fade.fromValue = layer.presentation()?.borderColor ?? layer.borderColor
            fade.toValue = color.resolvedColor(with: traitCollection).cgColor
            fade.duration = 0.18
            layer.add(fade, forKey: "borderColor")
        }
        layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
        layer.borderWidth = focused ? 1.5 : 1
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateInputBorder(animated: false)
    }

    func addAction(title: String, style: UIAlertAction.Style, handler: ((String) -> Void)? = nil) {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.cornerStyle = .medium
        config.baseBackgroundColor = style == .cancel ? Theme.backgroundTertiary :
            (style == .destructive ? Self.destructiveColor : Theme.accent)
        config.baseForegroundColor = style == .cancel ? Theme.textPrimary : .white
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        button.addAction(UIAction { [weak self] _ in
            self?.finish(handler)
        }, for: .primaryActionTriggered)
        actions.addArrangedSubview(button)
        if style == .default {
            submitButton = button
            updateSubmitButton()
        }
    }

    private func finish(_ handler: ((String) -> Void)?) {
        guard !submitting, !isBeingDismissed else { return }
        submitting = true
        let text = input?.text ?? ""
        view.endEditing(true)
        dismiss(animated: true) { handler?(text) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        view.accessibilityViewIsModal = true
        let body = UIStackView()
        body.axis = .vertical
        body.spacing = 12
        for (text, style) in [(title, UIFont.TextStyle.headline), (message, .body)] {
            guard let text, !text.isEmpty else { continue }
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: style)
            label.text = text
            label.textAlignment = .center
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            label.textColor = Theme.textPrimary
            body.addArrangedSubview(label)
        }
        if let input {
            body.addArrangedSubview(input)
            updateInputBorder(animated: false)
        }

        // 扫码结果等长文本可滚动，操作按钮始终在键盘上方。
        let scroll = UIScrollView()
        scroll.addSubview(body)
        body.translatesAutoresizingMaskIntoConstraints = false
        actions.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        actions.distribution = .fillEqually
        actions.spacing = 12
        let card = UIStackView(arrangedSubviews: [scroll, actions])
        card.axis = .vertical
        card.spacing = 24
        card.backgroundColor = Theme.popupCard
        card.layer.cornerRadius = 18
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = .init(top: 24, leading: 20, bottom: 20, trailing: 20)
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        let area = UILayoutGuide()
        view.addLayoutGuide(area)
        let width = card.widthAnchor.constraint(equalToConstant: 332)
        width.priority = UILayoutPriority(999)
        let height = scroll.heightAnchor.constraint(equalTo: body.heightAnchor)
        height.priority = UILayoutPriority(749)
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            body.topAnchor.constraint(equalTo: guide.topAnchor),
            body.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            body.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            height, width,
            area.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            area.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            area.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            area.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            card.centerXAnchor.constraint(equalTo: area.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: area.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor, constant: -32),
            card.heightAnchor.constraint(lessThanOrEqualTo: area.heightAnchor, constant: -16)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        input?.becomeFirstResponder()
    }

    override func accessibilityPerformEscape() -> Bool {
        finish(nil)
        return true
    }
}

extension AppDialog: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        updateSubmitButton()
        guard let submitButton, submitButton.isEnabled else { return false }
        submitButton.sendActions(for: .primaryActionTriggered)
        return false
    }
}
