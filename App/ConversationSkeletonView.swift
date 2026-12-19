import UIKit

/// 首次登录拉取首屏期间铺满会话列表的骨架屏：按 `ConversationListCell` 的尺寸画出
/// 头像、名称、时间、预览的灰色占位，行数随高度铺满；一道高光从左往右扫过整屏。
///
/// 所有占位合成一条路径：底色一层，上面盖一层渐变高光，用同一条路径做遮罩，
/// 所以整屏的高光是同步的一道，而不是每条灰条各扫各的。
/// 开启「减弱动态效果」时不扫光，只做明暗呼吸。
final class ConversationSkeletonView: UIView {
    // 与 ConversationListCell 一致：头像 54，上下各留 rowGap / 2，左右 16
    private static let avatarSize = Ember.Size.rowArt
    private static let rowHeight = Ember.Size.rowArt + Ember.Spacing.rowGap
    private static let horizontalInset: CGFloat = 16
    private static let nameWidths: [CGFloat] = [0.38, 0.52, 0.30, 0.46, 0.34, 0.56, 0.42]
    private static let previewWidths: [CGFloat] = [0.78, 0.62, 0.86, 0.70, 0.58, 0.82, 0.66]

    // 浅色模式下 surfaceHi 和背景太接近，占位条看不清，改用正文色叠加低透明度
    private static let baseColor = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.13)
            : UIColor(red: 0x2A / 255.0, green: 0x17 / 255.0, blue: 0x14 / 255.0, alpha: 0.13)
    }
    private static let shineColor = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.white.withAlphaComponent(0.45)
    }

    private let baseLayer = CAShapeLayer()
    private let shimmerLayer = CAGradientLayer()
    private let shimmerMask = CAShapeLayer()
    private var lastLayoutSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "正在加载会话"
        accessibilityTraits = .updatesFrequently

        layer.addSublayer(baseLayer)
        shimmerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmerLayer.mask = shimmerMask
        layer.addSublayer(shimmerLayer)
        applyColors()

        NotificationCenter.default.addObserver(self, selector: #selector(restartAnimation),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(restartAnimation),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        let path = Self.placeholderPath(in: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseLayer.frame = bounds
        baseLayer.path = path
        shimmerLayer.frame = bounds
        shimmerMask.frame = bounds
        shimmerMask.path = path
        CATransaction.commit()
        restartAnimation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restartAnimation()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyColors()
        }
    }

    private func applyColors() {
        let base = Self.baseColor.resolvedColor(with: traitCollection)
        let shine = Self.shineColor.resolvedColor(with: traitCollection)
        baseLayer.fillColor = base.cgColor
        shimmerLayer.colors = [shine.withAlphaComponent(0).cgColor, shine.cgColor, shine.withAlphaComponent(0).cgColor]
    }

    @objc private func restartAnimation() {
        baseLayer.removeAllAnimations()
        shimmerLayer.removeAllAnimations()
        guard window != nil, bounds.width > 0 else { return }

        if UIAccessibility.isReduceMotionEnabled {
            shimmerLayer.isHidden = true
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.55
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.isRemovedOnCompletion = false
            baseLayer.add(pulse, forKey: "pulse")
            return
        }

        shimmerLayer.isHidden = false
        // 高光带占宽度的三成，从左侧外面扫到右侧外面
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.6, -0.3, 0.0]
        sweep.toValue = [1.0, 1.3, 1.6]
        sweep.duration = 1.4
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.isRemovedOnCompletion = false
        shimmerLayer.add(sweep, forKey: "shimmer")
    }

    private static func placeholderPath(in bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        let width = bounds.width
        let inset = horizontalInset
        let textX = inset + avatarSize + Theme.standardSpacing
        let timeWidth: CGFloat = 40
        let nameAvailable = max(0, width - textX - inset - timeWidth - Theme.standardSpacing)
        let previewAvailable = max(0, width - textX - inset)

        var index = 0
        var top: CGFloat = 0
        while top < bounds.height {
            let centerY = top + rowHeight / 2
            path.addEllipse(in: CGRect(x: inset, y: centerY - avatarSize / 2, width: avatarSize, height: avatarSize))

            let nameWidth = nameAvailable * nameWidths[index % nameWidths.count]
            path.addRoundedRect(in: CGRect(x: textX, y: centerY - 16, width: nameWidth, height: 14),
                                cornerWidth: 5, cornerHeight: 5)
            path.addRoundedRect(in: CGRect(x: width - inset - timeWidth, y: centerY - 15, width: timeWidth, height: 12),
                                cornerWidth: 5, cornerHeight: 5)
            let previewWidth = previewAvailable * previewWidths[index % previewWidths.count]
            path.addRoundedRect(in: CGRect(x: textX, y: centerY + 5, width: previewWidth, height: 12),
                                cornerWidth: 5, cornerHeight: 5)

            top += rowHeight
            index += 1
        }
        return path
    }
}
