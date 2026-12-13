// App/LoginViewController.swift
import UIKit
import Combine
import AppCore

final class LoginViewController: UIViewController {
    private let viewModel: LoginViewModel
    private var cancellables = Set<AnyCancellable>()

    private let logoImageView = UIImageView()
    private let titleLabel = UILabel()
    private let phoneField = UITextField()
    private let codeField = UITextField()
    private let requestCodeButton = UIButton(type: .system)
    private let loginButton = AmberButton(title: "登录")
    /// 登录页的丝带舞台（本页唯一的 ribbon field），占顶部约 46% 高度。
    private let ribbonField = RibbonFieldView()
    private let eyebrowLabel = EyebrowLabel(text: "飞享IM · 即时通讯", glass: true, color: Ember.Night.text)
    private let errorLabel = UILabel()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)
    private let formStack = UIStackView()
    private var formStackCenterYConstraint: NSLayoutConstraint!

    init(viewModel: LoginViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 登录页是品牌舞台，按设计稿固定暗色（暖黑 + 熔岩丝带），不随主题切换。
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = Theme.backgroundPrimary
        layoutViews()
        bindViewModel()

        // cancelsTouchesInView = false so this doesn't swallow taps on
        // `loginButton`/`requestCodeButton` — it just resigns the keyboard
        // alongside whatever else the tap does.
        let dismissKeyboardTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        dismissKeyboardTap.cancelsTouchesInView = false
        view.addGestureRecognizer(dismissKeyboardTap)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    private func layoutViews() {
        ribbonField.seed = 2.3
        ribbonField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(ribbonField)
        eyebrowLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(eyebrowLabel)

        logoImageView.image = UIImage(named: "LoginLogo")
        logoImageView.contentMode = .scaleAspectFit
        logoImageView.layer.cornerRadius = Ember.Radius.tile
        logoImageView.layer.cornerCurve = .continuous
        logoImageView.layer.masksToBounds = true
        logoImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logoImageView)

        titleLabel.attributedText = NSAttributedString(
            string: "欢迎回来", attributes: Ember.Typography.display.attributes(color: Theme.textPrimary))
        titleLabel.textAlignment = .left

        Self.styleField(phoneField, placeholder: "手机号/邮箱")
        phoneField.keyboardType = .default
        phoneField.autocapitalizationType = .none
        phoneField.addTarget(self, action: #selector(phoneFieldChanged), for: .editingChanged)

        Self.styleField(codeField, placeholder: "验证码")
        codeField.keyboardType = .numberPad
        codeField.font = Ember.Typography.button.font.monospacedDigits
        codeField.addTarget(self, action: #selector(codeFieldChanged), for: .editingChanged)

        // 次要按钮：surface 胶囊 + 金色字（chip 样式），倒计时用等宽数字。
        var codeConfig = UIButton.Configuration.filled()
        codeConfig.background.backgroundColor = Theme.surface
        codeConfig.baseForegroundColor = Theme.gold
        codeConfig.cornerStyle = .capsule
        codeConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        codeConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = Ember.Typography.chip.font.monospacedDigits
            return attributes
        }
        requestCodeButton.configuration = codeConfig
        requestCodeButton.configurationUpdateHandler = { button in
            button.alpha = button.isEnabled ? 1 : 0.5
        }
        requestCodeButton.setTitle("获取验证码", for: .normal)
        requestCodeButton.setContentHuggingPriority(.required, for: .horizontal)
        requestCodeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        requestCodeButton.addTarget(self, action: #selector(requestCodeTapped), for: .touchUpInside)

        let codeRow = UIStackView(arrangedSubviews: [codeField, requestCodeButton])
        codeRow.axis = .horizontal
        codeRow.spacing = Ember.Spacing.tileGap

        loginButton.addTarget(self, action: #selector(loginTapped), for: .touchUpInside)

        activityIndicator.color = Theme.gold
        errorLabel.font = Ember.Typography.meta.font
        errorLabel.textColor = Theme.destructive
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true

        formStack.addArrangedSubview(titleLabel)
        formStack.addArrangedSubview(phoneField)
        formStack.addArrangedSubview(codeRow)
        formStack.addArrangedSubview(loginButton)
        formStack.addArrangedSubview(activityIndicator)
        formStack.addArrangedSubview(errorLabel)
        formStack.axis = .vertical
        formStack.spacing = Ember.Spacing.rowGap
        formStack.setCustomSpacing(Ember.Spacing.sectionTop - 4, after: titleLabel)
        formStack.setCustomSpacing(Ember.Spacing.sectionTop - 4, after: codeRow)
        formStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(formStack)

        // 表单整体略低于居中，标题落在丝带遮罩的暗部。
        formStackCenterYConstraint = formStack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor, constant: 40)

        NSLayoutConstraint.activate([
            // Anchored independently near the top (not part of `formStack`)
            // so it uses the blank space above the vertically-centered form
            // instead of sitting glued to the title — see login page review
            // 2026-07-14.
            // 丝带舞台铺到状态栏下方。
            ribbonField.topAnchor.constraint(equalTo: view.topAnchor),
            ribbonField.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ribbonField.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ribbonField.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.46),

            eyebrowLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            eyebrowLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),

            logoImageView.topAnchor.constraint(equalTo: eyebrowLabel.bottomAnchor, constant: 40),
            logoImageView.leadingAnchor.constraint(equalTo: formStack.leadingAnchor),
            logoImageView.widthAnchor.constraint(equalToConstant: 72),
            logoImageView.heightAnchor.constraint(equalToConstant: 72),

            formStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            formStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            formStackCenterYConstraint,
            phoneField.heightAnchor.constraint(equalToConstant: 52),
            codeField.heightAnchor.constraint(equalToConstant: 52),
            loginButton.heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    // Keeps the verification-code field and login button visible above the
    // keyboard: shifts `formStack` up by however much the keyboard would
    // otherwise cover it, rather than a fixed offset, so it adapts to
    // keyboard height/device size.
    @objc private func keyboardWillShow(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
            let curveRaw = userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt
        else { return }

        view.layoutIfNeeded()
        let keyboardFrameInView = view.convert(endFrame, from: nil)
        let overlap = formStack.frame.maxY - keyboardFrameInView.minY + 16
        guard overlap > 0 else { return }

        formStackCenterYConstraint.constant = 40 - overlap
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curveRaw << 16)) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
            let curveRaw = userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt
        else { return }

        formStackCenterYConstraint.constant = 40
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curveRaw << 16)) {
            self.view.layoutIfNeeded()
        }
    }

    private func bindViewModel() {
        viewModel.$isRequestCodeEnabled
            .sink { [weak self] enabled in self?.requestCodeButton.isEnabled = enabled }
            .store(in: &cancellables)

        viewModel.$requestCodeCountdown
            .sink { [weak self] countdown in
                self?.requestCodeButton.setTitle(countdown > 0 ? "重新发送(\(countdown))" : "获取验证码", for: .normal)
            }
            .store(in: &cancellables)

        viewModel.$isLoginEnabled
            .combineLatest(viewModel.$isLoading)
            .sink { [weak self] loginEnabled, isLoading in self?.loginButton.isEnabled = loginEnabled && !isLoading }
            .store(in: &cancellables)

        viewModel.$isLoading
            .sink { [weak self] isLoading in
                isLoading ? self?.activityIndicator.startAnimating() : self?.activityIndicator.stopAnimating()
            }
            .store(in: &cancellables)

        viewModel.$errorMessage
            .sink { [weak self] message in
                self?.errorLabel.text = message
                self?.errorLabel.isHidden = (message == nil)
            }
            .store(in: &cancellables)
    }

    /// 输入框：surface 胶囊、无边框、圆体字，左右 18pt 内边距。
    private static func styleField(_ field: UITextField, placeholder: String) {
        field.borderStyle = .none
        field.backgroundColor = Theme.surface
        field.layer.cornerRadius = 26
        field.layer.cornerCurve = .continuous
        field.font = Ember.Typography.button.font
        field.textColor = Theme.textPrimary
        field.tintColor = Theme.orange
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: Theme.textSecondary,
            .font: Ember.Typography.button.font,
        ])
        let padding = CGRect(x: 0, y: 0, width: 18, height: 1)
        field.leftView = UIView(frame: padding)
        field.leftViewMode = .always
        field.rightView = UIView(frame: padding)
        field.rightViewMode = .always
    }

    @objc private func phoneFieldChanged() {
        viewModel.phoneNumber = phoneField.text ?? ""
    }

    @objc private func codeFieldChanged() {
        viewModel.code = codeField.text ?? ""
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    // These unstructured `Task { ... }` calls are not cancelled if this view
    // controller is dismissed mid-request (no cancellation hookup in
    // `viewWillDisappear`/`deinit`) — harmless since `LoginViewModel` simply
    // outlives the dismissal briefly, but untracked. Accepted for Phase 1,
    // the same accepted gap documented in `AppEnvironment` and
    // `ReceiveMessageHandler`.
    @objc private func requestCodeTapped() {
        Task { await viewModel.requestCode() }
    }

    @objc private func loginTapped() {
        Task { await viewModel.login() }
    }
}
