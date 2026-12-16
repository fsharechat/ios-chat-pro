import UIKit
import IMKit

struct LocationBubbleData: Equatable {
    let thumbnail: Data?
    let title: String
    let isOutgoing: Bool
    let senderDisplayName: String?
    let senderAvatarURL: String?

    init(thumbnail: Data?, title: String, isOutgoing: Bool,
         senderDisplayName: String? = nil, senderAvatarURL: String? = nil) {
        self.thumbnail = thumbnail
        self.title = title
        self.isOutgoing = isOutgoing
        self.senderDisplayName = senderDisplayName
        self.senderAvatarURL = senderAvatarURL
    }
}

final class LocationMessageCell: UITableViewCell {
    static let reuseIdentifier = "LocationMessageCell"

    private let mapImageView = UIImageView()
    private let titleLabel = UILabel()
    private let bubbleStack = UIStackView()
    private let bubbleColumn = UIStackView()
    private let rowStack = UIStackView()
    private let spacer = UIView()
    private let senderNameLabel = UILabel()
    private let senderAvatarImageView = AvatarImageView(loader: AvatarLoader.shared)

    var onTapped: (() -> Void)?
    /// 群聊里长按对方头像 → 会话页在输入框插入 @；自己发的消息不绑定。
    var onAvatarLongPressed: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        layoutViews()
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        bubbleStack.addGestureRecognizer(tap)
        bubbleStack.isUserInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTapped = nil
        onAvatarLongPressed = nil
        mapImageView.image = nil
        titleLabel.text = nil
    }

    private func layoutViews() {
        mapImageView.contentMode = .scaleAspectFill
        mapImageView.clipsToBounds = true
        mapImageView.layer.cornerRadius = 8
        mapImageView.backgroundColor = Theme.backgroundTertiary
        mapImageView.tintColor = Theme.textSecondary
        mapImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mapImageView.widthAnchor.constraint(equalToConstant: 200),
            mapImageView.heightAnchor.constraint(equalToConstant: 120),
        ])

        titleLabel.font = .rounded(ofSize: 13)
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail

        bubbleStack.axis = .vertical
        bubbleStack.spacing = 6
        bubbleStack.layer.cornerRadius = 12
        bubbleStack.clipsToBounds = true
        bubbleStack.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        bubbleStack.isLayoutMarginsRelativeArrangement = true
        bubbleStack.addArrangedSubview(mapImageView)
        bubbleStack.addArrangedSubview(titleLabel)

        senderNameLabel.font = .rounded(ofSize: 11)
        senderNameLabel.textColor = Theme.textSecondary
        senderAvatarImageView.isUserInteractionEnabled = true
        let avatarPress = UILongPressGestureRecognizer(target: self, action: #selector(avatarLongPressed(_:)))
        // 比表格整行长按菜单手势（默认 0.5s）先识别，长按头像走 @ 而非弹菜单
        avatarPress.minimumPressDuration = 0.4
        senderAvatarImageView.addGestureRecognizer(avatarPress)
        senderAvatarImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            senderAvatarImageView.widthAnchor.constraint(equalToConstant: 36),
            senderAvatarImageView.heightAnchor.constraint(equalToConstant: 36),
        ])

        bubbleColumn.axis = .vertical
        bubbleColumn.spacing = 4
        bubbleColumn.addArrangedSubview(senderNameLabel)
        bubbleColumn.addArrangedSubview(bubbleStack)

        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rowStack.axis = .horizontal
        // 头像与气泡顶部对齐(微信风格),同 TextMessageCell。
        rowStack.alignment = .top
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            rowStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            rowStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            rowStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
        ])
    }

    func configure(with data: LocationBubbleData) {
        titleLabel.text = data.title
        titleLabel.textColor = data.isOutgoing ? Theme.textOnOutgoingBubble : Theme.textPrimary

        if let thumbData = data.thumbnail, let img = DecodedImageCache.thumbnail(from: thumbData) {
            mapImageView.image = img
        } else {
            mapImageView.image = UIImage(systemName: "mappin.and.ellipse")
        }

        rowStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        senderNameLabel.isHidden = data.senderDisplayName == nil

        if data.isOutgoing {
            bubbleStack.backgroundColor = Theme.outgoingBubble
            rowStack.addArrangedSubview(spacer)
            rowStack.addArrangedSubview(bubbleColumn)
        } else {
            bubbleStack.backgroundColor = Theme.incomingBubble
            senderNameLabel.text = data.senderDisplayName
            rowStack.addArrangedSubview(senderAvatarImageView)
            rowStack.addArrangedSubview(bubbleColumn)
            rowStack.addArrangedSubview(spacer)
            senderAvatarImageView.setAvatar(urlString: data.senderAvatarURL, displayName: data.senderDisplayName ?? "")
        }
    }

    @objc private func handleTap() { onTapped?() }
    @objc private func avatarLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onAvatarLongPressed?()
    }
}
