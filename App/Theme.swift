import UIKit

/// 界面语义色与全局外观，全部映射自 `Ember`（`EmberTokens.swift`，来源 `DESIGN.md`）。
/// 业务代码只用这里的语义名，不直接写色值。
///
/// 规则摘要（详见 DESIGN.md §2 / §6）：
/// - 暖黑 `canvas` 是唯一背景；卡片用 `surface`，按下 / 抬高用 `surfaceHi`。
/// - 金色只表示「选中 / 进行中 / 在线」；橙色表示提醒与能量；珊瑚色表示失败、
///   危险操作与喜欢。不使用红、绿、蓝表达状态。
/// - 除琥珀主按钮外不做渐变填充；装饰线一律用丝带 strand（`RibbonStrandView`）。
public enum Theme {
    // MARK: - 背景

    public static let backgroundPrimary = Ember.Color.canvas
    /// 设计稿只有一个背景色：列表、设置页底色同样是 canvas。
    public static let backgroundSecondary = Ember.Color.canvas
    /// 抬高一层：按下态、置顶、占位底。
    public static let backgroundTertiary = Ember.Color.surfaceHi
    /// 卡片 / 弹出菜单 / 弹框。
    public static let popupCard = Ember.Color.surface
    /// 弹出菜单、面板选项按下时的高亮底色：主题色（金）叠加低透明度，与 Android 的按压色一致
    /// （Android 用 ember_surface_hi，浅色 #F3E5DA；金色 15% 叠在白色卡片上约 #F6E8D6）
    public static let pressedFill = UIColor { trait in
        Ember.Color.gold.resolvedColor(with: trait)
            .withAlphaComponent(trait.userInterfaceStyle == .dark ? 0.14 : 0.15)
    }

    /// 把 `pressedFill` 叠在不透明底色上得到的不透明颜色，用于直接替换控件背景色
    public static func pressed(over base: UIColor) -> UIColor {
        UIColor { trait in
            var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            var (fr, fg, fb, fa): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            base.resolvedColor(with: trait).getRed(&br, green: &bg, blue: &bb, alpha: &ba)
            pressedFill.resolvedColor(with: trait).getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
            return UIColor(red: br + (fr - br) * fa, green: bg + (fg - bg) * fa,
                           blue: bb + (fb - bb) * fa, alpha: ba)
        }
    }
    public static let surface = Ember.Color.surface

    // MARK: - 文字

    public static let textPrimary = Ember.Color.text
    public static let textSecondary = Ember.Color.secondary
    public static let textOnAccent = Ember.Color.onAmber
    public static let separator = Ember.Color.hairline

    // MARK: - 强调色

    /// 金色：选中、开关、勾选、主按钮。
    public static let accent = Ember.Color.gold
    public static let gold = Ember.Color.gold
    public static let orange = Ember.Color.orange
    public static let coral = Ember.Color.coral
    public static let violet = Ember.Color.violet
    public static let magenta = Ember.Color.magenta
    /// 危险操作（删除、退出、挂断），取代系统红。
    public static let destructive = Ember.Color.coral
    /// 未读角标、提醒圆点：保持红底白字，与 Android 一致（浅色 #FA5151，深色 #FF6961）。
    public static let badge = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(emberHex: 0xFF6961) : UIColor(emberHex: 0xFA5151)
    }
    /// 未读角标上的数字。
    public static let badgeText = UIColor.white

    /// 会话列表文字层次（与 Android conv_list_* 一致）：预览中灰，时间与免打扰图标浅灰。
    public static let conversationPreview = UIColor { traits in
        UIColor(emberHex: traits.userInterfaceStyle == .dark ? 0x8A8A8A : 0x999999)
    }
    public static let conversationMeta = UIColor { traits in
        UIColor(emberHex: traits.userInterfaceStyle == .dark ? 0x666666 : 0xB2B2B2)
    }
    /// 实色链接元素（定位点、图标底色）。
    public static let link = Ember.Color.orange

    // MARK: - 消息气泡

    public static let incomingBubble = Ember.Color.surface
    /// 发送气泡：深色模式用暗金（与底栏选中块同色）配奶油白正文，
    /// 浅色模式用浅金配暖黑正文。
    public static let outgoingBubble = UIColor { traits in
        traits.userInterfaceStyle == .dark ? Ember.Night.goldWash : UIColor(emberHex: 0xFFD596)
    }
    public static let textOnOutgoingBubble = UIColor { traits in
        traits.userInterfaceStyle == .dark ? Ember.Night.text : Ember.Night.canvas
    }
    /// 发送气泡上的链接：深色下与接收气泡一致用橙色，浅色下用深棕。
    public static let linkOnOutgoingBubble = UIColor { traits in
        traits.userInterfaceStyle == .dark ? Ember.Night.orange : UIColor(emberHex: 0x7A2E00)
    }
    public static let linkUnderlineOnOutgoingBubble = UIColor { traits in
        linkOnOutgoingBubble.resolvedColor(with: traits).withAlphaComponent(0.6)
    }
    /// 接收气泡上的链接：橙色，深浅色都与正文清楚区分。
    public static let messageLink = Ember.Color.orange
    public static let messageLinkUnderline = UIColor { traits in
        messageLink.resolvedColor(with: traits).withAlphaComponent(0.6)
    }

    /// 选字：手柄橙色，接收气泡上铺半透明橙；发送气泡上深色用橙、浅色用暖黑半透明。
    public static let textSelectionHandle = Ember.Night.orange
    public static let textSelection = Ember.Night.orange.withAlphaComponent(0.35)
    public static let textSelectionOnAccent = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? Ember.Night.orange.withAlphaComponent(0.35) : Ember.Night.canvas.withAlphaComponent(0.22)
    }

    // MARK: - 输入栏

    public static let composerTint = UIColor { traits in
        traits.userInterfaceStyle == .light
            ? Ember.Day.surfaceHi.withAlphaComponent(0.62) : Ember.Night.surface.withAlphaComponent(0.55)
    }
    public static let composerOpaqueBackground = Ember.Color.surface
    public static let composerBorder = UIColor { traits in
        if UIAccessibility.isDarkerSystemColorsEnabled { return .separator }
        return Ember.Color.glassStroke.resolvedColor(with: traits)
    }

    // MARK: - 连接状态（金 = 在线、橙 = 连接中、珊瑚 = 离线）

    public static let statusOnline = Ember.Color.gold
    public static let statusConnecting = Ember.Color.orange
    public static let statusOffline = Ember.Color.coral

    // MARK: - 尺寸

    public static let bubbleCornerRadius: CGFloat = Ember.Radius.tile
    public static let cardCornerRadius: CGFloat = Ember.Radius.statTile
    public static let standardSpacing: CGFloat = Ember.Spacing.rowGap

    // MARK: - 全局外观

    /// 导航栏与 canvas 融为一体：无底线、圆体标题；返回按钮用正文色。
    /// 控件（开关、进度条、光标）统一金色。
    /// 顶部暖光图：canvas 底 + 与 `CanvasGlowLayer` 相同的径向渐变
    /// （圆心在顶边中点，横向半径 0.6 宽、纵向半径为整高）。
    /// 以 `UIImageAsset` 注册深浅两张，导航栏按当前风格取用。
    static let topGlowImage: UIImage = {
        let asset = UIImageAsset()
        for style in [UIUserInterfaceStyle.dark, .light] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            asset.register(renderTopGlow(traits: traits), with: traits)
        }
        return asset.image(with: UITraitCollection(userInterfaceStyle: .dark))
    }()

    private static func renderTopGlow(traits: UITraitCollection) -> UIImage {
        let size = CGSize(width: 390, height: 104)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let light = traits.userInterfaceStyle == .light
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let context = ctx.cgContext
            context.setFillColor(Ember.Color.canvas.resolvedColor(with: traits).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            let colors = [Ember.Night.orange.withAlphaComponent(light ? 0.30 : 0.22).cgColor,
                          Ember.Night.magenta.withAlphaComponent(light ? 0.12 : 0.08).cgColor,
                          UIColor.clear.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors, locations: [0, 0.45, 1]) else { return }
            context.translateBy(x: size.width / 2, y: 0)
            context.scaleBy(x: size.width * 0.6, y: size.height)
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                       endCenter: .zero, endRadius: 1, options: [])
        }
    }

    public static func applyGlobalBarAppearance() {
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = backgroundPrimary
        // 顶部暖光画进导航栏背景：所有带导航栏的页面与首页顶栏（AppHeaderBar）
        // 是同一层径向光，深浅色各一张，随界面风格自动切换。
        navAppearance.backgroundImage = topGlowImage
        navAppearance.backgroundImageContentMode = .scaleToFill
        navAppearance.shadowColor = .clear
        navAppearance.titleTextAttributes = [
            .font: UIFont.rounded(ofSize: 17, weight: .heavy),
            .foregroundColor: textPrimary,
        ]
        navAppearance.largeTitleTextAttributes = Ember.Typography.title.attributes(color: textPrimary)
        let buttonAppearance = UIBarButtonItemAppearance()
        buttonAppearance.normal.titleTextAttributes = [.font: UIFont.rounded(ofSize: 16, weight: .bold)]
        navAppearance.buttonAppearance = buttonAppearance
        navAppearance.doneButtonAppearance = buttonAppearance
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
        UINavigationBar.appearance().tintColor = textPrimary

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = backgroundPrimary
        tabAppearance.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance

        UISwitch.appearance().onTintColor = Ember.Color.gold
        UIProgressView.appearance().progressTintColor = Ember.Color.gold
        UIProgressView.appearance().trackTintColor = Ember.Color.strandTrack
        UITextField.appearance().tintColor = Ember.Color.orange
        UITextView.appearance().tintColor = Ember.Color.orange
        UITableView.appearance().backgroundColor = backgroundPrimary
        UITableView.appearance().separatorColor = separator
    }
}
