// App/ConversationListCell.swift
import UIKit
import IMKit

final class ConversationListCell: UITableViewCell {
    static let reuseIdentifier = "ConversationListCell"

    private let avatarImageView = AvatarImageView(loader: AvatarLoader.shared)
    private let nameLabel = UILabel()
    private let timestampLabel = UILabel()
    private let previewLabel = UILabel()
    private let unreadBadge = BadgeLabel()
    /// 免打扰会话有未读时，头像右上角的红点（同微信），代替数字角标。
    private let unreadDot = UIView()
    /// 免打扰图标固定 14pt：比预览文字行高小，显示 / 隐藏时不改变行高。
    private let muteIcon = UIImageView(image: UIImage(systemName: "bell.slash.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
    private let sendFailureIcon = UIImageView(image: UIImage(systemName: "exclamationmark.circle.fill"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.backgroundPrimary
        let pressed = UIView()
        pressed.backgroundColor = Theme.backgroundTertiary
        pressed.layer.cornerRadius = Ember.Radius.tile
        pressed.layer.cornerCurve = .continuous
        selectedBackgroundView = PressedBackgroundView(content: pressed)
        layoutViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func layoutViews() {
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = Ember.Typography.rowTitle.font
        nameLabel.textColor = Theme.textPrimary

        timestampLabel.font = Ember.Typography.meta.font.monospacedDigits
        timestampLabel.textColor = Theme.conversationMeta
        timestampLabel.setContentHuggingPriority(.required, for: .horizontal)

        previewLabel.font = Ember.Typography.meta.font.withSize(13.5)
        // 预览比会话名称弱一级，时间与免打扰图标再弱一级。
        previewLabel.textColor = Theme.conversationPreview
        previewLabel.numberOfLines = 1

        unreadBadge.font = UIFont.rounded(ofSize: 12, weight: .heavy).monospacedDigits
        unreadBadge.textColor = Theme.badgeText
        unreadBadge.backgroundColor = Theme.badge
        unreadBadge.textAlignment = .center
        unreadBadge.layer.cornerRadius = 9
        unreadBadge.clipsToBounds = true
        unreadBadge.setContentHuggingPriority(.required, for: .horizontal)

        muteIcon.tintColor = Theme.conversationMeta
        muteIcon.contentMode = .scaleAspectFit
        muteIcon.setContentHuggingPriority(.required, for: .horizontal)

        // 最后一条消息发送失败：预览文字左侧的红色感叹号（微信风格）。
        sendFailureIcon.tintColor = Theme.destructive
        sendFailureIcon.contentMode = .scaleAspectFit
        sendFailureIcon.setContentHuggingPriority(.required, for: .horizontal)
        sendFailureIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [nameLabel, timestampLabel])
        topRow.axis = .horizontal
        topRow.spacing = Theme.standardSpacing

        // 预览文字过长时由它被截断，免打扰图标与未读角标始终完整显示。
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        muteIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        unreadBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let bottomRow = UIStackView(arrangedSubviews: [sendFailureIcon, previewLabel, muteIcon, unreadBadge])
        bottomRow.axis = .horizontal
        bottomRow.spacing = 6
        bottomRow.alignment = .center

        let textStack = UIStackView(arrangedSubviews: [topRow, bottomRow])
        textStack.axis = .vertical
        textStack.spacing = 4

        let rowStack = UIStackView(arrangedSubviews: [avatarImageView, textStack])
        rowStack.axis = .horizontal
        rowStack.spacing = Theme.standardSpacing
        rowStack.alignment = .center
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rowStack)

        unreadDot.backgroundColor = Theme.badge
        unreadDot.layer.cornerRadius = 5
        unreadDot.isHidden = true
        unreadDot.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(unreadDot)

        NSLayoutConstraint.activate([
            avatarImageView.widthAnchor.constraint(equalToConstant: Ember.Size.rowArt),
            avatarImageView.heightAnchor.constraint(equalToConstant: Ember.Size.rowArt),
            sendFailureIcon.widthAnchor.constraint(equalToConstant: 16),
            sendFailureIcon.heightAnchor.constraint(equalToConstant: 16),
            unreadBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            unreadBadge.heightAnchor.constraint(equalToConstant: 18),
            unreadDot.widthAnchor.constraint(equalToConstant: 10),
            unreadDot.heightAnchor.constraint(equalToConstant: 10),
            unreadDot.centerXAnchor.constraint(equalTo: avatarImageView.trailingAnchor, constant: -2),
            unreadDot.centerYAnchor.constraint(equalTo: avatarImageView.topAnchor, constant: 2),
            muteIcon.widthAnchor.constraint(equalToConstant: 14),
            muteIcon.heightAnchor.constraint(equalToConstant: 14),
            // 第二行固定高度：免打扰图标、未读角标、失败图标出现与否都不改变行高，
            // 名称所在的第一行就不会因重新居中而跳动。
            bottomRow.heightAnchor.constraint(equalToConstant: 18),
            rowStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            rowStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            // 没有分割线：行与行之间靠 12pt 留白区分（上下各 6pt）。
            rowStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Ember.Spacing.rowGap / 2),
            rowStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Ember.Spacing.rowGap / 2),
        ])
    }

    func configure(with row: ConversationRow) {
        avatarImageView.setAvatar(urlString: row.avatarURL, displayName: row.displayName)
        nameLabel.text = row.displayName
        timestampLabel.text = Self.formattedTimestamp(row.timestamp)

        if row.hasUnreadMention {
            let preview = NSMutableAttributedString(
                string: "[有人@我] ",
                attributes: [.foregroundColor: Theme.orange,
                             .font: UIFont.rounded(ofSize: 13.5, weight: .bold)])
            preview.append(NSAttributedString(
                string: row.previewText,
                attributes: [.foregroundColor: Theme.conversationPreview]))
            previewLabel.attributedText = preview
        } else {
            previewLabel.attributedText = nil
            previewLabel.text = row.previewText
        }
        sendFailureIcon.isHidden = row.lastMessageStatus != .sendFailure

        // 置顶会话整行用抬高一层的底色区分。
        backgroundColor = row.isTop ? Theme.backgroundTertiary : Theme.backgroundPrimary
        muteIcon.isHidden = !row.isMuted
        unreadDot.isHidden = !(row.isMuted && row.unreadCount > 0)
        if row.unreadCount > 0 && !row.isMuted {
            unreadBadge.text = row.unreadCount > 99 ? "99+" : "\(row.unreadCount)"
            unreadBadge.isHidden = false
        } else {
            unreadBadge.isHidden = true
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "EEEE"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "yyyy/M/d"
        return f
    }()

    /// 按下态：左右各缩进 8pt 的圆角块，而不是整行铺满。
    private final class PressedBackgroundView: UIView {
        init(content: UIView) {
            super.init(frame: .zero)
            content.translatesAutoresizingMaskIntoConstraints = false
            addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                content.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    }

    /// 未读数胶囊角标：在文字宽度上补两侧内边距，保证多位数不贴边、
    /// 单位数配合外部的 18pt 最小宽/高约束成正圆且数字居中。
    private final class BadgeLabel: UILabel {
        override var intrinsicContentSize: CGSize {
            var size = super.intrinsicContentSize
            size.width += 10
            return size
        }
    }

    private static func formattedTimestamp(_ millis: Int64) -> String {
        guard millis > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        let calendar = Calendar.current
        let now = Date()
        if calendar.isDateInToday(date) {
            return timeFormatter.string(from: date)
        } else if calendar.isDateInYesterday(date) {
            return "昨天"
        } else if let daysAgo = calendar.dateComponents([.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)).day, daysAgo < 7 {
            return weekdayFormatter.string(from: date)
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return shortDateFormatter.string(from: date)
        } else {
            return fullDateFormatter.string(from: date)
        }
    }
}
