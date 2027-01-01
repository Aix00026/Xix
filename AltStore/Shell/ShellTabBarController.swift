#if os(iOS)
//
//  ShellTabBarController.swift
//  openSSS
//
//  The shell's root container: Sources / Apps / Me navigation stacks.
//  Deep links are routed here: .ipa imports go to Apps, add-source links
//  open Sources, and diagnostic requests open the log from Me.
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import UIKit

final class ShellTabBarController: UITabBarController, UITabBarControllerDelegate
{
    private let appsViewController = AppsViewController()
    private let profileViewController = ProfileViewController()

    private lazy var sourcesNavigationController: UINavigationController = {
        let storyboard = UIStoryboard(name: "Sources", bundle: nil)
        let sourcesViewController = storyboard.instantiateViewController(withIdentifier: "sourcesViewController")
        return makeNavigationController(rootViewController: sourcesViewController)
    }()

    private lazy var appsNavigationController: UINavigationController = {
        makeNavigationController(rootViewController: appsViewController)
    }()

    private lazy var profileNavigationController: UINavigationController = {
        makeNavigationController(rootViewController: profileViewController)
    }()

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        sourcesNavigationController.tabBarItem = UITabBarItem(
            title: "源",
            image: UIImage(systemName: "tray.full.fill"),
            tag: 0)
        appsNavigationController.tabBarItem = UITabBarItem(
            title: "应用",
            image: UIImage(systemName: "square.grid.2x2.fill"),
            tag: 1)
        profileNavigationController.tabBarItem = UITabBarItem(
            title: "我的",
            image: UIImage(systemName: "person.crop.circle.fill"),
            tag: 2)
        viewControllers = [sourcesNavigationController, appsNavigationController, profileNavigationController]
        selectedIndex = 1

        tabBar.tintColor = ShellTheme.accentColor
        // Keep the platform material: iOS 26 supplies Liquid Glass and
        // earlier versions retain the native translucent tab bar.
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

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        ShellTheme.applyAppearance()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        traitCollection.userInterfaceStyle == .light ? .darkContent : .lightContent
    }

    override var childForStatusBarStyle: UIViewController?
    {
        return nil
    }

    private func makeNavigationController(rootViewController: UIViewController) -> UINavigationController
    {
        let navigationController = UINavigationController(rootViewController: rootViewController)
        let appearance = Self.makeNavigationBarAppearance()
        navigationController.navigationBar.standardAppearance = appearance
        navigationController.navigationBar.scrollEdgeAppearance = appearance
        navigationController.navigationBar.compactAppearance = appearance
        navigationController.navigationBar.prefersLargeTitles = true
        navigationController.navigationBar.tintColor = ShellTheme.accentColor
        return navigationController
    }

    /// Native translucent navigation material, with Xix typography and colors.
    static func makeNavigationBarAppearance() -> UINavigationBarAppearance
    {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundColor = .clear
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

    func tabBarController(_ tabBarController: UITabBarController,
                          didSelect viewController: UIViewController)
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func selectTab(_ index: Int)
    {
        selectedIndex = index
    }

    @objc private func applyTheme()
    {
        sourcesNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        appsNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        profileNavigationController.navigationBar.tintColor = ShellTheme.accentColor
        tabBar.tintColor = ShellTheme.accentColor
    }

    @objc private func applyAppearance()
    {
        ShellTheme.applyAppearance()
        setNeedsStatusBarAppearanceUpdate()
    }

    @objc private func importAppDeepLink(_ notification: Notification)
    {
        selectTab(1)
    }

    @objc private func addSourceDeepLink(_ notification: Notification)
    {
        presentSources()
    }

    @objc func presentSources()
    {
        selectTab(0)
    }

    @objc private func openErrorLog(_ notification: Notification)
    {
        selectTab(2)
        DispatchQueue.main.async { [weak self] in
            self?.profileViewController.openDiagnosticLog()
        }
    }

    @objc private func openPairingTutorial(_ notification: Notification)
    {
        guard presentedViewController == nil else { return }
        presentPairingTutorial()
    }
}
#endif
