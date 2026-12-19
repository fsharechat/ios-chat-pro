// App/PlusMenuView.swift
import UIKit

/// WeChat-style popup menu: a rounded card with icon+title rows, dismissed by
/// tapping anywhere outside. Two anchoring modes:
/// - `show(in:items:)` pins the card below the nav-bar "+" button (top-right);
/// - `show(in:anchorRect:items:)` pops the card next to a long-pressed row.
/// Shown over the navigation controller's view so it floats above the content.
final class PlusMenuView: UIView {
    struct Item {
        let symbolName: String
        let title: String
        let isDestructive: Bool
        let handler: () -> Void

        init(symbolName: String, title: String, isDestructive: Bool = false, handler: @escaping () -> Void) {
            self.symbolName = symbolName
            self.title = title
            self.isDestructive = isDestructive
            self.handler = handler
        }
    }

    private let card = UIView()
    /// 承载各行并按卡片圆角裁切：按压高亮铺满整行，首尾两行的角跟着卡片圆角走。
    /// 阴影留在外层 card 上，所以不能直接裁 card。
    private let cardContent = UIView()
    private var items: [Item] = []
    private var isDismissing = false
    private var isCardHidden = false

    /// 菜单以任何方式关闭（点选项、点空白、`dismiss()`）后回调；点选项时在选项处理之后。
    var onDismiss: (() -> Void)?
    /// 返回 true 的触摸点（窗口坐标）不被遮罩拦截，落到下面的视图上——
    /// 选字状态下列表区域要能照常滑动、拖选区手柄。
    var touchPassthrough: ((CGPoint) -> Bool)?

    private static let cardWidth: CGFloat = 160
    private static let rowHeight: CGFloat = 52
    private static let margin: CGFloat = 8

    @discardableResult
    static func show(in hostView: UIView, items: [Item]) -> PlusMenuView {
        let frame = CGRect(
            x: hostView.bounds.width - cardWidth - margin,
            y: hostView.safeAreaInsets.top + 6,
            width: cardWidth,
            height: rowHeight * CGFloat(items.count)
        )
        return show(in: hostView, items: items, cardFrame: frame, animationAnchor: CGPoint(x: 1, y: 0))
    }

    /// Pops the card near `anchorRect` (in `hostView` coordinates): below it when
    /// there is room, otherwise above, horizontally centered on it and clamped
    /// to the host bounds.
    @discardableResult
    static func show(in hostView: UIView, anchorRect: CGRect, items: [Item]) -> PlusMenuView {
        let (frame, anchor) = cardPlacement(in: hostView, anchorRect: anchorRect, itemCount: items.count)
        return show(in: hostView, items: items, cardFrame: frame, animationAnchor: anchor)
    }

    private static func cardPlacement(in hostView: UIView, anchorRect: CGRect, itemCount: Int) -> (frame: CGRect, anchor: CGPoint) {
        let height = rowHeight * CGFloat(itemCount)
        let x = min(max(anchorRect.midX - cardWidth / 2, margin), hostView.bounds.width - cardWidth - margin)

        let maxY = hostView.bounds.height - hostView.safeAreaInsets.bottom - margin
        let minY = hostView.safeAreaInsets.top + margin
        let below = anchorRect.maxY + margin
        let showsBelow = below + height <= maxY
        let y = showsBelow ? below : max(anchorRect.minY - margin - height, minY)

        let frame = CGRect(x: x, y: y, width: cardWidth, height: height)
        let anchorX = min(max((anchorRect.midX - frame.minX) / cardWidth, 0), 1)
        return (frame, CGPoint(x: anchorX, y: showsBelow ? 0 : 1))
    }

    private static func show(in hostView: UIView, items: [Item], cardFrame: CGRect, animationAnchor: CGPoint) -> PlusMenuView {
        let menu = PlusMenuView(frame: hostView.bounds)
        menu.items = items
        menu.buildCard(frame: cardFrame)
        hostView.addSubview(menu)
        menu.animateIn(anchor: animationAnchor)
        return menu
    }

    func dismiss() {
        animateOut()
    }

    /// 拖选区手柄或滑动列表时先藏起卡片，停下后按新选区重新定位再显示。
    func setCardHidden(_ hidden: Bool) {
        isCardHidden = hidden
        UIView.animate(withDuration: 0.12) { self.card.alpha = hidden ? 0 : 1 }
    }

    func reposition(anchorRect: CGRect) {
        guard let hostView = superview else { return }
        let (frame, anchor) = Self.cardPlacement(in: hostView, anchorRect: anchorRect, itemCount: items.count)
        card.layer.anchorPoint = anchor
        card.frame = frame
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let onCard = !isCardHidden && card.frame.contains(point)
        if !onCard, let touchPassthrough, touchPassthrough(convert(point, to: nil)) { return nil }
        return super.hitTest(point, with: event)
    }

    private func buildCard(frame cardFrame: CGRect) {
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear

        card.backgroundColor = Theme.popupCard
        card.layer.cornerRadius = Theme.cardCornerRadius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Ember.Night.hairline.cgColor
        card.layer.shadowColor = Ember.Night.canvas.cgColor
        card.layer.shadowOpacity = 0.45
        card.layer.shadowRadius = 16
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.frame = cardFrame
        addSubview(card)

        cardContent.frame = card.bounds
        cardContent.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cardContent.layer.cornerRadius = Theme.cardCornerRadius
        cardContent.layer.cornerCurve = .continuous
        cardContent.clipsToBounds = true
        card.addSubview(cardContent)

        for (index, item) in items.enumerated() {
            let row = makeRow(item: item, index: index)
            row.frame = CGRect(x: 0, y: Self.rowHeight * CGFloat(index), width: Self.cardWidth, height: Self.rowHeight)
            cardContent.addSubview(row)

        }

        let backdropTap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        // 卡片上的触摸不交给这个手势：选项行是自定义 UIControl，不像 UIButton 那样有系统特殊处理，
        // 父视图的点击手势一识别就会取消选项的触摸，选项点了没反应、菜单也不关
        backdropTap.delegate = self
        addGestureRecognizer(backdropTap)
    }

    private func makeRow(item: Item, index: Int) -> UIControl {
        // 不用 UIButton：系统按钮的按下效果只作用于自己的标题和图片，
        // 对后加的图标、文字子视图不生效，按下去没有任何反馈
        let row = MenuRowControl()
        row.tag = index
        let tint = item.isDestructive ? Theme.destructive : Theme.textPrimary

        let icon = UIImageView(image: UIImage(systemName: item.symbolName))
        icon.tintColor = tint
        icon.contentMode = .scaleAspectFit
        icon.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = item.title
        label.font = Ember.Typography.rowTitle.font
        label.textColor = tint
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(icon)
        row.addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
        return row
    }

    @objc private func rowTapped(_ sender: UIControl) {
        guard !isDismissing else { return }
        let handler = items[sender.tag].handler
        // 松手后保留高亮一小会儿再收起，让人看清点的是哪一项
        (sender as? MenuRowControl)?.holdHighlight()
        UISelectionFeedbackGenerator().selectionChanged()
        card.isUserInteractionEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.selectionHoldDuration) { [weak self] in
            self?.animateOut { handler() }
        }
    }

    private static let selectionHoldDuration: TimeInterval = 0.12

    @objc private func backdropTapped(_ recognizer: UITapGestureRecognizer) {
        guard !card.frame.contains(recognizer.location(in: self)) else { return }
        animateOut()
    }

    private func animateIn(anchor: CGPoint) {
        // Scale up from the corner nearest the anchor, like WeChat.
        let target = card.frame
        card.layer.anchorPoint = anchor
        card.frame = target
        card.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
        card.alpha = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.card.transform = .identity
            self.card.alpha = 1
        }
    }

    private func animateOut(completion: (() -> Void)? = nil) {
        guard !isDismissing else { return }
        isDismissing = true
        UIView.animate(withDuration: 0.15, animations: {
            self.card.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            self.card.alpha = 0
        }, completion: { _ in
            self.removeFromSuperview()
            completion?()
            self.onDismiss?()
        })
    }
}

extension PlusMenuView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        isCardHidden || !card.frame.contains(touch.location(in: self))
    }
}

/// 菜单的一行：按下时整行显示主题色高亮（与 Android 一致），松手后可由菜单保持高亮直到收起。
private final class MenuRowControl: UIControl {
    private let highlightView = UIView()
    private var isHeld = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlightView.backgroundColor = Theme.pressedFill
        highlightView.alpha = 0
        highlightView.isUserInteractionEnabled = false
        addSubview(highlightView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightView.frame = bounds
        sendSubviewToBack(highlightView)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight(animated: !isHighlighted) }
    }

    func holdHighlight() {
        isHeld = true
        updateHighlight(animated: false)
    }

    private func updateHighlight(animated: Bool) {
        let visible = isHighlighted || isHeld
        let apply = { self.highlightView.alpha = visible ? 1 : 0 }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }
}
