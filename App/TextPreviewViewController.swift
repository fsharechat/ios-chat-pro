// App/TextPreviewViewController.swift
import UIKit

/// Read-only full-text page for a collapsed long message ("查看全文").
/// UITextView lays out lazily as the user scrolls, so arbitrarily long text
/// stays smooth — unlike the chat bubble's fully-laid-out UILabel.
final class TextPreviewViewController: UIViewController {
    private let text: String
    private let textView = UITextView()
    /// 从引用进入时设置：显示左下角「定位到聊天位置」，点击回到会话并定位到原消息
    var onLocate: (() -> Void)?
    private let locateButton = UIButton(type: .system)

    init(text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
        title = "全文"
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.backgroundPrimary

        textView.isEditable = false
        textView.delegate = self
        renderContent()
        // 与气泡里的链接一致：链接色 + 半透明同色下划线。
        textView.linkTextAttributes = [
            .foregroundColor: Theme.messageLink,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: Theme.messageLinkUnderline,
        ]
        // 整屏铺 canvas 底色，不做卡片；顶部暖光由全局导航栏提供；光标 / 选区用橙色。
        textView.backgroundColor = Theme.backgroundPrimary
        textView.tintColor = Theme.orange
        textView.indicatorStyle = traitCollection.userInterfaceStyle == .light ? .black : .white
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        textView.alwaysBounceVertical = true
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        if onLocate != nil { setupLocateButton() }
    }

    /// 微信式「定位到聊天位置 ›」胶囊按钮，悬浮在左下角
    private func setupLocateButton() {
        var title = AttributedString("定位到聊天位置")
        title.font = .rounded(ofSize: 15, weight: .semibold)
        var config = UIButton.Configuration.filled()
        config.attributedTitle = title
        config.image = UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.baseBackgroundColor = Theme.popupCard
        config.baseForegroundColor = Theme.textPrimary
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 14)
        locateButton.configuration = config
        locateButton.layer.shadowColor = UIColor.black.cgColor
        locateButton.layer.shadowOpacity = 0.12
        locateButton.layer.shadowRadius = 8
        locateButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        locateButton.addTarget(self, action: #selector(locateTapped), for: .touchUpInside)
        locateButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(locateButton)
        NSLayoutConstraint.activate([
            locateButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            locateButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        // 正文底部留出按钮的位置，滚到底时最后几行不被挡住
        textView.textContainerInset.bottom = 80
    }

    @objc private func locateTapped() { onLocate?() }

    /// Colors are resolved to concrete values at render time (the table
    /// bitmap can't hold dynamic colors), so a light/dark switch re-renders.
    private func renderContent() {
        // 34 = textContainerInset (12+12) + lineFragmentPadding (5×2).
        textView.attributedText = MarkdownRenderer.render(
            text,
            textColor: Theme.textPrimary.resolvedColor(with: traitCollection),
            linkColor: Theme.messageLink.resolvedColor(with: traitCollection),
            availableWidth: UIScreen.main.bounds.width - 34
        )
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            renderContent()
            textView.indicatorStyle = traitCollection.userInterfaceStyle == .light ? .black : .white
        }
    }
}

extension TextPreviewViewController: UITextViewDelegate {
    /// 号码 / 日期走与聊天气泡一致的「呼叫 / 复制」菜单，网址仍交给系统。
    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        guard interaction == .invokeDefaultAction else { return true }
        DetectedLinkActions.handle(URL, from: self)
        return false
    }
}
