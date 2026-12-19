import UIKit

/// 列表行按下时的高亮背景：左右内缩 8pt、上下 2pt 的圆角块，颜色为主题色按压色
/// （`Theme.pressedFill`）。会话列表、朋友列表共用，用作 `selectedBackgroundView`。
final class PressedRowBackgroundView: UIView {
    init() {
        super.init(frame: .zero)
        let fill = UIView()
        fill.backgroundColor = Theme.pressedFill
        fill.layer.cornerRadius = Ember.Radius.tile
        fill.layer.cornerCurve = .continuous
        fill.isUserInteractionEnabled = false
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            fill.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// 只靠点击手势响应的整行视图（如朋友列表顶部的「新的朋友」「群聊」）：
/// 按下时显示与列表行一致的高亮，松开或手势识别后淡出。
class PressableRowView: UIView {
    private let pressedBackground = PressedRowBackgroundView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pressedBackground.alpha = 0
        pressedBackground.isUserInteractionEnabled = false
        pressedBackground.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pressedBackground)
        NSLayoutConstraint.activate([
            pressedBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            pressedBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            pressedBackground.topAnchor.constraint(equalTo: topAnchor),
            pressedBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        // 子类后加的内容都要在高亮之上
        if subview !== pressedBackground { sendSubviewToBack(pressedBackground) }
    }

    // 点击由 tap 手势处理；touches 只用来做按下 / 松开的视觉反馈。
    // 手势识别成功会取消触摸（touchesCancelled），同样淡出。
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        setPressed(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        setPressed(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        setPressed(false)
    }

    private func setPressed(_ pressed: Bool) {
        UIView.animate(withDuration: pressed ? 0 : 0.3, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.pressedBackground.alpha = pressed ? 1 : 0
        }
    }
}

/// 分组表格（`insetGrouped`）里的行：保留系统分组卡片的底色和圆角，
/// 只把按下 / 选中时的系统灰色换成主题色按压色，与设置页的卡片行一致。
class ThemedPressTableViewCell: UITableViewCell {
    override func updateConfiguration(using state: UICellConfigurationState) {
        let base = UIBackgroundConfiguration.listGroupedCell()
        var background = base.updated(for: state)
        if state.isHighlighted || state.isSelected {
            let baseColor = base.backgroundColor ?? .secondarySystemGroupedBackground
            background.backgroundColor = Theme.pressed(over: baseColor)
        }
        backgroundConfiguration = background
    }
}
