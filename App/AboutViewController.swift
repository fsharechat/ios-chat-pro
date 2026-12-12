import UIKit
import SafariServices
import AppCore

private struct ReleaseNote: Decodable {
    struct Change: Decodable {
        enum Kind: String, Decodable {
            case add, improve, fix
            var badge: (String, UIColor) {
                switch self {
                case .add: return ("新增", Theme.accent)
                case .improve: return ("优化", .systemGreen)
                case .fix: return ("修复", .systemOrange)
                }
            }
        }
        let type: Kind
        let content: String
    }
    let versionName: String
    let versionCode: Int
    let date: String
    let changes: [Change]

    static func load() -> [ReleaseNote] {
        guard let url = Bundle.main.url(forResource: "changelog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode([ReleaseNote].self, from: data) else { return [] }
        return notes.sorted { $0.versionCode > $1.versionCode }
    }
}

private let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
private let versionName = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"

private func label(_ text: String, style: UIFont.TextStyle = .body, color: UIColor = Theme.textPrimary) -> UILabel {
    let label = UILabel()
    label.text = text
    label.textColor = color
    label.numberOfLines = 0
    label.font = .preferredFont(forTextStyle: style)
    label.adjustsFontForContentSizeCategory = true
    return label
}

private func addNote(_ note: ReleaseNote, to stack: UIStackView, latest: Bool) {
    let body = UIStackView()
    body.axis = .vertical
    body.spacing = 10
    body.isLayoutMarginsRelativeArrangement = true
    body.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
    let current = String(note.versionCode) == buildNumber
    let title = latest ? "本次更新 · v\(note.versionName)" :
        "v\(note.versionName)" + (current ? " · 当前版本" : "")
    body.addArrangedSubview(label(title, style: .headline))
    if !latest { body.addArrangedSubview(label(note.date, style: .caption1, color: Theme.textSecondary)) }
    for change in note.changes {
        let (name, color) = change.type.badge
        let badge = label(name, style: .footnote, color: color)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [badge, label(change.content, style: .subheadline)])
        line.alignment = .firstBaseline
        line.spacing = 10
        body.addArrangedSubview(line)
    }
    stack.addArrangedSubview(body)
}

private final class ReleaseHistoryController: UIViewController {
    var notes: [ReleaseNote] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "版本更新日志"
        let stack = SettingsLayout.installStack(in: view)
        if notes.isEmpty { stack.addArrangedSubview(label("暂无更新记录")) }
        for note in notes {
            let item = SettingsLayout.card()
            addNote(note, to: item, latest: false)
            let dot = UIImageView(image: UIImage(systemName: "circle.fill"))
            dot.tintColor = Theme.accent
            dot.contentMode = .scaleAspectFit
            dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
            let row = UIStackView(arrangedSubviews: [dot, item])
            row.spacing = 12
            row.alignment = .top
            stack.addArrangedSubview(row)
        }
    }
}

final class AboutViewController: UIViewController {
    private let config: AppConfig
    private let pinnedHost: String?
    private let connectedHost: () -> String?
    private let notes = ReleaseNote.load()
    private let imNodes = UIStackView()
    private var imHeader: UIButton?

    init(config: AppConfig, pinnedHost: String?, connectedHost: @escaping () -> String?) {
        self.config = config
        self.pinnedHost = pinnedHost
        self.connectedHost = connectedHost
        super.init(nibName: nil, bundle: nil)
        title = "关于飞享"
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = SettingsLayout.installStack(in: view)
        let logo = UIImageView(image: UIImage(named: "LoginLogo"))
        logo.contentMode = .scaleAspectFit
        logo.heightAnchor.constraint(equalToConstant: 76).isActive = true
        let name = label("飞享即时通讯", style: .title2)
        let version = label("v\(versionName)", style: .subheadline, color: Theme.textSecondary)
        version.isUserInteractionEnabled = true
        version.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(copyVersion(_:))))
        let brand = UIStackView(arrangedSubviews: [logo, name, version])
        brand.axis = .vertical
        brand.alignment = .center
        brand.spacing = 8
        stack.addArrangedSubview(brand)

        let updates = SettingsLayout.card()
        if let current = notes.first(where: { String($0.versionCode) == buildNumber }) {
            addNote(current, to: updates, latest: true)
        }
        updates.addArrangedSubview(row("查看全部更新日志", icon: "clock.arrow.circlepath", color: .systemOrange) { [weak self] in
            guard let self else { return }
            let history = ReleaseHistoryController()
            history.notes = self.notes
            self.navigationController?.pushViewController(history, animated: true)
        })
        stack.addArrangedSubview(updates)

        let links = SettingsLayout.card()
        links.addArrangedSubview(row("官方网站", icon: "globe") { [weak self] in self?.open("/") })
        links.addArrangedSubview(row("功能介绍", icon: "book", color: .systemGreen) { [weak self] in
            self?.open("/docs/introduction/")
        })
        stack.addArrangedSubview(links)
        stack.addArrangedSubview(connections())
        let footer = label("Build \(buildNumber)\n© 2026 FshareChat", style: .footnote, color: Theme.textSecondary)
        footer.textAlignment = .center
        stack.addArrangedSubview(footer)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshConnection()
    }

    private func connections() -> UIStackView {
        let group = SettingsLayout.card()
        let details = UIStackView()
        details.axis = .vertical
        addSection("连接信息", to: group, content: details, expanded: true)
        imHeader = addSection("IM 服务", to: details, content: imNodes)
        for node in config.serverNodes {
            let name = node.name + (node.host == pinnedHost ? "（已固定）" : "")
            imNodes.addArrangedSubview(address(name, "\(node.host):\(config.imPort)"))
        }
        details.addArrangedSubview(address("应用服务", config.apiBaseURL.absoluteString))
        let media = UIStackView()
        addSection("音视频服务", to: details, content: media)
        for (index, ice) in config.iceServers.enumerated() {
            media.addArrangedSubview(address("音视频节点 \(index + 1)", ice.urlString))
        }
        if let id = Bundle.main.bundleIdentifier {
            details.addArrangedSubview(address("应用包名", id))
        }
        return group
    }

    func refreshConnection() {
        guard let imHeader else { return }
        let host = connectedHost()
        let name = config.serverNodes.first { $0.host == host }?.name ?? host ?? "未连接"
        imHeader.configuration?.title = imNodes.isHidden ? "IM 服务 · \(name)" : "IM 服务"
    }

    @discardableResult
    private func addSection(_ title: String, to group: UIStackView, content: UIStackView,
                            expanded: Bool = false) -> UIButton {
        content.axis = .vertical
        content.isHidden = !expanded
        let header = row(title, icon: expanded ? "chevron.up" : "chevron.down", color: Theme.textSecondary,
                         trailing: true, action: nil)
        header.addAction(UIAction { [weak self, weak header, weak content] _ in
            guard let header, let content else { return }
            content.isHidden.toggle()
            header.configuration?.image = UIImage(systemName: content.isHidden ? "chevron.down" : "chevron.up")
            self?.refreshConnection()
        }, for: .primaryActionTriggered)
        group.addArrangedSubview(header)
        group.addArrangedSubview(content)
        return header
    }

    private func address(_ title: String, _ value: String) -> UIButton {
        let button = row(title, icon: "doc.on.doc", color: Theme.textSecondary, trailing: true) { [weak self] in
            self?.copy(value)
        }
        button.configuration?.subtitle = value
        button.configuration?.subtitleLineBreakMode = .byCharWrapping
        button.accessibilityHint = "轻点复制"
        return button
    }

    private func row(_ title: String, icon: String, color: UIColor = Theme.accent,
                     trailing: Bool = false, action: (() -> Void)?) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.titleAlignment = .leading
        config.titleLineBreakMode = .byWordWrapping
        config.titlePadding = 4
        config.image = UIImage(systemName: icon)
        config.imagePlacement = trailing ? .trailing : .leading
        config.imagePadding = 12
        config.baseForegroundColor = Theme.textPrimary
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in color }
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.foregroundColor = Theme.textSecondary
            return attributes
        }
        config.contentInsets = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
        let button = UIButton(configuration: config)
        if let action { button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered) }
        button.contentHorizontalAlignment = trailing ? .fill : .leading
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        return button
    }

    @objc private func copyVersion(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { copy("\(versionName) (\(buildNumber))") }
    }

    private func copy(_ value: String) {
        UIPasteboard.general.string = value
        let toast = label("已复制", style: .callout, color: .white)
        toast.backgroundColor = .black.withAlphaComponent(0.8)
        toast.textAlignment = .center
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            toast.widthAnchor.constraint(equalToConstant: 100),
            toast.heightAnchor.constraint(equalToConstant: 42)
        ])
        UIAccessibility.post(notification: .announcement, argument: "已复制")
        UIView.animate(withDuration: 0.2, delay: 1, options: [], animations: { toast.alpha = 0 }) { _ in
            toast.removeFromSuperview()
        }
    }

    private func open(_ path: String) {
        guard let url = URL(string: "https://fsharechat.cn" + path) else { return }
        present(SFSafariViewController(url: url), animated: true)
    }
}
