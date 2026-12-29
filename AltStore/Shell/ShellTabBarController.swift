#if os(iOS)
//
//  ShellTabBarController.swift
//  openSSS
//
//  The shell's root container: four navigation stacks (Sources / Apps /
//  Space / Me, Xix 一期四页重组) under a standard iOS tab bar, which stays
//  visible on pushed screens too. Virtual Location moved into the Me tab.
//  Deep links are routed here: .ipa imports go to the Apps tab,
//  add-source links present the Sources UI modally, error-log requests open
//  the diagnostic log from the Me tab.
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import UIKit

final class ShellTabBarController: UITabBarController, UITabBarControllerDelegate, UINavigationControllerDelegate
{
    private let appsViewController = AppsViewController()
    private let spaceViewController = SpacePlaceholderViewController()
    private let profileViewController = ProfileViewController()

    /// 飘雪只在源/应用/我的三个主页面显示，点进子页面就隐藏，不挡触摸
    private let snowOverlayView = XixSnowView()

    /// 源页：复用底座 Sources storyboard 的 sourcesViewController，
    /// 一期提升为一级页签（原为模态弹出）。
    private lazy var sourcesNavigationController: UINavigationController = {
        let storyboard = UIStoryboard(name: "Sources", bundle: nil)
        let sourcesViewController = storyboard.instantiateViewController(withIdentifier: "sourcesViewController")
        return makeNavigationController(rootViewController: sourcesViewController)
    }()

    private lazy var appsNavigationController: UINavigationController = {
        makeNavigationController(rootViewController: appsViewController)
    }()

    private lazy var spaceNavigationController: UINavigationController = {
        makeNavigationController(rootViewController: spaceViewController)
    }()

    private lazy var profileNavigationController: UINavigationController = {
        makeNavigationController(rootViewController: profileViewController)
    }()

    // MARK: - Lifecycle

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background
        // No applyAppearance here: view.window is nil in viewDidLoad (this
        // controller is created before its view joins a window), so the call
        // was a silent no-op. The launch-time application lives in
        // SceneDelegate.scene(willConnectTo:); viewWillAppear below is the
        // safety net.

        sourcesNavigationController.tabBarItem = UITabBarItem(
            title: "源",
            image: UIImage(systemName: "tray.full.fill"),
            tag: 0)
        appsNavigationController.tabBarItem = UITabBarItem(
            title: "应用",
            image: UIImage(systemName: "square.grid.2x2.fill"),
            tag: 1)
        spaceNavigationController.tabBarItem = UITabBarItem(
            title: "空间",
            image: UIImage(systemName: "shippingbox.fill"),
            tag: 2)
        profileNavigationController.tabBarItem = UITabBarItem(
            title: "我的",
            image: UIImage(systemName: "person.crop.circle.fill"),
            tag: 3)
        viewControllers = [sourcesNavigationController, appsNavigationController, profileNavigationController] // 空间容器做好再放回
        selectedIndex = 1 // Xix: 打开落在应用页

        snowOverlayView.isUserInteractionEnabled = false
        snowOverlayView.backgroundColor = .clear
        snowOverlayView.layer.zPosition = 999 // 压在三页内容和底栏之上整页飘
        snowOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(snowOverlayView)
        NSLayoutConstraint.activate([
            snowOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            snowOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            snowOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            snowOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        tabBar.tintColor = ShellTheme.accentColor
        // 系统液态玻璃：用标准 UITabBar 默认材质（iOS 26+ 自动 Liquid Glass，
        // 低版本系统毛玻璃兜底），不自画假玻璃、不设不透明背景。
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithDefaultBackground()
        tabBar.standardAppearance = tabAppearance
        tabBar.scrollEdgeAppearance = tabAppearance
        delegate = self

        NotificationCenter.default.addObserver(
            self, selector: #selector(importAppDeepLink(_:)),
            name: AppDelegate.importAppDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(addSourceDeepLink(_:)),
            name: AppDelegate.addSourceDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(openErrorLog(_:)),
            name: ToastView.openErrorLogNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(openPairingTutorial(_:)),
            name: ToastView.openPairingTutorialNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyTheme),
            name: ShellTheme.accentDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyAppearance),
            name: ShellTheme.appearanceDidChangeNotification, object: nil)
    }

    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()
        // 飘雪始终压在三页内容（含导航栏/底栏）之上整页飘
        view.bringSubviewToFront(snowOverlayView)
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        // Safety net: re-apply the stored appearance whenever the shell
        // re-appears (e.g. after a modal dismiss). Resolves the window
        // itself instead of trusting view.window.
        ShellTheme.applyAppearance()
        updateSnowVisibility()
    }

    /// Light status-bar text on the dark shell, dark text when the system
    /// is in light mode (a fixed .lightContent is invisible on the light
    /// shell background). This is the effective style for the whole shell:
    /// childForStatusBarStyle below returns nil, so the per-screen
    /// overrides in the tab roots never take effect.
    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        traitCollection.userInterfaceStyle == .light ? .darkContent : .lightContent
    }

    /// Keep the shell's own status bar style instead of deferring to the
    /// selected child navigation controller.
    override var childForStatusBarStyle: UIViewController?
    {
        return nil
    }

    // MARK: - Navigation controllers

    private func makeNavigationController(rootViewController: UIViewController) -> UINavigationController
    {
        let navigationController = UINavigationController(rootViewController: rootViewController)
        navigationController.delegate = self // push 进子页时隐藏雪花
        let appearance = Self.makeNavigationBarAppearance()
        navigationController.navigationBar.standardAppearance = appearance
        navigationController.navigationBar.scrollEdgeAppearance = appearance
        navigationController.navigationBar.compactAppearance = appearance
        navigationController.navigationBar.prefersLargeTitles = true
        navigationController.navigationBar.tintColor = ShellTheme.accentColor
        return navigationController
    }

    /// Dark shell navigation bar: opaque black background, no shadow line,
    /// white titles, 34pt bold large titles.
    static func makeNavigationBarAppearance() -> UINavigationBarAppearance
    {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = ShellTheme.background
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [
            .foregroundColor: ShellTheme.primaryText,
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: ShellTheme.primaryText,
            .font: ShellTheme.largeTitleFont,
        ]
        appearance.backButtonAppearance.normal.titleTextAttributes = [
            .foregroundColor: UIColor.clear,
            .font: UIFont.systemFont(ofSize: 17, weight: .regular),
        ]
        return appearance
    }

    // MARK: - Tab selection

    func tabBarController(_ tabBarController: UITabBarController,
                          didSelect viewController: UIViewController)
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        updateSnowVisibility()
    }

    /// 雪花只挂三个主 tab 根页面：当前 tab 停在根页面才显示，
    /// push 进任何子页面（无线配对、详情、设置等）立刻隐藏。
    private func updateSnowVisibility()
    {
        let nav = selectedViewController as? UINavigationController
        snowOverlayView.isHidden = (nav?.viewControllers.count ?? 1) > 1
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController,
                              animated: Bool)
    {
        // willShow 时栈已更新：根页面显示雪花，子页面隐藏
        if navigationController === selectedViewController
        {
            snowOverlayView.isHidden = navigationController.viewControllers.count > 1
        }
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController,
                              animated: Bool)
    {
        updateSnowVisibility()
    }

    private func selectTab(_ index: Int)
    {
        selectedIndex = index
    }

    @objc private func applyTheme()
    {
        sourcesNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        appsNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        spaceNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        profileNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        tabBar.tintColor = ShellTheme.accentColor
    }

    @objc private func applyAppearance()
    {
        ShellTheme.applyAppearance()
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - Deep links

    @objc private func importAppDeepLink(_ notification: Notification)
    {
        selectTab(1)
        // AppsViewController observes the same notification and queues the file.
    }

    @objc private func addSourceDeepLink(_ notification: Notification)
    {
        presentSources()
    }

    /// Xix 一期：源已是一级页签，深链/提示跳转改为切到源页。
    /// 方法名保留，LaunchViewController 的 toast 仍以此为 target。
    @objc func presentSources()
    {
        selectTab(0)
    }

    @objc private func openErrorLog(_ notification: Notification)
    {
        selectTab(3)
        DispatchQueue.main.async { [weak self] in
            self?.profileViewController.openDiagnosticLog()
        }
    }

    /// Presents the pairing tutorial modally (the target of pairing-error
    /// toasts). Skipped while another modal is already presented.
    @objc private func openPairingTutorial(_ notification: Notification)
    {
        guard presentedViewController == nil else { return }
        presentPairingTutorial()
    }
}
#endif
