import UIKit

/// Day/night color tokens. Dark values per the migration design doc §8
/// (user-approved): background `#14151A` with 3-level layering
/// (nav bar / list / card), accent `#3DDC84`. Light values port the
/// android-chat-pro day palette (chat/src/main/res/values/colors.xml):
/// paper `#F5F7FC` / surface white / fog `#E9EDF6` hairlines, cobalt
/// `#3E64E4` for the outgoing bubble, primary buttons, and selected
/// state, mist `#8B93A7` secondary text, ink `#171A21` primary text.
/// Automatic via `UITraitCollection.userInterfaceStyle` — manual in-app
/// theme switching is explicitly Phase 4 scope ("设置/换肤"), not built here.
public enum Theme {
    public static let composerTint = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.12, alpha: 0.24) : UIColor(hex: 0xDFE6F1).withAlphaComponent(0.62)
    }
    public static let composerOpaqueBackground = dynamicColor(dark: 0x1B1C22, light: 0xE9EDF6)
    public static let composerBorder = UIColor { traits in
        if UIAccessibility.isDarkerSystemColorsEnabled { return .separator }
        return traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.16) : UIColor(hex: 0xB8C4D8).withAlphaComponent(0.75)
    }
    public static let backgroundPrimary = dynamicColor(dark: 0x14151A, light: 0xFFFFFF)
    public static let backgroundSecondary = dynamicColor(dark: 0x1B1C22, light: 0xF5F7FC)
    public static let backgroundTertiary = dynamicColor(dark: 0x232430, light: 0xE9EDF6)

    /// Dark: the doc §8 green. Light: Android's cobalt brand blue — the
    /// day palette is cool blue-tinted throughout, so the accent follows.
    public static let accent = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x3DDC84) : UIColor(hex: 0x3E64E4)
    }

    public static let incomingBubble = dynamicColor(dark: 0x1F212B, light: 0xE9EDF6)
    /// Elevated popup card (e.g. the nav-bar "+" menu) — white in light mode
    /// like WeChat's, one layer above `backgroundSecondary` in dark mode.
    public static let popupCard = dynamicColor(dark: 0x232430, light: 0xFFFFFF)
    public static let textPrimary = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .label : UIColor(hex: 0x171A21)
    }
    /// Secondary text (timestamps, previews, hints) — Android "mist".
    public static let textSecondary = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .secondaryLabel : UIColor(hex: 0x8B93A7)
    }
    /// Hairlines and thin borders — Android "fog"/"line".
    public static let separator = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .separator : UIColor(hex: 0xE9EDF6)
    }
    /// Brand blue (Android "cobalt") — link text and blue icon chips.
    /// Stays system blue in dark mode, where the accent is green. 消息里的
    /// 链接文字用 `messageLink`，这里只给图标底色、定位点等实色元素。
    public static let link = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemBlue : UIColor(hex: 0x3E64E4)
    }
    /// 消息正文里的链接文字（接收气泡、全文页）。浅色沿用品牌 cobalt；
    /// 深色参考微信（WeUI 深色 `--weui-LINK` = `#7D90A9`）用低饱和的灰蓝，
    /// 不用 systemBlue——`#0A84FF` 在 `#1F212B` 气泡上过于刺眼、跳出整体
    /// 冷灰调。对比度约 4.9:1，仍能与白色正文清楚区分。
    /// 与 `link` 分开：后者还用于图标底色等实色块，不跟着变灰。
    public static let messageLink = dynamicColor(dark: 0x7D90A9, light: 0x3E64E4)
    /// 链接下划线：同色 60% 透明度，比文字淡一点，不显得厚重。
    public static let messageLinkUnderline = UIColor { traits in
        messageLink.resolvedColor(with: traits).withAlphaComponent(0.6)
    }
    /// 发送气泡底色。与 Android 保持一致：浅色 cobalt `#3E64E4`，深色
    /// `#3D5BD6`（android values-night `message_bubble_send_bg`）。
    /// 不再复用 `accent`——深色下 accent 是绿色，仍用于按钮、选中态等。
    public static let outgoingBubble = dynamicColor(dark: 0x3D5BD6, light: 0x3E64E4)
    /// 发送气泡上的正文，日夜都是白色（同 Android `message_text_send_dark`）。
    public static let textOnOutgoingBubble = UIColor.white
    /// 发送气泡上的链接：沿用 Android 原来的 `#DCE4FF`（略带蓝的白），
    /// 再加一条同色半透明下划线——单靠颜色与白色正文分不清，下划线是
    /// 「可点」的通用提示（同 iOS「信息」蓝色气泡）。试过天青 `#9BE8FF`，
    /// 在饱和蓝底上色相太跳，已弃用。
    public static let linkOnOutgoingBubble = UIColor(hex: 0xDCE4FF)
    public static let linkUnderlineOnOutgoingBubble = UIColor(hex: 0xDCE4FF).withAlphaComponent(0.6)
    public static let textOnAccent = UIColor { traits in traits.userInterfaceStyle == .dark ? .black : .white }

    /// 消息选字（微信式）：手柄用微信绿；接收气泡上铺半透明绿色高亮。
    /// 发送气泡是蓝色（`outgoingBubble`），绿色高亮叠上去发浑，
    /// 日夜都用半透明白。
    public static let textSelectionHandle = UIColor(hex: 0x07C160)
    public static let textSelection = UIColor(hex: 0x07C160).withAlphaComponent(0.35)
    public static let textSelectionOnAccent = UIColor.white.withAlphaComponent(0.35)

    /// 连接状态语义色（连接服务弹窗的状态圆点与「连接状态」行）。
    /// 深色下用偏亮的绿/红，保证在 `popupCard`(#232430) 上仍有足够对比度；
    /// 浅色下取更深的同色系，配白底。刻意不复用 `accent`——它在深色是绿、
    /// 浅色是蓝，无法表达「连上/没连上」的语义。
    public static let statusOnline = dynamicColor(dark: 0x3DDC84, light: 0x2BA84A)
    public static let statusConnecting = dynamicColor(dark: 0x5B8DEF, light: 0x3E64E4)
    public static let statusOffline = dynamicColor(dark: 0xFF6B6B, light: 0xE53935)

    public static let bubbleCornerRadius: CGFloat = 14
    public static let cardCornerRadius: CGFloat = 12
    public static let standardSpacing: CGFloat = 12

    /// 全局导航栏/标签栏外观：scrollEdgeAppearance 与 standardAppearance
    /// 用同一份不透明外观,让顶部标题栏和底部 tab 栏的背景与 hairline
    /// 始终可见,而不是 iOS 15 默认的"滚动到边缘时透明、滚起来才出现"。
    public static func applyGlobalBarAppearance() {
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = backgroundPrimary
        navAppearance.shadowColor = separator
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = backgroundPrimary
        tabAppearance.shadowColor = separator
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    private static func dynamicColor(dark: UInt32, light: UInt32) -> UIColor {
        UIColor { traits in traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}
