// App/EmberTokens.swift
import UIKit

/// 「Ember Ribbon」设计系统的原始 Token，唯一来源是仓库根目录的 `DESIGN.md`。
///
/// 分两层使用：
/// - 这里只放**原始值**（色板、字号、圆角、间距、阴影），按设计稿命名；
/// - `Theme` 把它们映射成界面语义（背景、气泡、强调色……），业务代码只用 `Theme`。
///
/// 设计稿只定义了深色（暖黑舞台）。App 保留「浅色 / 深色 / 跟随系统」切换，
/// 浅色用同一套光谱推出的暖奶油色「Day」变体：底色、文字换成暖色系，
/// 金色和橙色压深一档保证在浅底上可读，色相与使用规则不变。
enum Ember {

    // MARK: - 色板

    /// 深色（设计稿原值）。
    enum Night {
        static let canvas = UIColor(emberHex: 0x0C0807)
        static let surface = UIColor(emberHex: 0x1B1311)
        static let surfaceHi = UIColor(emberHex: 0x2A1C18)
        static let text = UIColor(emberHex: 0xFFF3EA)
        static let secondary = UIColor(emberHex: 0xB39A8E)
        static let gold = UIColor(emberHex: 0xFFC56B)
        static let orange = UIColor(emberHex: 0xFF7A1A)
        static let coral = UIColor(emberHex: 0xFF4D5E)
        static let magenta = UIColor(emberHex: 0xE0348F)
        static let violet = UIColor(emberHex: 0x7A3BFF)
        /// 发丝线：英雄卡 10%、胶囊 8%、卡片 6%。
        static let hairline = UIColor.white.withAlphaComponent(0.08)
        static let glass = UIColor.white.withAlphaComponent(0.12)
        static let glassStroke = UIColor.white.withAlphaComponent(0.14)
        static let strandTrack = UIColor.white.withAlphaComponent(0.11)
        /// 暗金：金色约 22% 叠在 surface 上的实色，用于深色发送气泡。
        /// 比底栏选中块（12%）亮一档，与接收气泡 surface `#1B1311` 拉开明度，一眼可分。
        static let goldWash = UIColor(emberHex: 0x4D3A25)
    }

    /// 浅色 Day 变体：暖奶油底、可可色文字，光谱同序。
    enum Day {
        static let canvas = UIColor(emberHex: 0xFBF4EE)
        static let surface = UIColor(emberHex: 0xFFFFFF)
        static let surfaceHi = UIColor(emberHex: 0xF3E5DA)
        static let text = UIColor(emberHex: 0x2A1714)
        static let secondary = UIColor(emberHex: 0x8C6F63)
        static let gold = UIColor(emberHex: 0xC77A0A)
        static let orange = UIColor(emberHex: 0xEE6408)
        static let coral = UIColor(emberHex: 0xE5384A)
        static let magenta = UIColor(emberHex: 0xC92A7D)
        static let violet = UIColor(emberHex: 0x6B2FE8)
        static let hairline = UIColor(emberHex: 0x2A1714).withAlphaComponent(0.08)
        static let glass = UIColor(emberHex: 0x2A1714).withAlphaComponent(0.06)
        static let glassStroke = UIColor(emberHex: 0x2A1714).withAlphaComponent(0.10)
        static let strandTrack = UIColor(emberHex: 0x2A1714).withAlphaComponent(0.10)
    }

    /// 日夜自动切换的色板，按设计稿角色命名。
    enum Color {
        /// 唯一的背景色；也是金色 / 琥珀填充上的文字色。
        static let canvas = dynamic(Night.canvas, Day.canvas)
        /// 卡片、圆形图标按钮、未选中的 chip。
        static let surface = dynamic(Night.surface, Day.surface)
        /// 抬高一层：按下态、迷你播放器底。
        static let surfaceHi = dynamic(Night.surfaceHi, Day.surfaceHi)
        static let text = dynamic(Night.text, Day.text)
        static let secondary = dynamic(Night.secondary, Day.secondary)
        static let hairline = dynamic(Night.hairline, Day.hairline)
        static let glass = dynamic(Night.glass, Day.glass)
        static let glassStroke = dynamic(Night.glassStroke, Day.glassStroke)
        static let strandTrack = dynamic(Night.strandTrack, Day.strandTrack)

        /// 金色 = 状态：选中、进行中、在线、正向变化。
        static let gold = dynamic(Night.gold, Day.gold)
        /// 橙色 = 能量：提醒圆点、未读、按钮光晕。
        static let orange = dynamic(Night.orange, Day.orange)
        /// 珊瑚色 = 情感 / 需要注意：喜欢、失败、危险操作（不用红色）。
        static let coral = dynamic(Night.coral, Day.coral)
        static let magenta = dynamic(Night.magenta, Day.magenta)
        static let violet = dynamic(Night.violet, Day.violet)

        /// 金色 / 琥珀填充上的文字（暖黑，日夜相同）。
        static let onAmber = Night.canvas
        /// 丝带上的正文降到 72–74%。
        static let textOnRibbon = Night.text.withAlphaComponent(0.74)

        private static func dynamic(_ night: UIColor, _ day: UIColor) -> UIColor {
            UIColor { $0.userInterfaceStyle == .light ? day : night }
        }
    }

    /// 熔岩光谱，永远按 violet → magenta → coral → orange → gold 的顺序；
    /// 每条丝带都必须包含 violet 与 magenta。丝带本身只在深色舞台上画，
    /// 浅色模式下同样使用深色原值（丝带是「发光体」，不随日夜变暗）。
    static let spectrum: [UIColor] = [Night.violet, Night.magenta, Night.coral, Night.orange, Night.gold]

    /// 主按钮琥珀渐变：gold → orange（对角线）。
    static let amberGradient: [UIColor] = [Night.gold, Night.orange]

    // MARK: - 字体

    /// 全部使用 SF Pro Rounded。具名内容用 800，描述性内容用 500–600。
    struct TextStyle {
        let size: CGFloat
        let weight: UIFont.Weight
        let tracking: CGFloat

        var font: UIFont { .rounded(ofSize: size, weight: weight) }

        /// 带字距的属性，供需要 tracking 的标题 / eyebrow 使用。
        func attributes(color: UIColor) -> [NSAttributedString.Key: Any] {
            [.font: font, .foregroundColor: color, .kern: tracking]
        }
    }

    enum Typography {
        static let figure = TextStyle(size: 56, weight: .heavy, tracking: -1.6)
        static let display = TextStyle(size: 38, weight: .heavy, tracking: -0.8)
        static let title = TextStyle(size: 26, weight: .heavy, tracking: -0.5)
        static let section = TextStyle(size: 21, weight: .heavy, tracking: 0)
        static let button = TextStyle(size: 16, weight: .bold, tracking: 0)
        static let rowTitle = TextStyle(size: 15.5, weight: .bold, tracking: 0)
        static let chip = TextStyle(size: 13.5, weight: .bold, tracking: 0)
        static let meta = TextStyle(size: 12.5, weight: .medium, tracking: 0)
        static let eyebrow = TextStyle(size: 11, weight: .bold, tracking: 1.4)
        static let tab = TextStyle(size: 10.5, weight: .semibold, tracking: 0)
    }

    // MARK: - 圆角

    enum Radius {
        static let artRow: CGFloat = 14
        static let tile: CGFloat = 18
        static let miniPlayer: CGFloat = 20
        static let statTile: CGFloat = 22
        static let card: CGFloat = 30
        static let hero: CGFloat = 34
    }

    // MARK: - 间距

    enum Spacing {
        static let margin: CGFloat = 16
        static let heroPadding: CGFloat = 18
        static let tileGap: CGFloat = 8
        static let rowGap: CGFloat = 12
        static let sectionTop: CGFloat = 24
        static let sectionBottom: CGFloat = 12
        static let chipHeight: CGFloat = 36
        static let buttonHeight: CGFloat = 46
        static let strandHeight: CGFloat = 12
        static let scrubberHeight: CGFloat = 26
        static let meterHeight: CGFloat = 14
    }

    // MARK: - 尺寸

    enum Size {
        static let heroHeight: CGFloat = 336
        static let rowArt: CGFloat = 54
        static let glassIcon: CGFloat = 46
        static let glassEllipsis: CGFloat = 34
        static let playDisc: CGFloat = 76
    }

    // MARK: - 阴影 / 动效

    enum Shadow {
        /// 琥珀按钮的橙色光晕：orange 55% / r16 / y6。
        static func applyAmberGlow(to layer: CALayer) {
            layer.shadowColor = Night.orange.cgColor
            layer.shadowOpacity = 0.55
            layer.shadowRadius = 16
            layer.shadowOffset = CGSize(width: 0, height: 6)
        }
    }

    enum Motion {
        /// 按下缩放。
        static let pressedScale: CGFloat = 0.97
    }
}

extension UIFont {
    /// SF Pro Rounded；系统不支持圆体时回退普通系统字体。
    static func rounded(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    /// 动态字体版本：保留用户的字号偏好，字形换成圆体。
    static func roundedPreferred(forTextStyle style: UIFont.TextStyle, weight: UIFont.Weight? = nil) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        var descriptor = base.fontDescriptor
        if let weight {
            descriptor = descriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        }
        guard let rounded = descriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: rounded, size: 0)
    }

    /// 等宽数字（时间、百分比、计数）。
    var monospacedDigits: UIFont {
        let descriptor = fontDescriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]],
        ])
        return UIFont(descriptor: descriptor, size: 0)
    }
}

extension UIColor {
    convenience init(emberHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
