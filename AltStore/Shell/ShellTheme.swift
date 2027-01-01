#if os(iOS)
//
//  ShellTheme.swift
//  openSSS
//
//  Design system for the openSSS shell: the two-tab (Apps / Me) interface
//  (near-black background, dark gray cards, magenta/violet accent).
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import UIKit

/// Accent color choices offered by the Appearance & Theme screen.
/// Black is the default theme.
enum ShellAccent: String, CaseIterable, Sendable
{
    case violet
    case orange
    case blue
    case green
    case pink
    case black

    var color: UIColor
    {
        switch self
        {
        case .violet: return UIColor(hex: 0x8B5CF6)
        case .orange: return UIColor(hex: 0xF97316)
        case .blue: return UIColor(hex: 0x3B82F6)
        case .green: return UIColor(hex: 0x22C55E)
        case .pink: return UIColor(hex: 0xEC4899)
        case .black:
            // 黑色主题：按钮/选中态黑色，界面背景保持原样。
            // 深色模式下纯黑按钮会融进背景，反转为白色保证看得见。
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? .white : .black
            }
        }
    }

    var displayName: String
    {
        switch self
        {
        case .violet: return NSLocalizedString("Violet", comment: "")
        case .orange: return NSLocalizedString("Orange", comment: "")
        case .blue: return NSLocalizedString("Blue", comment: "")
        case .green: return NSLocalizedString("Green", comment: "")
        case .pink: return NSLocalizedString("Pink", comment: "")
        case .black: return NSLocalizedString("Black", comment: "")
        }
    }
}

/// Appearance choices offered by the Appearance & Theme screen.
/// Three modes: follow the system, forced light, forced dark.
enum ShellAppearance: String, CaseIterable, Sendable
{
    case system
    case light
    case dark

    var displayName: String
    {
        switch self
        {
        case .system: return NSLocalizedString("Follow System", comment: "")
        case .light: return NSLocalizedString("Light", comment: "")
        case .dark: return NSLocalizedString("Dark", comment: "")
        }
    }
}

/// The shell's design tokens. Colors are dynamic: the dark values use a
/// near-black background with dark gray cards, the light values are
/// adapted equivalents so "Follow System" is honest in light mode.
enum ShellTheme
{
    static let accentDidChangeNotification = Notification.Name("Xix.ShellTheme.accentDidChange")
    static let appearanceDidChangeNotification = Notification.Name("Xix.ShellTheme.appearanceDidChange")

    private static let accentDefaultsKey = "shell.accent.v2"
    private static let appearanceDefaultsKey = "shell.appearance"
    static let expiryReminderDefaultsKey = "shell.expiryReminderEnabled"

    static var accent: ShellAccent
    {
        get
        {
            guard let rawValue = UserDefaults.standard.string(forKey: accentDefaultsKey),
                  let accent = ShellAccent(rawValue: rawValue) else { return .black }
            return accent
        }
        set
        {
            UserDefaults.standard.set(newValue.rawValue, forKey: accentDefaultsKey)
            NotificationCenter.default.post(name: accentDidChangeNotification, object: nil)
        }
    }

    static var appearance: ShellAppearance
    {
        get
        {
            guard let rawValue = UserDefaults.standard.string(forKey: appearanceDefaultsKey),
                  let appearance = ShellAppearance(rawValue: rawValue) else { return .system }
            return appearance
        }
        set
        {
            UserDefaults.standard.set(newValue.rawValue, forKey: appearanceDefaultsKey)
            NotificationCenter.default.post(name: appearanceDidChangeNotification, object: nil)
        }
    }

    /// Whether the 24-hour expiry reminder is enabled. Defaults to true.
    static var isExpiryReminderEnabled: Bool
    {
        get
        {
            guard UserDefaults.standard.object(forKey: expiryReminderDefaultsKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: expiryReminderDefaultsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: expiryReminderDefaultsKey) }
    }

    /// Applies the stored appearance to a window (call at launch and whenever
    /// the appearance setting changes).
    static func applyAppearance(to window: UIWindow?)
    {
        switch appearance
        {
        case .system: window?.overrideUserInterfaceStyle = .unspecified
        case .light: window?.overrideUserInterfaceStyle = .light
        case .dark: window?.overrideUserInterfaceStyle = .dark
        }
    }

    /// Applies the stored appearance to every window of the connected
    /// scenes. Prefer this over `applyAppearance(to: view.window)`:
    /// `view.window` is nil in `viewDidLoad`, which silently dropped the
    /// launch-time application and left the window following the system
    /// even though a dark theme was stored (0709). Call on the main thread.
    static func applyAppearance()
    {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        for window in windows
        {
            applyAppearance(to: window)
        }
    }

    /// One-line summary shown in the Profile screen, e.g. "Follow System·Violet".
    static var summary: String
    {
        return "\(appearance.displayName)·\(accent.displayName)"
    }

    // MARK: - Colors

    static var accentColor: UIColor { accent.color }

    /// 根据主题色亮度自动选择按钮文字色，保证橙/绿/粉/紫等主题都有足够对比。
    static var onAccentColor: UIColor
    {
        UIColor { trait in
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            let resolved = accent.color.resolvedColor(with: trait)
            guard resolved.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return .white }
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            return luminance > 0.58 ? .black : .white
        }
    }

    /// Translucent accent, used for the "Renew All" pill background.
    static var accentBackground: UIColor { accent.color.withAlphaComponent(0.16) }

    static var background: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? UIColor(hex: 0xF2F2F7) : UIColor(hex: 0x000000)
        }
    }

    static var card: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? .white : UIColor(hex: 0x1C1C1E)
        }
    }

    static var cardHighlighted: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? UIColor(hex: 0xE9E9EE) : UIColor(hex: 0x2C2C2E)
        }
    }

    /// Floating pill tab bar background.
    static var pillBackground: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? UIColor(hex: 0xE5E5EA) : UIColor(hex: 0x2C2C2E)
        }
    }

    /// Selected segment inset inside the floating pill tab bar.
    static var pillSelectedBackground: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? .white : UIColor(hex: 0x48484A)
        }
    }

    static var primaryText: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? UIColor(hex: 0x111111) : .white
        }
    }

    static var secondaryText: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light ? UIColor(hex: 0x6B7280) : UIColor(hex: 0x98989F)
        }
    }

    static var separator: UIColor
    {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .light
                ? UIColor.black.withAlphaComponent(0.08)
                : UIColor.white.withAlphaComponent(0.08)
        }
    }

    /// 右上角导航按钮图标：默认浅底深图标，图标烘焙为原色图
    /// （alwaysOriginal），没点不会被液态玻璃自动冲白/变深，只有点击才反馈。
    static func darkBarIcon(_ name: String, pointSize: CGFloat = 20,
                            color: UIColor = UIColor(hex: 0x111111)) -> UIImage?
    {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [color]))
        return UIImage(systemName: name, withConfiguration: configuration)?
            .withRenderingMode(.alwaysOriginal)
    }

    /// 系统原生右上按钮：不用 customView 自绘底，iOS 26 自动给
    /// 液态玻璃圆/胶囊（和证书页工具栏一样），图标黑色跟随深浅色。
    static func systemBarButton(symbol: String, accessibilityLabel: String,
                                action: @escaping () -> Void) -> UIBarButtonItem
    {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol),
                                   primaryAction: UIAction { _ in action() })
        item.tintColor = .label
        item.accessibilityLabel = accessibilityLabel
        return item
    }

    /// 右上按钮统一关掉系统共享玻璃底，默认状态不被系统自动变深/变白。
    static func barButtonItem(customView: UIView) -> UIBarButtonItem
    {
        let item = UIBarButtonItem(customView: customView)
        if #available(iOS 26.0, *)
        {
            item.hidesSharedBackground = true
        }
        return item
    }

    /// 浅底圆形右上按钮（深图标、按下才变主题色），源详情/应用页共用。
    static func makeDarkCircleBarButton(symbol: String, pointSize: CGFloat = 17,
                                        accessibilityLabel: String,
                                        action: @escaping () -> Void) -> UIButton
    {
        let button = UIButton(type: .custom)
        button.backgroundColor = .white
        button.layer.cornerRadius = 19
        button.layer.borderWidth = 0.5
        button.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        button.frame = CGRect(x: 0, y: 0, width: 38, height: 38)
        button.setImage(darkBarIcon(symbol, pointSize: pointSize), for: .normal)
        button.setImage(darkBarIcon(symbol, pointSize: pointSize, color: accentColor), for: .highlighted)
        button.accessibilityLabel = accessibilityLabel
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    /// Orange accent used only for the expiry-reminder rows.
    static let reminderOrange = UIColor(hex: 0xF59E0B)

    /// Pink-red used only for the "Support Xix" heart.
    static let supportRed = UIColor(hex: 0xF43F5E)

    /// Red used for expired / expiring-soon validity labels.
    static let expiredRed = UIColor(hex: 0xFF453A)

    // MARK: - Fonts

    /// Navigation large title (the "Xix" / "Me" headings).
    static let largeTitleFont = UIFont.systemFont(ofSize: 34, weight: .bold)

    /// In-content section headings ("Installed Apps", "Pending Apps").
    static let headingFont = UIFont.systemFont(ofSize: 22, weight: .bold)

    /// Section titles above cards ("Signing", "Manage", ...).
    static let sectionTitleFont = UIFont.systemFont(ofSize: 15, weight: .bold)

    static let rowTitleFont = UIFont.systemFont(ofSize: 17, weight: .semibold)
    static let rowValueFont = UIFont.systemFont(ofSize: 16, weight: .regular)
    static let appNameFont = UIFont.systemFont(ofSize: 17, weight: .bold)
    static let appVersionFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    static let bundleIDFont = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let statusFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
    static let tabLabelFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
    static let segmentTitleFont = UIFont.systemFont(ofSize: 17, weight: .semibold)
    static let segmentCountFont = UIFont.systemFont(ofSize: 14, weight: .regular)

    // MARK: - Metrics

    static let cardCornerRadius: CGFloat = 16
    static let horizontalMargin: CGFloat = 16
    static let appIconSize: CGFloat = 60
    static let appIconCornerRadius: CGFloat = 14
    static let rowIconSize: CGFloat = 28
}

extension UIColor
{
    convenience init(hex: UInt32, alpha: CGFloat = 1)
    {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

extension UIViewController
{
    /// Status bar style that follows the current trait: dark text on light
    /// backgrounds, light text on dark ones. Every shell screen's
    /// `preferredStatusBarStyle` should return this; the old unconditional
    /// `.lightContent` made the status bar invisible in light mode (0710).
    /// Note the tab bar controller overrides this for the whole shell via
    /// `childForStatusBarStyle == nil`, so the per-screen overrides only
    /// matter for screens presented outside the tab bar.
    var shellPreferredStatusBarStyle: UIStatusBarStyle
    {
        traitCollection.userInterfaceStyle == .light ? .darkContent : .lightContent
    }
}
#endif
