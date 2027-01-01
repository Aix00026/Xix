#if os(iOS)
//
//  AppsViewController.swift
//  openSSS
//
//  The Apps tab: large "Xix" title, a + button, segmented
//  Pending / Installed tabs, a heading row with a Renew All pill, and the
//  card list of apps (icon, name + version, bundle ID, days left).
//  Installed apps come from Core Data; pending apps from PendingIPAStore.
//  Install / refresh / re-sign / reinstall / delete all go through the
//  existing AppManager engine, mirroring MyAppsViewController's flows.
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import UIKit
import CoreData
import UniformTypeIdentifiers
import PhotosUI
import SideSign

final class AppsViewController: UIViewController
{
    private enum Tab
    {
        case pending
        case installed
    }

    private enum Section
    {
        case apps
    }

    private var selectedTab: Tab = .installed
    private var isRefreshingAll = false

    /// Bundle IDs with an in-flight install/refresh, in start order. Drives
    /// the install-progress popup (the first entry is the one shown).
    private var inFlightBundleIDs: [String] = []
    private var progressPopup: InstallProgressPopupViewController?
    private var progressPopupRetryPending = false
    /// 正在安装的原 IPA（待安装项）：付费签名会改包名，进度通知带的是改后包名，
    /// 弹窗按改后包名查不到原应用时，用这里的原名称/版本/图标显示（只影响显示）。
    private var pendingInstallDisplayItem: PendingIPA?
    private var pendingPaidInstallTimer: Timer?

    private let iconCache = NSCache<NSString, UIImage>()
    private let backgroundGradientLayer = CAGradientLayer()
    private let headerGlowLayer = CAGradientLayer()

    /// 深紫到墨黑的柔和氛围底色；浅色模式使用低饱和薰衣草白。
    private func applyBackgroundGradient()
    {
        if traitCollection.userInterfaceStyle == .dark
        {
            backgroundGradientLayer.colors = [
                UIColor(red: 0.16, green: 0.08, blue: 0.30, alpha: 1).cgColor,
                UIColor(red: 0.055, green: 0.045, blue: 0.10, alpha: 1).cgColor,
                UIColor.black.cgColor,
            ]
            backgroundGradientLayer.locations = [0, 0.32, 0.72]
        }
        else
        {
            backgroundGradientLayer.colors = [
                UIColor(red: 0.94, green: 0.91, blue: 0.99, alpha: 1).cgColor,
                UIColor(red: 0.975, green: 0.97, blue: 0.99, alpha: 1).cgColor,
            ]
            backgroundGradientLayer.locations = [0, 0.58]
        }
    }

    private lazy var homeHeaderView: UIView = {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.clipsToBounds = true

        let orb = UIView()
        orb.translatesAutoresizingMaskIntoConstraints = false
        orb.layer.cornerRadius = 48
        orb.layer.addSublayer(headerGlowLayer)
        container.addSubview(orb)

        let title = UILabel()
        title.text = "Xix"
        title.font = .systemFont(ofSize: 38, weight: .bold)
        title.textColor = ShellTheme.primaryText
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = UILabel()
        subtitle.text = "应用，一切尽在掌握"
        subtitle.font = .systemFont(ofSize: 14, weight: .medium)
        subtitle.textColor = ShellTheme.secondaryText
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        let eyebrow = UILabel()
        eyebrow.text = "YOUR APP SIGNING SPACE"
        eyebrow.font = .systemFont(ofSize: 10, weight: .bold)
        eyebrow.textColor = ShellTheme.accentColor
        eyebrow.attributedText = NSAttributedString(string: "YOUR APP SIGNING SPACE", attributes: [.kern: 1.6])
        eyebrow.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(eyebrow)
        container.addSubview(title)
        container.addSubview(subtitle)

        NSLayoutConstraint.activate([
            orb.widthAnchor.constraint(equalToConstant: 96),
            orb.heightAnchor.constraint(equalToConstant: 96),
            orb.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            orb.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: 2),
            eyebrow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            eyebrow.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: eyebrow.leadingAnchor),
            title.topAnchor.constraint(equalTo: eyebrow.bottomAnchor, constant: 3),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
        ])

        headerGlowLayer.colors = [
            ShellTheme.accentColor.withAlphaComponent(0.78).cgColor,
            UIColor(red: 0.35, green: 0.22, blue: 0.72, alpha: 0.42).cgColor,
            UIColor.clear.cgColor,
        ]
        headerGlowLayer.startPoint = CGPoint(x: 0.15, y: 0.15)
        headerGlowLayer.endPoint = CGPoint(x: 0.9, y: 0.9)
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.58
        pulse.toValue = 1.0
        pulse.duration = 3.2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        headerGlowLayer.add(pulse, forKey: "xix.header.glow")
        return container
    }

    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()
        backgroundGradientLayer.frame = view.bounds
        headerGlowLayer.frame = CGRect(x: 0, y: 0, width: 96, height: 96)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?)
    {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection)
        {
            applyBackgroundGradient()
        }
    }

    private lazy var fetchedResultsController: NSFetchedResultsController<InstalledApp> = {
        let request = InstalledApp.fetchRequest()
        request.predicate = NSPredicate(format: "%K == YES", #keyPath(InstalledApp.isActive))
        request.sortDescriptors = [NSSortDescriptor(keyPath: \InstalledApp.name, ascending: true)]
        let controller = NSFetchedResultsController(
            fetchRequest: request,
            managedObjectContext: DatabaseManager.shared.viewContext,
            sectionNameKeyPath: nil,
            cacheName: nil
        )
        controller.delegate = self
        return controller
    }()

    private var installedApps: [InstalledApp]
    {
        fetchedResultsController.fetchedObjects ?? []
    }

    private var pendingApps: [PendingIPA]
    {
        PendingIPAStore.shared.items
    }

    // MARK: - Views

    private lazy var segmentedTabsView = SegmentedTabsView(
        onSelect: { [weak self] tab in
            self?.selectTab(tab == 0 ? .pending : .installed)
        }
    )

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.backgroundColor = .clear
        tableView.separatorColor = ShellTheme.separator
        tableView.register(AppRowCell.self, forCellReuseIdentifier: AppRowCell.reuseIdentifier)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "EmptyCell")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        return tableView
    }()

    private lazy var addButton: UIButton = {
        // 默认浅底深加号，没点不自动变深变白；图标烘焙原色防冲白，按下才变主题色。
        let button = UIButton(type: .custom)
        button.setImage(ShellTheme.darkBarIcon("plus", pointSize: 22), for: .normal)
        button.setImage(ShellTheme.darkBarIcon("plus", pointSize: 22, color: ShellTheme.accentColor), for: .highlighted)
        button.backgroundColor = .white
        button.layer.borderWidth = 0.5
        button.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        button.layer.cornerRadius = 22
        button.accessibilityLabel = "添加应用"
        button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        button.addTarget(self, action: #selector(addButtonTapped), for: .touchUpInside)
        return button
    }()

    private lazy var renewAllButton: UIButton = {
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: "arrow.clockwise")
        configuration.imagePadding = 6
        configuration.baseBackgroundColor = ShellTheme.accentBackground
        configuration.baseForegroundColor = ShellTheme.accentColor
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return outgoing
        }

        let button = UIButton(configuration: configuration)
        button.setTitle(NSLocalizedString("Renew All", comment: ""), for: .normal)
        button.addTarget(self, action: #selector(renewAllButtonTapped), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let renewSpinner: UIActivityIndicatorView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        return spinner
    }()

    // MARK: - Lifecycle

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.055, green: 0.045, blue: 0.10, alpha: 1) : UIColor(red: 0.94, green: 0.91, blue: 0.99, alpha: 1) }
        view.layer.insertSublayer(backgroundGradientLayer, at: 0)
        applyBackgroundGradient()

        // 顶部不放单独的 Xix 导航标题：Xix 字直接叠在圣诞头图上，
        // 圣诞帽戴在字上、帽字一体（帽子由 XixChristmasHeaderView 自绘，
        // 帽檐约在 x 21–63 / y 31–41，字顶与帽檐相接）。
        navigationItem.title = nil
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
        navigationItem.rightBarButtonItem = ShellTheme.systemBarButton(
            symbol: "plus", accessibilityLabel: "添加应用") { [weak self] in self?.addButtonTapped() }

        view.addSubview(homeHeaderView)
        view.addSubview(segmentedTabsView)
        view.addSubview(tableView)

        // The standard tab bar is accounted for by the safe area; only a
        // small breathing room below the last row is needed.
        let bottomInset: CGFloat = 24
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)

        NSLayoutConstraint.activate([
            homeHeaderView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            homeHeaderView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            homeHeaderView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            homeHeaderView.heightAnchor.constraint(equalToConstant: 128),

            segmentedTabsView.topAnchor.constraint(equalTo: homeHeaderView.bottomAnchor),
            segmentedTabsView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            segmentedTabsView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            segmentedTabsView.heightAnchor.constraint(equalToConstant: 52),

            tableView.topAnchor.constraint(equalTo: segmentedTabsView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        try? fetchedResultsController.performFetch()

        NotificationCenter.default.addObserver(
            self, selector: #selector(pendingStoreDidChange),
            name: PendingIPAStore.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appProgressDidChange(_:)),
            name: AppManager.didChangeAppProgressNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(importAppDeepLink(_:)),
            name: AppDelegate.importAppDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyTheme),
            name: ShellTheme.accentDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(checkPendingPaidInstalls),
            name: UIApplication.didBecomeActiveNotification, object: nil)

        let refreshControl = UIRefreshControl()
        refreshControl.tintColor = ShellTheme.secondaryText
        refreshControl.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        updateCounts()
    }

    @objc private func pullToRefresh()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        try? fetchedResultsController.performFetch()
        tableView.reloadData()
        updateCounts()
        tableView.refreshControl?.endRefreshing()
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        // 头图贴顶：本页导航栏透明，只留系统液态玻璃加号
        let transparent = UINavigationBarAppearance()
        transparent.configureWithTransparentBackground()
        transparent.shadowColor = .clear
        navigationController?.navigationBar.standardAppearance = transparent
        navigationController?.navigationBar.scrollEdgeAppearance = transparent
        navigationController?.navigationBar.compactAppearance = transparent
        // Re-fetch: the first fetch may have run before the database finished
        // starting (first launch straight out of onboarding).
        try? fetchedResultsController.performFetch()
        tableView.reloadData()
        updateCounts()
        // Pick up operations that started while this tab was not visible
        // (e.g. a background refresh) so the popup shows them on return.
        recomputeInFlight()
        syncProgressPopup()
        checkPendingPaidInstalls()
    }

    /// 付费 OTA 系统不回报安装结果：自动检测桌面真装好没有，
    /// 检测到才激活新记录并停用同固定 ID 的旧记录；没检测到就
    /// 每 3 秒轮询等待（大包下载慢），不弹「桌面装好了吗」让用户选。
    /// 超过 30 分钟仍检测不到，按取消/安装失败处理：清掉挂起记录、
    /// 保留旧记录，同样不打扰用户。
    @objc private func checkPendingPaidInstalls()
    {
        let pendings = XixPaidSigning.pendingPaidInstalls
        guard !pendings.isEmpty else {
            pendingPaidInstallTimer?.invalidate()
            pendingPaidInstallTimer = nil
            return
        }
        if pendingPaidInstallTimer == nil {
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                self?.checkPendingPaidInstalls()
            }
            RunLoop.main.add(timer, forMode: .common)
            pendingPaidInstallTimer = timer
        }
        guard view.window != nil,
              progressPopup == nil,
              inFlightBundleIDs.isEmpty
        else { return }

        let context = DatabaseManager.shared.viewContext
        var didActivate = false
        for pending in pendings
        {
            let predicate = NSPredicate(
                format: "%K == %@",
                #keyPath(InstalledApp.bundleIdentifier), pending.originalBundleIdentifier
            )
            guard let app = InstalledApp.all(satisfying: predicate, in: context).first else {
                XixPaidSigning.removePendingPaidInstall(
                    originalBundleIdentifier: pending.originalBundleIdentifier)
                continue
            }
            if XixInstallDetector.isDetectedInstalled(pending) {
                app.isActive = true
                app.refreshedDate = Date()
                let conflictPredicate = NSPredicate(
                    format: "%K == %@ AND %K == YES",
                    #keyPath(InstalledApp.resignedBundleIdentifier), pending.resignedBundleIdentifier,
                    #keyPath(InstalledApp.isActive)
                )
                for other in InstalledApp.all(satisfying: conflictPredicate, in: context)
                where other.bundleIdentifier != pending.originalBundleIdentifier
                    && other.bundleIdentifier != StoreApp.altstoreAppID {
                    other.isActive = false
                }
                XixPaidSigning.removePendingPaidInstall(
                    originalBundleIdentifier: pending.originalBundleIdentifier)
                didActivate = true
            } else if Date().timeIntervalSince(pending.createdAt) > 30 * 60 {
                XixPaidSigning.removePendingPaidInstall(
                    originalBundleIdentifier: pending.originalBundleIdentifier)
            }
        }
        if didActivate {
            try? context.save()
            try? fetchedResultsController.performFetch()
            tableView.reloadData()
            updateCounts()
            selectTab(.installed)
        }
        if XixPaidSigning.pendingPaidInstalls.isEmpty {
            pendingPaidInstallTimer?.invalidate()
            pendingPaidInstallTimer = nil
        }
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        let appearance = ShellTabBarController.makeNavigationBarAppearance()
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance
        navigationController?.navigationBar.compactAppearance = appearance
    }

    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        return shellPreferredStatusBarStyle
    }

    // MARK: - Tabs

    private func selectTab(_ tab: Tab)
    {
        guard tab != selectedTab else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectedTab = tab
        segmentedTabsView.select(tab == .pending ? 0 : 1, animated: true)
        tableView.reloadData()
    }

    func showPendingTab()
    {
        selectTab(.pending)
    }

    private func updateCounts()
    {
        segmentedTabsView.setCounts(pending: pendingApps.count, installed: installedApps.count)
        segmentedTabsView.select(selectedTab == .pending ? 0 : 1, animated: false)
    }

    @objc private func pendingStoreDidChange()
    {
        updateCounts()
        if selectedTab == .pending
        {
            tableView.reloadData()
        }
    }

    /// An install/refresh progress was registered or cleared. Progress is
    /// set asynchronously (PipelineRunner runs detached, after a minimuxer
    /// readiness check), so a reload right after starting an operation
    /// would run too early — this notification is what makes the popup
    /// (and the row's busy spinner) appear as soon as the operation
    /// actually starts.
    @objc private func appProgressDidChange(_ notification: Notification)
    {
        // Posted on a background thread; hop to main before touching UI.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let bundleID = notification.userInfo?[AppManager.appProgressBundleIdentifierKey] as? String
            {
                self.updateInFlight(bundleID: bundleID)
                // Reload just the affected row when it is on screen;
                // off-screen rows pick up the busy spinner when they are
                // configured.
                let row: Int?
                switch self.selectedTab
                {
                case .pending:
                    row = self.pendingApps.firstIndex { $0.bundleIdentifier == bundleID }
                case .installed:
                    row = self.installedApps.firstIndex { $0.bundleIdentifier == bundleID }
                }
                if let row
                {
                    let indexPath = IndexPath(row: row, section: 0)
                    if self.tableView.indexPathsForVisibleRows?.contains(indexPath) == true
                    {
                        self.tableView.reloadRows(at: [indexPath], with: .none)
                    }
                }
            }
            else
            {
                self.recomputeInFlight()
                self.tableView.reloadData()
            }
            self.syncProgressPopup()
            // 付费 OTA 挂起记录可能刚写入：启动自动检测轮询。
            self.checkPendingPaidInstalls()
        }
    }

    // MARK: - Install progress popup

    /// In-flight progress for a bundle ID, or nil when idle, cancelled, or
    /// already complete. A multi-app group keeps a finished operation's
    /// Progress registered until the whole group ends, so fraction 1.0
    /// counts as done here (mirrors the old row's fractionCompleted < 1.0
    /// check).
    private func activeProgress(forBundleID bundleID: String) -> Progress?
    {
        guard let progress = AppManager.shared.refreshProgress(forBundleID: bundleID),
              progress.fractionCompleted < 1.0 else { return nil }
        return progress
    }

    private func updateInFlight(bundleID: String)
    {
        if activeProgress(forBundleID: bundleID) != nil
        {
            if !inFlightBundleIDs.contains(bundleID)
            {
                inFlightBundleIDs.append(bundleID)
            }
        }
        else
        {
            inFlightBundleIDs.removeAll { $0 == bundleID }
        }
    }

    /// Rescans the visible apps for in-flight operations. Used when a
    /// notification carries no bundle ID and when returning to this tab.
    private func recomputeInFlight()
    {
        var ids: [String] = []
        for item in pendingApps where activeProgress(forBundleID: item.bundleIdentifier) != nil
        {
            ids.append(item.bundleIdentifier)
        }
        for app in installedApps where activeProgress(forBundleID: app.bundleIdentifier) != nil
        {
            ids.append(app.bundleIdentifier)
        }
        // Preserve start order for entries already tracked, then append new ones.
        let known = inFlightBundleIDs.filter { ids.contains($0) }
        let fresh = ids.filter { !inFlightBundleIDs.contains($0) }
        inFlightBundleIDs = known + fresh
    }

    /// Shows the popup for the first in-flight operation, retargets it to
    /// the next one when the current app finishes (refresh-all), or
    /// dismisses it when nothing is in flight anymore.
    private func syncProgressPopup()
    {
        // Drop entries that finished without a notification (multi-app
        // groups clear progress only when the whole group ends).
        inFlightBundleIDs.removeAll { activeProgress(forBundleID: $0) == nil }

        guard let bundleID = inFlightBundleIDs.first else
        {
            dismissProgressPopup()
            return
        }

        if let popup = progressPopup
        {
            guard popup.bundleID != bundleID else { return }
            retargetProgressPopup(popup, to: bundleID)
            return
        }

        presentProgressPopup(for: bundleID)
    }

    private func presentProgressPopup(for bundleID: String)
    {
        guard let progress = activeProgress(forBundleID: bundleID) else { return }

        // Not on screen (e.g. the user is on the Me tab): viewWillAppear
        // picks the operation up when this tab returns.
        guard view.window != nil else { return }

        // Another modal is up (install dialog, permission review, …):
        // retry shortly instead of dropping the popup — progress
        // notifications only fire on start/end, so there may be no
        // second chance.
        if presentedViewController != nil
        {
            guard !progressPopupRetryPending else { return }
            progressPopupRetryPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.progressPopupRetryPending = false
                self?.syncProgressPopup()
            }
            return
        }

        let info = displayInfo(forBundleID: bundleID)
        let popup = InstallProgressPopupViewController(
            bundleID: bundleID,
            name: info.name,
            version: info.version,
            icon: info.icon,
            progress: progress,
            kind: operationKind(forBundleID: bundleID)
        )
        popup.onCompleted = { [weak self] in
            self?.syncProgressPopup()
        }
        progressPopup = popup
        present(popup, animated: true)
        loadPopupIconIfNeeded(forBundleID: bundleID, popup: popup)
    }

    private func retargetProgressPopup(_ popup: InstallProgressPopupViewController, to bundleID: String)
    {
        guard let progress = activeProgress(forBundleID: bundleID) else
        {
            // The next app finished before the retarget ran; re-sync
            // instead (its removeAll drops this entry first).
            syncProgressPopup()
            return
        }
        let info = displayInfo(forBundleID: bundleID)
        popup.retarget(
            bundleID: bundleID,
            name: info.name,
            version: info.version,
            icon: info.icon,
            progress: progress,
            kind: operationKind(forBundleID: bundleID)
        )
        loadPopupIconIfNeeded(forBundleID: bundleID, popup: popup)
    }

    private func dismissProgressPopup()
    {
        guard let popup = progressPopup else { return }
        progressPopup = nil
        popup.dismiss(animated: true)
    }

    /// Name, version, and icon for the popup. Installed apps use the cached
    /// icon (or a placeholder until it loads); pending apps use their
    /// stored icon; anything else falls back to the bundle ID.
    private func displayInfo(forBundleID bundleID: String) -> (name: String, version: String?, icon: UIImage?)
    {
        if let item = pendingApps.first(where: { $0.bundleIdentifier == bundleID })
        {
            return (item.name, item.version, PendingIPAStore.shared.icon(for: item))
        }
        if let app = installedApps.first(where: { $0.bundleIdentifier == bundleID || $0.resignedBundleIdentifier == bundleID })
        {
            let icon = iconCache.object(forKey: bundleID as NSString)
                ?? PendingIPAStore.placeholderIcon(for: app.name)
            return (app.name, app.version, icon)
        }
        // 改包名后查不到：显示原 IPA 的名称、版本和图标，不显示改后包名。
        if let item = pendingInstallDisplayItem
        {
            return (item.name, item.version, PendingIPAStore.shared.icon(for: item))
        }
        return (bundleID, nil, PendingIPAStore.placeholderIcon(for: bundleID))
    }

    /// Install-family operations register in installationProgress; refresh,
    /// re-sign, and friends register in refreshProgress. Only used for the
    /// popup's fallback stage text.
    private func operationKind(forBundleID bundleID: String) -> InstallProgressPopupViewController.OperationKind
    {
        AppManager.shared.installationProgress(forBundleID: bundleID) != nil ? .install : .refresh
    }

    /// Loads the real icon for an installed app shown in the popup when it
    /// is not cached yet (the popup starts with a placeholder).
    private func loadPopupIconIfNeeded(forBundleID bundleID: String, popup: InstallProgressPopupViewController)
    {
        guard iconCache.object(forKey: bundleID as NSString) == nil,
              let app = installedApps.first(where: { $0.bundleIdentifier == bundleID }) else { return }

        Task { @MainActor [weak self, weak popup] in
            guard let self else { return }
            let image = try? await app.loadIcon()
            let finalImage = image ?? PendingIPAStore.placeholderIcon(for: app.name)
            self.iconCache.setObject(finalImage, forKey: bundleID as NSString)

            // Only update the popup if it still shows the same app.
            guard let popup, popup.bundleID == bundleID,
                  self.progressPopup === popup else { return }
            popup.updateIcon(finalImage)
        }
    }

    @objc private func applyTheme()
    {
        renewAllButton.configuration?.baseBackgroundColor = ShellTheme.accentBackground
        renewAllButton.configuration?.baseForegroundColor = ShellTheme.accentColor
        segmentedTabsView.applyTheme()
        tableView.reloadData()
    }

    // MARK: - Import (.ipa deep links + picker)

    @objc private func importAppDeepLink(_ notification: Notification)
    {
        guard let url = notification.userInfo?[AppDelegate.importAppDeepLinkURLKey] as? URL else { return }
        importIPA(at: url)
    }

    private func importIPA(at url: URL)
    {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do
            {
                _ = try await PendingIPAStore.shared.add(from: url)
                self.selectTab(.pending)
            }
            catch
            {
                ToastView(error: error).show(in: self)
            }
        }
    }

    @objc private func addButtonTapped()
    {
        InstallAppDialog.presentSourceSelection(
            from: self,
            barButtonItem: navigationItem.rightBarButtonItem,
            onChooseFiles: { [weak self] in
                self?.presentDocumentPicker()
            },
            onConfirm: { [weak self] url in
                // Remote URL: download into the pending queue.
                self?.importIPA(at: url)
            }
        )
    }

    private func presentDocumentPicker()
    {
        let supportedTypes = UTType.types(tag: "ipa", tagClass: .filenameExtension, conformingTo: nil)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: supportedTypes, asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    // MARK: - Renew all

    @objc private func renewAllButtonTapped()
    {
        guard !isRefreshingAll else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let installedApps = InstalledApp.fetchAppsForRefreshingAll(in: DatabaseManager.shared.viewContext)
        guard !installedApps.isEmpty else
        {
            let error: Error
            if let altstoreApp = InstalledApp.fetchAltStore(in: DatabaseManager.shared.viewContext),
               let storeApp = altstoreApp.storeApp, storeApp.isPledgeRequired && !storeApp.isPledged
            {
                error = OperationError.pledgeInactive(appName: altstoreApp.name)
            }
            else
            {
                error = OperationError.noInstalledApps
            }
            ToastView(error: error).show(in: self)
            return
        }

        isRefreshingAll = true
        renewAllButton.isEnabled = false
        renewAllButton.setTitle(NSLocalizedString("Renewing…", comment: ""), for: .normal)
        renewSpinner.color = ShellTheme.accentColor
        renewSpinner.startAnimating()
        tableView.reloadData()

        let group = AppManager.shared.refresh(installedApps, presentingViewController: self)
        group.completionHandler = { [weak self] results in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshingAll = false
                self.renewAllButton.isEnabled = true
                self.renewAllButton.setTitle(NSLocalizedString("Renew All", comment: ""), for: .normal)
                self.renewSpinner.stopAnimating()
                self.tableView.reloadData()

                let failures = results.compactMapValues { (result) -> Error? in
                    switch result
                    {
                    case .failure(let error) where error is CancellationError: return nil
                    case .failure(let error): return error
                    case .success: return nil
                    }
                }

                guard !failures.isEmpty else { return }
                if failures.count == 1, let failure = failures.values.first
                {
                    ToastView(error: failure).show(in: self)
                }
                else
                {
                    let text = String(format: NSLocalizedString("%d apps failed to refresh", comment: ""), failures.count)
                    ToastView(text: text, detailText: nil, opensLog: true).show(in: self)
                }
            }
        }
    }

    // MARK: - Installed app actions

    /// 点已安装应用：弹应用操作半屏（详情字段 + 立即续签，
    /// 打开/重签/重装/删除保留在半屏底部，不丢旧功能）。
    private func presentActions(for installedApp: InstalledApp)
    {
        let icon = iconCache.object(forKey: installedApp.bundleIdentifier as NSString)
            ?? PendingIPAStore.placeholderIcon(for: installedApp.name)
        let detail = XixInstalledAppDetailViewController(
            app: installedApp,
            icon: icon,
            onRenew: { [weak self] in self?.refresh(installedApp) },
            onOpen: { [weak self] in self?.open(installedApp) },
            onResign: { [weak self] in self?.resign(installedApp) },
            onReinstall: { [weak self] in self?.reinstallFromCache(installedApp) },
            onShare: { [weak self] in self?.shareIPA(for: installedApp) },
            onDelete: { [weak self] in self?.deleteApp(installedApp) }
        )
        detail.modalPresentationStyle = .pageSheet
        if let sheet = detail.sheetPresentationController
        {
            // 半屏整体往上挪：默认停在 72% 高，底部按钮完整露出。
            if #available(iOS 16.0, *)
            {
                let tall = UISheetPresentationController.Detent.custom(identifier: .init("xixInstalledDetail")) { context in
                    context.maximumDetentValue * 0.72
                }
                sheet.detents = [tall, .large()]
                sheet.selectedDetentIdentifier = tall.identifier
            }
            else
            {
                sheet.detents = [.large()]
            }
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
        present(detail, animated: true)
        if iconCache.object(forKey: installedApp.bundleIdentifier as NSString) == nil
        {
            Task { @MainActor [weak self, weak detail] in
                let image = try? await installedApp.loadIcon()
                if let image
                {
                    self?.iconCache.setObject(image, forKey: installedApp.bundleIdentifier as NSString)
                    detail?.updateIcon(image)
                }
            }
        }
    }

    /// 分享已安装应用的 IPA（续签缓存包）；没有缓存包时如实提示。
    private func shareIPA(for installedApp: InstalledApp)
    {
        let url = installedApp.refreshedIPAURL
        guard FileManager.default.fileExists(atPath: url.path) else
        {
            ToastView(text: "暂无可分享的 IPA", detailText: "先续签一次生成缓存包后再分享。", opensLog: false).show(in: self)
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
        activity.popoverPresentationController?.permittedArrowDirections = []
        present(activity, animated: true)
    }

    private func open(_ installedApp: InstalledApp)
    {
        UIApplication.shared.open(installedApp.openAppURL) { [weak self] success in
            guard !success, let self else { return }
            ToastView(error: OperationError.openAppFailed(name: installedApp.name), opensLog: true).show(in: self)
        }
    }

    private func refresh(_ installedApp: InstalledApp)
    {
        guard AppManager.shared.refreshProgress(for: installedApp) == nil else { return }

        tableView.reloadData()
        let group = AppManager.shared.refresh([installedApp], presentingViewController: self)
        group.completionHandler = { [weak self] results in
            DispatchQueue.main.async {
                guard let self else { return }
                self.tableView.reloadData()
                if let failure = results.values.compactMap({ result -> Error? in
                    if case .failure(let error) = result, !(error is CancellationError) { return error }
                    return nil
                }).first
                {
                    ToastView(error: failure, opensLog: true).show(in: self)
                }
            }
        }
    }

    private func resign(_ installedApp: InstalledApp)
    {
        guard AppManager.shared.refreshProgress(for: installedApp) == nil else { return }

        tableView.reloadData()
        AppManager.shared.resign(installedApp, alternateIconMode: .preserve, presentingViewController: self) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.tableView.reloadData()
                switch result
                {
                case .failure(let error) where error is CancellationError:
                    break
                case .failure(let error):
                    ToastView(error: error, opensLog: true).show(in: self)
                case .success:
                    break
                }
            }
        }
    }

    private func reinstallFromCache(_ installedApp: InstalledApp)
    {
        InstallAppDialog.present(installedApp: installedApp, from: self) { [weak self] in
            guard let self else { return }
            guard AppManager.shared.installationProgress(for: installedApp) == nil else { return }

            self.tableView.reloadData()
            AppManager.shared.reinstall(installedApp, presentingViewController: self) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.tableView.reloadData()
                    switch result
                    {
                    case .failure(let error) where error is CancellationError:
                        break
                    case .failure(let error):
                        ToastView(error: error, opensLog: true).show(in: self)
                    case .success:
                        break
                    }
                }
            }
        }
    }

    private func deleteApp(_ installedApp: InstalledApp)
    {
        guard installedApp.isActive else { return }

        let appName = installedApp.name
        let title = String(format: NSLocalizedString("Delete “%@”?", comment: ""), appName)
        let message = String(format: NSLocalizedString("This will remove “%@” from Xix and erase any backup data for this app.", comment: ""), appName)

        let contentVC = DeleteAppAlertViewController()

        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertController.setValue(contentVC, forKey: "contentViewController")

        let actionTitleForState: (Bool) -> String = { isChecked in
            isChecked ? NSLocalizedString("Delete", comment: "") : NSLocalizedString("Remove", comment: "")
        }

        let confirmAction = UIAlertAction(title: actionTitleForState(contentVC.isChecked), style: .destructive) { [weak self] _ in
            guard let self else { return }
            let deleteFromDevice = contentVC.isChecked

            Task { @MainActor in
                if deleteFromDevice
                {
                    AppManager.shared.deleteApp(installedApp, presentingViewController: self) { [weak self] result in
                        switch result
                        {
                        case .success(let app):
                            try? app.managedObjectContext?.save()
                        case .failure(let error) where error is CancellationError:
                            break
                        case .failure(let error):
                            DispatchQueue.main.async {
                                guard let self else { return }
                                ToastView(error: error, opensLog: true).show(in: self)
                            }
                        }
                    }
                }
                else
                {
                    AppManager.shared.removeApp(installedApp, presentingViewController: self) { [weak self] result in
                        if case .failure(let error) = result
                        {
                            DispatchQueue.main.async {
                                guard let self else { return }
                                ToastView(error: error, opensLog: true).show(in: self)
                            }
                        }
                    }
                }
            }
        }

        contentVC.onToggle = { [weak confirmAction] isChecked in
            // UIAlertAction.title is get-only; update it via KVC like the
            // original MyAppsViewController does.
            confirmAction?.setValue(actionTitleForState(isChecked), forKey: "title")
        }

        alertController.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        alertController.addAction(confirmAction)
        present(alertController, animated: true)
    }

    // MARK: - Pending app install

    // Needs proper testing: end-to-end install of a queued .ipa on a real
    // device (pairing file + Apple ID sign-in), including the failure paths
    // (invalid .ipa, no pairing file, 3-app free-account limit).
    /// 点待安装应用：弹签名页半屏。签名身份（Apple ID / 付费证书）在
    /// 半屏内选，未选时底部按钮灰色禁用；点「签名并安装」后把选择写入
    /// XixPaidSigning，直接开始签名安装并弹出安装进度动画，不再多弹
    /// 一步「安装应用 是否继续」确认（PipelineRunner 据选择注入付费签名）。
    private func installPending(_ item: PendingIPA)
    {
        let sheet = XixSignCustomizeViewController(item: item) { [weak self] identity, customizedURL in
            guard let self else { return }
            switch identity
            {
            case .appleID:
                XixPaidSigning.selectAppleID()
            case .paidProfile(let profile):
                XixPaidSigning.selectPaidProfile(profile)
            }
            self.installIPA(url: customizedURL ?? PendingIPAStore.shared.ipaURL(for: item), item: item)
        }
        presentXixGlassSheet(sheet, detents: [.large()])
    }

    private func installIPA(url ipaURL: URL, item: PendingIPA)
    {
        // No extra "安装应用 是否继续" confirmation here: tapping
        // 「签名并安装」 in the sign sheet is the confirmation, so start
        // installing right away and let the install progress popup
        // (syncProgressPopup, driven by the progress notification) be
        // the next thing the user sees.
        tableView.reloadData()
        pendingInstallDisplayItem = item
        AppManager.shared.install(.url(ipaURL), presentingViewController: self) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingInstallDisplayItem = nil
                self.tableView.reloadData()
                switch result
                {
                case .success:
                    PendingIPAStore.shared.remove(item)
                    self.selectTab(.installed)
                case .failure(let error) where error is CancellationError:
                    break
                case .failure(let error):
                    ToastView(error: error, opensLog: true).show(in: self)
                }
            }
        }
    }

    // MARK: - Formatting

    static func formattedSize(_ bytes: Int64) -> String
    {
        guard bytes > 0 else { return "—" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func formattedImportDate(_ date: Date) -> String
    {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        if Calendar.current.isDateInToday(date)
        {
            formatter.dateFormat = "'今天' HH:mm"
        }
        else if Calendar.current.isDateInYesterday(date)
        {
            formatter.dateFormat = "'昨天' HH:mm"
        }
        else
        {
            formatter.dateFormat = "M月d日 HH:mm"
        }
        return formatter.string(from: date)
    }

    /// “3 天” -> “剩余 3 天”；已过期/今天到期/— 原样。
    static func remainingText(_ validityText: String) -> String
    {
        if validityText.hasSuffix("天"), validityText != "今天到期"
        {
            return "剩余 " + validityText
        }
        return validityText
    }

    // MARK: - Validity

    /// Days remaining until `expirationDate`, as shown on the right of an
    /// installed app row. Dates that cannot be real (no provisioning profile,
    /// e.g. in the Simulator) show an em dash instead of a bogus count.
    static func validity(for expirationDate: Date) -> (text: String, color: UIColor?)
    {
        let now = Date()
        let earliestPlausible = Date(timeIntervalSince1970: 1577836800) // 2020-01-01
        let latestPlausible = now.addingTimeInterval(366 * 24 * 60 * 60)
        guard expirationDate >= earliestPlausible, expirationDate <= latestPlausible else
        {
            return ("—", nil)
        }

        guard expirationDate > now else
        {
            return (NSLocalizedString("Expired", comment: ""), ShellTheme.expiredRed)
        }

        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: expirationDate)
        ).day ?? 0

        if days <= 0
        {
            return (NSLocalizedString("Expires Today", comment: ""), ShellTheme.expiredRed)
        }
        if days == 1
        {
            return (String(format: NSLocalizedString("%d Day", comment: ""), days), ShellTheme.expiredRed)
        }
        return (String(format: NSLocalizedString("%d Days", comment: ""), days), nil)
    }
}

// MARK: - UITableViewDataSource / Delegate

extension AppsViewController: UITableViewDataSource, UITableViewDelegate
{
    func numberOfSections(in tableView: UITableView) -> Int
    {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        switch selectedTab
        {
        case .pending: return max(pendingApps.count, 1)
        case .installed: return max(installedApps.count, 1)
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        switch selectedTab
        {
        case .pending:
            guard !pendingApps.isEmpty else
            {
                return emptyCell(
                    text: "暂无待安装应用，点右上角 + 导入 IPA。",
                    tableView: tableView, indexPath: indexPath)
            }
            let item = pendingApps[indexPath.row]
            let cell = tableView.dequeueReusableCell(withIdentifier: AppRowCell.reuseIdentifier, for: indexPath) as! AppRowCell
            cell.configureCardBackground(position: cardPosition(row: indexPath.row, count: pendingApps.count))
            let isBusy = AppManager.shared.refreshProgress(forBundleID: item.bundleIdentifier) != nil
                || AppManager.shared.installationProgress(forBundleID: item.bundleIdentifier) != nil
            cell.configure(
                icon: PendingIPAStore.shared.icon(for: item),
                name: item.name,
                version: item.version,
                bundleIdentifier: item.bundleIdentifier,
                status: Self.formattedSize(PendingIPAStore.shared.fileSize(for: item)),
                statusDetail: Self.formattedImportDate(item.addedDate),
                isBusy: isBusy
            )
            return cell

        case .installed:
            guard !installedApps.isEmpty else
            {
                return emptyCell(
                    text: "暂无已安装应用。",
                    tableView: tableView, indexPath: indexPath)
            }
            let app = installedApps[indexPath.row]
            let cell = tableView.dequeueReusableCell(withIdentifier: AppRowCell.reuseIdentifier, for: indexPath) as! AppRowCell
            cell.configureCardBackground(position: cardPosition(row: indexPath.row, count: installedApps.count))

            let validity = Self.validity(for: app.expirationDate)
            let isBusy = AppManager.shared.refreshProgress(for: app) != nil
                || AppManager.shared.installationProgress(for: app) != nil
            cell.configure(
                icon: iconCache.object(forKey: app.bundleIdentifier as NSString)
                    ?? PendingIPAStore.placeholderIcon(for: app.name),
                name: app.name,
                version: app.version,
                bundleIdentifier: app.resignedBundleIdentifier,
                status: Self.remainingText(validity.text),
                statusColor: validity.color,
                isBusy: isBusy
            )
            // Progress itself lives in the popup now; the row only shows
            // the busy spinner while an operation is in flight.
            loadIconIfNeeded(for: app, at: indexPath)
            return cell
        }
    }

    private func emptyCell(text: String, tableView: UITableView, indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "EmptyCell", for: indexPath)
        cell.backgroundColor = ShellTheme.card
        cell.textLabel?.text = text
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15, weight: .regular)
        cell.textLabel?.textColor = ShellTheme.secondaryText
        cell.textLabel?.textAlignment = .center
        cell.textLabel?.numberOfLines = 0
        cell.selectionStyle = .none
        cell.separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude)
        return cell
    }

    private func cardPosition(row: Int, count: Int) -> ShellCardPosition
    {
        if count == 1 { return .single }
        if row == 0 { return .top }
        if row == count - 1 { return .bottom }
        return .middle
    }

    private func loadIconIfNeeded(for app: InstalledApp, at indexPath: IndexPath)
    {
        let key = app.bundleIdentifier as NSString
        guard iconCache.object(forKey: key) == nil else { return }

        let objectID = app.objectID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let image = try? await app.loadIcon()
            let finalImage = image ?? PendingIPAStore.placeholderIcon(for: app.name)
            self.iconCache.setObject(finalImage, forKey: key)

            // Only update the cell if it still shows the same app.
            guard self.selectedTab == .installed,
                  indexPath.row < self.installedApps.count,
                  self.installedApps[indexPath.row].objectID == objectID,
                  let cell = self.tableView.cellForRow(at: indexPath) as? AppRowCell else { return }

            let validity = Self.validity(for: app.expirationDate)
            let isBusy = AppManager.shared.refreshProgress(for: app) != nil
                || AppManager.shared.installationProgress(for: app) != nil
            cell.configure(
                icon: finalImage,
                name: app.name,
                version: app.version,
                bundleIdentifier: app.resignedBundleIdentifier,
                status: Self.remainingText(validity.text),
                statusColor: validity.color,
                isBusy: isBusy
            )
        }
    }

    // 长按菜单（系统 context menu，iOS 26+ 为液态玻璃材质）+ 震动。
    func tableView(_ tableView: UITableView, willDisplayContextMenuWith configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?)
    {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration?
    {
        switch selectedTab
        {
        case .installed:
            guard indexPath.row < installedApps.count else { return nil }
            let app = installedApps[indexPath.row]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let detail = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { _ in
                    self?.presentActions(for: app)
                }
                let share = UIAction(title: "分享 IPA", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    self?.shareIPA(for: app)
                }
                return UIMenu(children: [detail, share])
            }

        case .pending:
            guard indexPath.row < pendingApps.count else { return nil }
            let item = pendingApps[indexPath.row]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let select = UIAction(title: "选择应用", image: UIImage(systemName: "checkmark.circle")) { _ in
                    self?.installPending(item)
                }
                let share = UIAction(title: "分享 IPA", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    guard let self else { return }
                    let url = PendingIPAStore.shared.ipaURL(for: item)
                    let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    activity.popoverPresentationController?.sourceView = self.view
                    activity.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
                    activity.popoverPresentationController?.permittedArrowDirections = []
                    self.present(activity, animated: true)
                }
                let remove = UIAction(title: "移除 IPA", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    PendingIPAStore.shared.remove(item)
                    self?.tableView.reloadData()
                }
                return UIMenu(children: [select, share, remove])
            }
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)

        switch selectedTab
        {
        case .pending:
            guard !pendingApps.isEmpty else { return }
            installPending(pendingApps[indexPath.row])
        case .installed:
            guard !installedApps.isEmpty else { return }
            presentActions(for: installedApps[indexPath.row])
        }
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool
    {
        // 待安装/已安装都不左滑删除；删除走长按菜单。
        return false
    }

    // Section header: the "Installed Apps" / "Pending Apps" heading row,
    // with the Renew All pill on the installed tab.
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        let container = UIView()

        let titleLabel = UILabel()
        titleLabel.font = ShellTheme.headingFont
        titleLabel.textColor = ShellTheme.primaryText
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = selectedTab == .installed
            ? NSLocalizedString("Installed Apps", comment: "")
            : NSLocalizedString("Pending Apps", comment: "")

        container.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        if selectedTab == .installed
        {
            renewAllButton.removeFromSuperview()
            container.addSubview(renewAllButton)
            container.addSubview(renewSpinner)
            NSLayoutConstraint.activate([
                renewAllButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                renewAllButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                renewSpinner.centerXAnchor.constraint(equalTo: renewAllButton.centerXAnchor),
                renewSpinner.centerYAnchor.constraint(equalTo: renewAllButton.centerYAnchor),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: renewAllButton.leadingAnchor, constant: -12),
            ])
        }

        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat
    {
        return 60
    }
}

// MARK: - NSFetchedResultsControllerDelegate

extension AppsViewController: NSFetchedResultsControllerDelegate
{
    func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>)
    {
        updateCounts()
        if selectedTab == .installed
        {
            tableView.reloadData()
        }
    }
}

// MARK: - UIDocumentPickerDelegate

extension AppsViewController: UIDocumentPickerDelegate
{
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
    {
        guard let url = urls.first else { return }
        importIPA(at: url)
    }
}

// MARK: - Segmented tabs

/// The Pending / Installed segmented tabs: two half-width buttons with a
/// magenta underline under the selected one, counts in smaller gray text.
private final class SegmentedTabsView: UIView
{
    private let onSelect: (Int) -> Void

    private var pendingCount = 0
    private var installedCount = 0
    private var selectedIndex = 1

    private lazy var pendingButton: UIButton = makeButton(index: 0)
    private lazy var installedButton: UIButton = makeButton(index: 1)

    private let underlineView: UIView = {
        let view = UIView()
        view.backgroundColor = ShellTheme.accentColor
        view.layer.cornerRadius = 2
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private var underlineLeadingConstraint: NSLayoutConstraint!
    private var underlineWidthConstraint: NSLayoutConstraint!

    init(onSelect: @escaping (Int) -> Void)
    {
        self.onSelect = onSelect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [pendingButton, installedButton])
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        addSubview(underlineView)
        underlineLeadingConstraint = underlineView.leadingAnchor.constraint(equalTo: leadingAnchor)
        underlineWidthConstraint = underlineView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            underlineView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            underlineView.heightAnchor.constraint(equalToConstant: 4),
            underlineLeadingConstraint,
            underlineWidthConstraint,
        ])

        updateTitles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeButton(index: Int) -> UIButton
    {
        let button = UIButton(type: .system)
        button.tag = index
        button.addTarget(self, action: #selector(buttonTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func buttonTapped(_ sender: UIButton)
    {
        select(sender.tag, animated: true)
        onSelect(sender.tag)
    }

    func setCounts(pending: Int, installed: Int)
    {
        pendingCount = pending
        installedCount = installed
        updateTitles()
    }

    func select(_ index: Int, animated: Bool)
    {
        selectedIndex = index
        updateTitles()

        let updateLayout = {
            let halfWidth = self.bounds.width / 2
            self.underlineLeadingConstraint.constant = CGFloat(index) * halfWidth
            self.underlineWidthConstraint.constant = halfWidth
            self.layoutIfNeeded()
        }

        if animated
        {
            UIView.animate(withDuration: 0.25, animations: updateLayout)
        }
        else
        {
            updateLayout()
        }
    }

    func applyTheme()
    {
        underlineView.backgroundColor = ShellTheme.accentColor
        updateTitles()
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        // Keep the underline aligned after rotations / size changes.
        let halfWidth = bounds.width / 2
        underlineLeadingConstraint.constant = CGFloat(selectedIndex) * halfWidth
        underlineWidthConstraint.constant = halfWidth
    }

    private func updateTitles()
    {
        pendingButton.setAttributedTitle(
            tabTitle(text: NSLocalizedString("Pending", comment: ""), count: pendingCount, selected: selectedIndex == 0),
            for: .normal)
        installedButton.setAttributedTitle(
            tabTitle(text: NSLocalizedString("Installed", comment: ""), count: installedCount, selected: selectedIndex == 1),
            for: .normal)
    }

    private func tabTitle(text: String, count: Int, selected: Bool) -> NSAttributedString
    {
        let titleColor = selected ? ShellTheme.accentColor : ShellTheme.secondaryText
        let title = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: ShellTheme.segmentTitleFont,
                .foregroundColor: titleColor,
            ])
        let countText = NSAttributedString(
            string: "  \(count)",
            attributes: [
                .font: ShellTheme.segmentCountFont,
                .foregroundColor: ShellTheme.secondaryText,
            ])
        title.append(countText)
        return title
    }
}
// MARK: - 已安装应用操作半屏

/// 点已安装应用弹出的操作半屏：版本/体积/签名账户或方式/本机私钥/
/// 描述文件/有效期/Bundle ID + 立即续签（真接现有续签逻辑）。
/// 打开/分享/重签/重装/删除保留在下方，不丢旧 actionSheet 的功能。
final class XixInstalledAppDetailViewController: UIViewController
{
    private let app: InstalledApp
    private let icon: UIImage?
    private weak var iconViewRef: UIImageView?

    func updateIcon(_ image: UIImage?)
    {
        if let image { iconViewRef?.image = image }
    }
    private let onRenew: () -> Void
    private let onOpen: () -> Void
    private let onResign: () -> Void
    private let onReinstall: () -> Void
    private let onShare: () -> Void
    private let onDelete: () -> Void

    init(app: InstalledApp, icon: UIImage?,
         onRenew: @escaping () -> Void,
         onOpen: @escaping () -> Void,
         onResign: @escaping () -> Void,
         onReinstall: @escaping () -> Void,
         onShare: @escaping () -> Void,
         onDelete: @escaping () -> Void)
    {
        self.app = app
        self.icon = icon
        self.onRenew = onRenew
        self.onOpen = onOpen
        self.onResign = onResign
        self.onReinstall = onReinstall
        self.onShare = onShare
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        let isSelfApp = app.bundleIdentifier == StoreApp.altstoreAppID
        let customProfile = app.customProvisioningProfile

        // 头部：图标 + 名称 + 剩余天数
        let iconView = UIImageView(image: icon)
        iconViewRef = iconView
        iconView.contentMode = .scaleAspectFill
        iconView.layer.cornerRadius = 16
        iconView.clipsToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let nameLabel = UILabel()
        nameLabel.text = app.name
        nameLabel.font = .systemFont(ofSize: 22, weight: .bold)
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.numberOfLines = 2

        let validity = AppsViewController.validity(for: app.expirationDate)
        let validityLabel = UILabel()
        validityLabel.text = AppsViewController.remainingText(validity.text)
        validityLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        validityLabel.textColor = validity.color ?? ShellTheme.accentColor

        let headerText = UIStackView(arrangedSubviews: [nameLabel, validityLabel])
        headerText.axis = .vertical
        headerText.spacing = 4
        headerText.alignment = .leading

        let header = UIStackView(arrangedSubviews: [iconView, headerText])
        header.axis = .horizontal
        header.spacing = 14
        header.alignment = .center

        // 详情字段
        let sizeBytes = Self.fileSize(at: app.refreshedIPAURL)
        let signingText: String
        if let customProfile
        {
            signingText = "付费证书 · \(customProfile.name)"
        }
        else if let appleID = app.team?.account?.appleID, !appleID.isEmpty
        {
            signingText = "Apple ID · \(appleID)"
        }
        else if let teamName = app.team?.name, !teamName.isEmpty
        {
            signingText = "Apple ID · \(teamName)"
        }
        else
        {
            signingText = "Apple ID 签名"
        }

        let hasPrivateKey: Bool
        if let customProfile
        {
            hasPrivateKey = ProfileManager.shared.getMatchingCertificate(for: customProfile) != nil
        }
        else
        {
            hasPrivateKey = FileManager.default.fileExists(atPath: app.signingCertificateURL.path)
        }

        let profileExpiration = customProfile?.expirationDate ?? app.expirationDate
        let profileValid = profileExpiration > Date()

        let expiryFormatter = DateFormatter()
        expiryFormatter.locale = Locale(identifier: "zh_Hans_CN")
        expiryFormatter.dateFormat = "yyyy年M月d日 HH:mm"

        let rows: [(String, String)] = [
            ("版本", app.buildVersion.isEmpty ? "v\(app.version)" : "v\(app.version)（\(app.buildVersion)）"),
            ("体积", AppsViewController.formattedSize(sizeBytes)),
            ("签名账户 / 方式", signingText),
            ("本机私钥", hasPrivateKey ? "已保存" : "未找到"),
            ("描述文件", profileValid ? "有效" : "已过期"),
            ("有效期至", expiryFormatter.string(from: app.expirationDate)),
            ("Bundle ID", app.resignedBundleIdentifier),
        ]
        let detailCard = Self.makeCard(rows: rows)

        // 立即续签（主题色按钮，真接现有 refresh 逻辑）
        let renewButton = UIButton(type: .system)
        renewButton.setTitle("立即续签", for: .normal)
        renewButton.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
        renewButton.tintColor = ShellTheme.onAccentColor
        renewButton.backgroundColor = ShellTheme.accentColor
        renewButton.setTitleColor(ShellTheme.onAccentColor, for: .normal)
        renewButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        renewButton.layer.cornerRadius = 14
        renewButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        renewButton.addTarget(self, action: #selector(renewTapped), for: .touchUpInside)

        var arranged: [UIView] = [header, detailCard, renewButton]

        if !isSelfApp
        {
            let secondary = UIStackView(arrangedSubviews: [
                Self.makeSecondaryButton(title: "打开应用", symbol: "arrow.up.forward.app", target: self, action: #selector(openTapped)),
                Self.makeSecondaryButton(title: "分享 IPA", symbol: "square.and.arrow.up", target: self, action: #selector(shareTapped)),
                Self.makeSecondaryButton(title: "重新签名", symbol: "signature", target: self, action: #selector(resignTapped)),
                Self.makeSecondaryButton(title: "重新安装", symbol: "arrow.down.app", target: self, action: #selector(reinstallTapped)),
            ])
            secondary.axis = .horizontal
            secondary.distribution = .fillEqually
            secondary.spacing = 10
            arranged.append(secondary)

            let deleteButton = UIButton(type: .system)
            deleteButton.setTitle("删除应用", for: .normal)
            deleteButton.setTitleColor(.systemRed, for: .normal)
            deleteButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
            deleteButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
            deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
            arranged.append(deleteButton)
        }

        let stack = UIStackView(arrangedSubviews: arranged)
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -40),
        ])
    }

    private static func fileSize(at url: URL) -> Int64
    {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
    }

    private static func makeCard(rows: [(String, String)]) -> UIView
    {
        let card = UIView()
        card.backgroundColor = ShellTheme.card
        card.layer.cornerRadius = 16

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        for (index, row) in rows.enumerated()
        {
            let titleLabel = UILabel()
            titleLabel.text = row.0
            titleLabel.font = .systemFont(ofSize: 15)
            titleLabel.textColor = ShellTheme.secondaryText
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            let valueLabel = UILabel()
            valueLabel.text = row.1
            valueLabel.font = .systemFont(ofSize: 15, weight: .medium)
            valueLabel.textColor = ShellTheme.primaryText
            valueLabel.textAlignment = .right
            valueLabel.numberOfLines = 0

            let rowStack = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
            rowStack.axis = .horizontal
            rowStack.spacing = 16
            rowStack.alignment = .center
            rowStack.isLayoutMarginsRelativeArrangement = true
            rowStack.layoutMargins = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
            stack.addArrangedSubview(rowStack)

            if index < rows.count - 1
            {
                let separator = UIView()
                separator.backgroundColor = ShellTheme.separator
                separator.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                stack.addArrangedSubview(separator)
            }
        }

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        return card
    }

    private static func makeSecondaryButton(title: String, symbol: String, target: Any, action: Selector) -> UIButton
    {
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePlacement = .top
        configuration.imagePadding = 5
        configuration.baseBackgroundColor = ShellTheme.card
        configuration.baseForegroundColor = ShellTheme.accentColor
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            return outgoing
        }
        let button = UIButton(configuration: configuration)
        button.setTitle(title, for: .normal)
        button.addTarget(target, action: action, for: .touchUpInside)
        return button
    }

    private func dismissThen(_ action: @escaping () -> Void)
    {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dismiss(animated: true, completion: action)
    }

    @objc private func renewTapped() { dismissThen(onRenew) }
    @objc private func openTapped() { dismissThen(onOpen) }
    @objc private func shareTapped() { dismissThen(onShare) }
    @objc private func resignTapped() { dismissThen(onResign) }
    @objc private func reinstallTapped() { dismissThen(onReinstall) }
    @objc private func deleteTapped() { dismissThen(onDelete) }
}


// MARK: - 系统液态玻璃弹窗

extension UIViewController
{
    /// iOS 系统液态玻璃半屏：pageSheet + 系统材质（iOS 26 UIGlassEffect，
    /// 低版本系统毛玻璃兜底），圆角与抓手用系统 sheet。
    func presentXixGlassSheet(_ sheet: UIViewController, detents: [UISheetPresentationController.Detent] = [.medium(), .large()])
    {
        sheet.modalPresentationStyle = .pageSheet
        if let presentation = sheet.sheetPresentationController
        {
            presentation.detents = detents
            presentation.prefersGrabberVisible = true
            presentation.preferredCornerRadius = 28
            presentation.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        sheet.view.backgroundColor = .clear
        sheet.view.tintColor = ShellTheme.accentColor
        let effect: UIVisualEffect
        if #available(iOS 26.0, *)
        {
            effect = UIGlassEffect(style: .regular)
        }
        else
        {
            effect = UIBlurEffect(style: .systemMaterial)
        }
        let glass = UIVisualEffectView(effect: effect)
        glass.translatesAutoresizingMaskIntoConstraints = false
        sheet.view.insertSubview(glass, at: 0)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: sheet.view.topAnchor),
            glass.leadingAnchor.constraint(equalTo: sheet.view.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: sheet.view.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: sheet.view.bottomAnchor),
        ])
        present(sheet, animated: true)
    }
}

// MARK: - 签名页半屏

/// 签名身份：Apple ID 或某个已导入的付费描述文件。
enum XixSigningIdentity
{
    case appleID
    case paidProfile(ALTProvisioningProfile)
}

/// 点待安装应用弹出的签名页半屏：状态 / 改名 / 换图标（照片·文件·原图）/
/// 选签名身份 / 改 Bundle ID / 提高内存限制 / 添加扩展插件 /
/// 底部按钮未选身份灰色禁用、选了变主题色「签名并安装」/ 移除 IPA。
/// 确认后走现有签名安装流程（父页面 installIPA）。
final class XixSignCustomizeViewController: UIViewController, PHPickerViewControllerDelegate, UIDocumentPickerDelegate
{
    private let item: PendingIPA
    private let completion: (XixSigningIdentity, URL?) -> Void

    private let profiles: [ALTProvisioningProfile] = XixPaidSigning.allProfiles()
    /// 0 = Apple ID，1... = profiles；nil = 未选（底部按钮禁用）。
    private var selectedIdentityIndex: Int?
    private var identityButtons: [UIButton] = []

    private let nameField = UITextField()
    private let bundleField = UITextField()
    private let iconView = UIImageView()
    private var pickedIcon: UIImage?
    private let statusLabel = UILabel()
    private let pluginStack = UIStackView()
    private var pluginURLs: [URL] = []
    private let memorySegmented = UISegmentedControl(items: ["自动开启", "关闭"])
    private let signButton = UIButton(type: .system)
    private let nameValueLabel = UILabel()
    private let iconValueLabel = UILabel()
    private let identityValueLabel = UILabel()
    private let bundleValueLabel = UILabel()
    private let memoryValueLabel = UILabel()
    private let pluginValueLabel = UILabel()
    private var identityListView: UIView?

    private enum PickerPurpose { case iconFile, plugin }
    private var pickerPurpose: PickerPurpose = .plugin

    init(item: PendingIPA, completion: @escaping (XixSigningIdentity, URL?) -> Void)
    {
        self.item = item
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background
        view.tintColor = ShellTheme.accentColor
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard)))

        let titleLabel = UILabel()
        titleLabel.text = "签名"
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText

        // 状态
        statusLabel.font = .systemFont(ofSize: 14)
        statusLabel.textColor = ShellTheme.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.text = "状态：待签名 · v\(item.version) · \(AppsViewController.formattedSize(PendingIPAStore.shared.fileSize(for: item)))"

        // App 名称（可改名）
        nameField.text = item.name
        nameField.placeholder = "App 名称"
        Self.styleField(nameField)

        // App 图标：照片 / 文件 / 原图
        iconView.image = PendingIPAStore.shared.icon(for: item)
        iconView.contentMode = .scaleAspectFill
        iconView.layer.cornerRadius = 16
        iconView.clipsToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let iconButtons = UIStackView(arrangedSubviews: [
            Self.makeSmallButton(title: "照片", symbol: "photo", target: self, action: #selector(pickIconFromPhotos)),
            Self.makeSmallButton(title: "文件", symbol: "folder", target: self, action: #selector(pickIconFromFiles)),
            Self.makeSmallButton(title: "原图", symbol: "arrow.uturn.backward", target: self, action: #selector(restoreOriginalIcon)),
        ])
        iconButtons.axis = .horizontal
        iconButtons.spacing = 10
        iconButtons.distribution = .fillEqually

        let iconRow = UIStackView(arrangedSubviews: [iconView, iconButtons])
        iconRow.axis = .horizontal
        iconRow.spacing = 14
        iconRow.alignment = .center

        // Bundle ID（可改，多开）
        bundleField.text = item.bundleIdentifier
        bundleField.placeholder = "Bundle ID"
        bundleField.autocapitalizationType = .none
        bundleField.autocorrectionType = .no
        bundleField.keyboardType = .asciiCapable
        Self.styleField(bundleField)

        let bundleHint = Self.makeHint("改 Bundle ID 可以多开；有通配描述文件时自动用通配那张，多应用共存不顶包；只有固定 ID 时才改成那个 ID 签名。")

        // 提高内存限制：自动开启 / 关闭（默认自动开启）
        let memoryKey = "xix.memoryLimitAuto.\(item.id)"
        let memoryAuto = UserDefaults.standard.object(forKey: memoryKey) == nil
            || UserDefaults.standard.bool(forKey: memoryKey)
        memorySegmented.selectedSegmentIndex = memoryAuto ? 0 : 1
        memorySegmented.selectedSegmentTintColor = ShellTheme.accentColor
        memorySegmented.setTitleTextAttributes([.foregroundColor: ShellTheme.onAccentColor], for: .selected)
        memorySegmented.addTarget(self, action: #selector(memorySegmentedChanged), for: .valueChanged)
        let memoryHint = Self.makeHint("实际内存权限以签名描述文件为准。")

        // 扩展 / 插件
        pluginStack.axis = .vertical
        pluginStack.spacing = 8
        let addPluginButton = Self.makeSmallButton(title: "添加插件", symbol: "plus.circle", target: self, action: #selector(addPluginTapped))
        let pluginHint = Self.makeHint("支持 .dylib / .deb / .zip / .framework / .bundle，签名时嵌入应用包。")
        refreshPluginList()

        // 移除 IPA
        let removeButton = UIButton(type: .system)
        removeButton.setTitle("移除 IPA", for: .normal)
        removeButton.setTitleColor(.systemRed, for: .normal)
        removeButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        removeButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        removeButton.addTarget(self, action: #selector(removeTapped), for: .touchUpInside)

        nameValueLabel.text = item.name
        iconValueLabel.text = "使用原图"
        identityValueLabel.text = "请选择"
        bundleValueLabel.text = item.bundleIdentifier
        memoryValueLabel.text = memorySegmented.selectedSegmentIndex == 0 ? "自动" : "关闭"
        pluginValueLabel.text = "0 个"
        let headerName = UILabel()
        headerName.text = item.name
        headerName.font = .systemFont(ofSize: 20, weight: .bold)
        headerName.textColor = ShellTheme.primaryText
        let headerSub = UILabel()
        headerSub.text = "v\(item.version) · \(AppsViewController.formattedSize(PendingIPAStore.shared.fileSize(for: item)))"
        headerSub.font = .systemFont(ofSize: 14)
        headerSub.textColor = ShellTheme.secondaryText
        let headerText = UIStackView(arrangedSubviews: [headerName, headerSub])
        headerText.axis = .vertical
        headerText.spacing = 3
        let headerRow = UIStackView(arrangedSubviews: [iconView, headerText])
        headerRow.axis = .horizontal
        headerRow.spacing = 14
        headerRow.alignment = .center
        let statusValue = UILabel()
        statusValue.text = "待签名"
        let extensionValue = UILabel()
        extensionValue.text = "无"
        let rowsCard = Self.makeRowsCard(rows: [
            Self.makeRow(title: "状态", valueLabel: statusValue, chevron: false, target: nil, action: nil),
            Self.makeRow(title: "App 名称", valueLabel: nameValueLabel, chevron: true, target: self, action: #selector(editNameTapped)),
            Self.makeRow(title: "App 图标", valueLabel: iconValueLabel, chevron: true, target: self, action: #selector(editIconTapped)),
            Self.makeRow(title: "签名身份", valueLabel: identityValueLabel, chevron: true, target: self, action: #selector(editIdentityTapped)),
            Self.makeRow(title: "Bundle ID", valueLabel: bundleValueLabel, chevron: true, target: self, action: #selector(editBundleTapped)),
            Self.makeRow(title: "提高内存限制", valueLabel: memoryValueLabel, chevron: true, target: self, action: #selector(editMemoryTapped)),
            Self.makeRow(title: "扩展", valueLabel: extensionValue, chevron: true, target: self, action: #selector(editPluginTapped)),
            Self.makeRow(title: "插件", valueLabel: pluginValueLabel, chevron: true, target: self, action: #selector(editPluginTapped)),
        ])
        identityListView = makeIdentityList()
        let stack = UIStackView(arrangedSubviews: [titleLabel, headerRow, rowsCard, removeButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.addSubview(stack)
        view.addSubview(scrollView)

        // 底部签名按钮：未选身份灰色禁用，选了变主题色
        signButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        signButton.layer.cornerRadius = 14
        signButton.translatesAutoresizingMaskIntoConstraints = false
        signButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        signButton.addTarget(self, action: #selector(signTapped), for: .touchUpInside)
        view.addSubview(signButton)
        updateSignButton()

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: signButton.topAnchor, constant: -12),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),

            signButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            signButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            signButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    // MARK: - 签名身份列表

    private func makeIdentityList() -> UIView
    {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10

        let appleIDText = Self.activeAppleID()
        let appleButton = makeIdentityButton(
            index: 0,
            title: "Apple ID 签名",
            subtitle: appleIDText.map { "\($0) · 7 天续签" } ?? "使用已登录的 Apple ID · 7 天续签",
            enabled: true)
        stack.addArrangedSubview(appleButton)

        if profiles.isEmpty
        {
            stack.addArrangedSubview(Self.makeHint("没有内置付费证书，必须自己导入：在「我的 → 付费证书」导入 p12 + 描述文件后可在这里选。"))
        }
        for (offset, profile) in profiles.enumerated()
        {
            let ready = XixPaidSigning.isReady(profile)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_Hans_CN")
            formatter.dateFormat = "yyyy年M月d日"
            var subtitle = "\(profile.teamName) · \(profile.bundleIdentifier)（\(XixPaidSigning.profileKindText(profile))）· 到期 \(formatter.string(from: profile.expirationDate))"
            if !ready
            {
                subtitle = profile.expirationDate <= Date() ? "描述文件已过期" : "缺少配对的 p12 私钥证书"
            }
            let button = makeIdentityButton(
                index: offset + 1,
                title: "付费证书：\(profile.name)",
                subtitle: subtitle,
                enabled: ready)
            stack.addArrangedSubview(button)
        }
        return stack
    }

    private func makeIdentityButton(index: Int, title: String, subtitle: String, enabled: Bool) -> UIButton
    {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = ShellTheme.card
        configuration.baseForegroundColor = enabled ? ShellTheme.primaryText : ShellTheme.secondaryText
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        configuration.titleAlignment = .leading
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 12

        let button = UIButton(configuration: configuration)
        button.tag = index
        button.isEnabled = enabled
        button.contentHorizontalAlignment = .leading
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: enabled ? ShellTheme.primaryText : ShellTheme.secondaryText,
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13),
            .foregroundColor: ShellTheme.secondaryText,
        ]
        let attributed = NSMutableAttributedString(string: title + "\n", attributes: titleAttributes)
        attributed.append(NSAttributedString(string: subtitle, attributes: subtitleAttributes))
        button.setAttributedTitle(attributed, for: .normal)
        button.titleLabel?.numberOfLines = 0
        button.setImage(UIImage(systemName: "circle"), for: .normal)
        button.addTarget(self, action: #selector(identityTapped(_:)), for: .touchUpInside)
        identityButtons.append(button)
        return button
    }

    @objc private func identityTapped(_ sender: UIButton)
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectedIdentityIndex = sender.tag
        for button in identityButtons
        {
            let selected = button.tag == sender.tag
            button.setImage(UIImage(systemName: selected ? "checkmark.circle.fill" : "circle"), for: .normal)
            button.configuration?.baseForegroundColor = selected ? ShellTheme.accentColor : ShellTheme.secondaryText
            button.configuration?.baseBackgroundColor = selected
                ? ShellTheme.accentBackground
                : ShellTheme.card
        }
        if sender.tag == 0
        {
            identityValueLabel.text = "Apple ID 签名"
        }
        else if profiles.indices.contains(sender.tag - 1)
        {
            identityValueLabel.text = "付费证书"
        }
        updateSignButton()
    }

    private func updateSignButton()
    {
        if selectedIdentityIndex == nil
        {
            signButton.setTitle("请选择签名账号或证书", for: .normal)
            signButton.backgroundColor = UIColor.systemGray.withAlphaComponent(0.35)
            signButton.setTitleColor(ShellTheme.secondaryText, for: .normal)
            signButton.isEnabled = false
        }
        else
        {
            signButton.setTitle("签名并安装", for: .normal)
            signButton.backgroundColor = ShellTheme.accentColor
            signButton.setTitleColor(ShellTheme.onAccentColor, for: .normal)
            signButton.isEnabled = true
        }
    }

    private static func activeAppleID() -> String?
    {
        let request = Account.fetchRequest()
        request.predicate = NSPredicate(format: "%K == YES", "isActiveAccount")
        let accounts = try? DatabaseManager.shared.viewContext.fetch(request)
        return accounts?.first?.appleID
    }

    // MARK: - 图标

    @objc private func pickIconFromPhotos()
    {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func pickIconFromFiles()
    {
        pickerPurpose = .iconFile
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func restoreOriginalIcon()
    {
        pickedIcon = nil
        iconValueLabel.text = "使用原图"
        iconView.image = PendingIPAStore.shared.icon(for: item)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult])
    {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            DispatchQueue.main.async {
                if let image = object as? UIImage
                {
                    self?.pickedIcon = image
                    self?.iconValueLabel.text = "已更换"
                    self?.iconView.image = image
                }
            }
        }
    }

    // MARK: - 插件

    @objc private func addPluginTapped()
    {
        pickerPurpose = .plugin
        let types = ["dylib", "deb", "zip", "framework", "bundle"]
            .compactMap { UTType(filenameExtension: $0) }
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types.isEmpty ? [.data] : types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
    {
        switch pickerPurpose
        {
        case .iconFile:
            guard let url = urls.first,
                  let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { return }
            pickedIcon = image
            iconValueLabel.text = "已更换"
            iconView.image = image

        case .plugin:
            // 先拷贝到临时目录，避免选择器临时文件被系统回收。
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("xix-plugins-\(item.id)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for url in urls
            {
                let destination = directory.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: destination)
                if (try? FileManager.default.copyItem(at: url, to: destination)) != nil
                {
                    pluginURLs.removeAll { $0.lastPathComponent == destination.lastPathComponent }
                    pluginURLs.append(destination)
                }
            }
            refreshPluginList()
        }
    }

    private func refreshPluginList()
    {
        for view in pluginStack.arrangedSubviews
        {
            pluginStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        pluginValueLabel.text = "\(pluginURLs.count) 个"
        if pluginURLs.isEmpty
        {
            pluginStack.addArrangedSubview(Self.makeHint("尚未添加插件。"))
            return
        }
        for (index, url) in pluginURLs.enumerated()
        {
            let label = UILabel()
            label.text = url.lastPathComponent
            label.font = .systemFont(ofSize: 14)
            label.textColor = ShellTheme.primaryText
            label.lineBreakMode = .byTruncatingMiddle

            let deleteButton = UIButton(type: .system)
            deleteButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
            deleteButton.tintColor = ShellTheme.secondaryText
            deleteButton.tag = index
            deleteButton.addTarget(self, action: #selector(removePluginTapped(_:)), for: .touchUpInside)
            deleteButton.setContentHuggingPriority(.required, for: .horizontal)

            let row = UIStackView(arrangedSubviews: [label, deleteButton])
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            pluginStack.addArrangedSubview(row)
        }
    }

    @objc private func removePluginTapped(_ sender: UIButton)
    {
        guard pluginURLs.indices.contains(sender.tag) else { return }
        pluginURLs.remove(at: sender.tag)
        refreshPluginList()
    }


    // MARK: - 分组行子半屏（系统液态玻璃）

    /// 改名 / 改 Bundle ID 子半屏：液态玻璃小半屏，打开自动聚焦全选，
    /// 键盘不挡按钮，即时校验（不合法保存禁用+红字提示），可恢复原值，
    /// 回车直接保存。校验返回 nil 表示合法，否则返回错误提示。
    private func presentEditSheet(title: String,
                                  field: UITextField,
                                  originalValue: String,
                                  restoreTitle: String,
                                  hint: String?,
                                  validate: @escaping (String) -> String?,
                                  onSave: @escaping (String) -> Void)
    {
        let sheet = UIViewController()
        let header = makeSubSheetHeader(title: title)

        let editField = UITextField()
        editField.text = field.text
        editField.placeholder = field.placeholder
        editField.autocapitalizationType = field.autocapitalizationType
        editField.autocorrectionType = field.autocorrectionType
        editField.keyboardType = field.keyboardType
        editField.returnKeyType = .done
        editField.clearButtonMode = .whileEditing
        Self.styleField(editField)

        let errorLabel = UILabel()
        errorLabel.font = .systemFont(ofSize: 13)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true

        let restore = Self.makeSmallButton(title: restoreTitle, symbol: "arrow.uturn.backward", target: self, action: #selector(dismissSubSheet))
        let cancel = Self.makeSmallButton(title: "取消", symbol: "xmark", target: self, action: #selector(dismissSubSheet))
        let save = UIButton(type: .system)
        save.setTitle("保存", for: .normal)
        save.backgroundColor = ShellTheme.accentColor
        save.setTitleColor(ShellTheme.onAccentColor, for: .normal)
        save.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        save.layer.cornerRadius = 12
        save.heightAnchor.constraint(equalToConstant: 48).isActive = true

        func currentValue() -> String
        {
            (editField.text ?? "").trimmingCharacters(in: .whitespaces)
        }
        func refreshValidation()
        {
            let error = validate(currentValue())
            errorLabel.text = error
            errorLabel.isHidden = error == nil
            save.isEnabled = error == nil
            save.alpha = error == nil ? 1 : 0.4
        }
        func doSave()
        {
            guard validate(currentValue()) == nil else
            {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                return
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onSave(currentValue())
            sheet.dismiss(animated: true)
        }

        restore.removeTarget(self, action: #selector(dismissSubSheet), for: .touchUpInside)
        restore.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            editField.text = originalValue
            refreshValidation()
        }, for: .touchUpInside)
        save.addAction(UIAction { _ in doSave() }, for: .touchUpInside)
        editField.addAction(UIAction { _ in refreshValidation() }, for: .editingChanged)
        editField.addAction(UIAction { _ in doSave() }, for: .editingDidEndOnExit)
        refreshValidation()

        let buttons = UIStackView(arrangedSubviews: [cancel, save])
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually
        var views: [UIView] = [header, editField, errorLabel]
        if let hint { views.append(Self.makeHint(hint)) }
        views.append(restore)
        views.append(buttons)
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        sheet.view.addSubview(stack)
        let backButton = makeSubSheetBackButton()
        sheet.view.addSubview(backButton)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: sheet.view.safeAreaLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: sheet.view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: sheet.view.trailingAnchor, constant: -20),
            // 键盘弹起时按钮不被挡住
            stack.bottomAnchor.constraint(lessThanOrEqualTo: backButton.topAnchor, constant: -14),
            backButton.leadingAnchor.constraint(equalTo: sheet.view.leadingAnchor, constant: 20),
            backButton.trailingAnchor.constraint(equalTo: sheet.view.trailingAnchor, constant: -20),
            backButton.bottomAnchor.constraint(equalTo: sheet.view.keyboardLayoutGuide.topAnchor, constant: -16),
        ])
        if #available(iOS 16.0, *)
        {
            let detent = UISheetPresentationController.Detent.custom(identifier: .init("xixEditSheet")) { _ in 430 }
            presentXixGlassSheet(sheet, detents: [detent, .medium()])
        }
        else
        {
            presentXixGlassSheet(sheet, detents: [.medium()])
        }
        // 呈现动画后再聚焦，避免键盘弹不出来；全选方便直接改
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak editField] in
            editField?.becomeFirstResponder()
            editField?.selectAll(nil)
        }
    }

    @objc private func dismissSubSheet() { presentedViewController?.dismiss(animated: true) }

    @objc private func editNameTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presentEditSheet(title: "修改 App 名称",
                         field: nameField,
                         originalValue: item.name,
                         restoreTitle: "恢复原名",
                         hint: "改的是装到桌面后显示的名字。",
                         validate: { $0.isEmpty ? "App 名称不能为空。" : nil }) { [weak self] value in
            self?.nameField.text = value
            self?.nameValueLabel.text = value
        }
    }

    @objc private func editBundleTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        var hint = "改 Bundle ID 可以多开。"
        if let index = selectedIdentityIndex, index > 0, profiles.indices.contains(index - 1)
        {
            hint += "使用证书的 Bundle ID 签名：\(profiles[index - 1].bundleIdentifier)"
        }
        presentEditSheet(title: "修改 Bundle ID",
                         field: bundleField,
                         originalValue: item.bundleIdentifier,
                         restoreTitle: "恢复原 ID",
                         hint: hint,
                         validate: { value in
                             // 与签名时同一口径：至少一段点分隔、无空格、每段字母数字或连字符
                             let parts = value.split(separator: ".", omittingEmptySubsequences: false)
                             let valid = parts.count >= 2 && parts.allSatisfy { part in
                                 !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                             }
                             return valid ? nil : "Bundle ID 格式不正确，应类似 com.example.app。"
                         }) { [weak self] value in
            self?.bundleField.text = value
            self?.bundleValueLabel.text = value
        }
    }

    /// 子半屏顶部：只有标题，返回放到页面底部大按钮。
    private func makeSubSheetHeader(title: String) -> UIView
    {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText
        return titleLabel
    }

    /// 子半屏底部大「返回」按钮：和签名页底部「签名并安装」同款
    /// （主题色大按钮、高 52、圆角 14），点返回回签名半屏。
    private func makeSubSheetBackButton() -> UIButton
    {
        let back = UIButton(type: .system)
        back.setTitle("返回", for: .normal)
        back.backgroundColor = ShellTheme.accentColor
        back.setTitleColor(ShellTheme.onAccentColor, for: .normal)
        back.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        back.layer.cornerRadius = 14
        back.translatesAutoresizingMaskIntoConstraints = false
        back.heightAnchor.constraint(equalToConstant: 52).isActive = true
        back.addTarget(self, action: #selector(backFromSubSheet), for: .touchUpInside)
        return back
    }

    @objc private func backFromSubSheet()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presentedViewController?.dismiss(animated: true)
    }

    private func presentListSheet(title: String, content: UIView, hint: String?)
    {
        let sheet = UIViewController()
        var views: [UIView] = [makeSubSheetHeader(title: title), content]
        if let hint { views.append(Self.makeHint(hint)) }
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        sheet.view.addSubview(scroll)
        let backButton = makeSubSheetBackButton()
        sheet.view.addSubview(backButton)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: sheet.view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: sheet.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: sheet.view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: backButton.topAnchor, constant: -12),
            backButton.leadingAnchor.constraint(equalTo: sheet.view.leadingAnchor, constant: 20),
            backButton.trailingAnchor.constraint(equalTo: sheet.view.trailingAnchor, constant: -20),
            backButton.bottomAnchor.constraint(equalTo: sheet.view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
        ])
        presentXixGlassSheet(sheet, detents: [.medium(), .large()])
    }

    @objc private func editIdentityTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard let identityListView else { return }
        presentListSheet(title: "签名身份", content: identityListView, hint: "Apple ID 签名需回环续签；付费证书直接安装。")
    }

    @objc private func editIconTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let iconButtons = [
            Self.makeSmallButton(title: "照片", symbol: "photo", target: self, action: #selector(pickIconFromPhotos)),
            Self.makeSmallButton(title: "文件", symbol: "folder", target: self, action: #selector(pickIconFromFiles)),
            Self.makeSmallButton(title: "原图", symbol: "arrow.uturn.backward", target: self, action: #selector(restoreOriginalIcon)),
        ]
        for button in iconButtons
        {
            button.heightAnchor.constraint(equalToConstant: 52).isActive = true
        }
        let buttons = UIStackView(arrangedSubviews: iconButtons)
        buttons.axis = .vertical
        buttons.spacing = 12
        buttons.distribution = .fill
        presentListSheet(title: "App 图标", content: buttons, hint: nil)
    }

    @objc private func editMemoryTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presentListSheet(title: "提高内存限制", content: memorySegmented, hint: "实际内存权限以签名描述文件为准。")
    }

    @objc private func editPluginTapped()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let add = Self.makeSmallButton(title: "添加插件", symbol: "plus.circle", target: self, action: #selector(addPluginTapped))
        let content = UIStackView(arrangedSubviews: [pluginStack, add])
        content.axis = .vertical
        content.spacing = 12
        presentListSheet(title: "管理插件", content: content, hint: ".dylib · .deb · .zip · .framework · .bundle")
    }

    private static func makeRowsCard(rows: [UIView]) -> UIView
    {
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 0
        let card = UIView()
        card.backgroundColor = ShellTheme.card.withAlphaComponent(0.72)
        card.layer.cornerRadius = 18
        card.clipsToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        return card
    }

    private static func makeRow(title: String, valueLabel: UILabel, chevron: Bool, target: Any?, action: Selector?) -> UIView
    {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 16)
        titleLabel.textColor = ShellTheme.primaryText
        valueLabel.font = .systemFont(ofSize: 15)
        valueLabel.textColor = ShellTheme.secondaryText
        valueLabel.textAlignment = .right
        valueLabel.lineBreakMode = .byTruncatingMiddle
        var views: [UIView] = [titleLabel, valueLabel]
        if chevron
        {
            let arrow = UIImageView(image: UIImage(systemName: "chevron.right"))
            arrow.tintColor = ShellTheme.secondaryText
            arrow.setContentHuggingPriority(.required, for: .horizontal)
            views.append(arrow)
        }
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        let button = UIButton(type: .system)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        button.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        if let target, let action
        {
            button.addTarget(target, action: action, for: .touchUpInside)
        }
        else
        {
            button.isEnabled = false
        }
        return button
    }

    // MARK: - 其它控件

    @objc private func memorySegmentedChanged()
    {
        memoryValueLabel.text = memorySegmented.selectedSegmentIndex == 0 ? "自动" : "关闭"
        UserDefaults.standard.set(memorySegmented.selectedSegmentIndex == 0,
                                  forKey: "xix.memoryLimitAuto.\(item.id)")
    }

    @objc private func dismissKeyboard()
    {
        view.endEditing(true)
    }

    @objc private func removeTapped()
    {
        let alert = UIAlertController(
            title: "移除 IPA？",
            message: "将从待安装列表删除「\(item.name)」的 IPA 文件。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "移除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            PendingIPAStore.shared.remove(self.item)
            self.dismiss(animated: true)
        })
        present(alert, animated: true)
    }

    // MARK: - 签名

    @objc private func signTapped()
    {
        guard let selectedIdentityIndex else { return }

        let newName = (nameField.text ?? "").trimmingCharacters(in: .whitespaces)
        var newBundle = (bundleField.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty else
        {
            showAlert("App 名称不能为空。")
            return
        }
        guard newBundle.contains("."), !newBundle.contains(" ") else
        {
            showAlert("Bundle ID 格式不正确，应类似 com.example.app。")
            return
        }

        let identity: XixSigningIdentity
        if selectedIdentityIndex == 0
        {
            identity = .appleID
        }
        else
        {
            let profile = profiles[selectedIdentityIndex - 1]
            if !XixPaidSigning.isWildcardProfile(profile),
               !XixPaidSigning.profile(profile, matches: newBundle)
            {
                // 描述文件只覆盖固定 ID：自动把包名改成它覆盖的 ID 再签，
                // 不拦下让用户手动改（通配描述文件不会走到这里）。
                newBundle = profile.bundleIdentifier
                bundleField.text = newBundle
            }
            identity = .paidProfile(profile)
        }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let changed = newName != item.name
            || newBundle != item.bundleIdentifier
            || pickedIcon != nil
            || !pluginURLs.isEmpty
        guard changed else
        {
            dismiss(animated: true) { self.completion(identity, nil) }
            return
        }

        signButton.isEnabled = false
        signButton.setTitle("正在改包…", for: .normal)
        let sourceURL = PendingIPAStore.shared.ipaURL(for: item)
        let icon = pickedIcon
        let plugins = pluginURLs
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = try? Self.rewriteIPA(
                at: sourceURL, name: newName, bundleID: newBundle, icon: icon, plugins: plugins)
            DispatchQueue.main.async {
                guard let self else { return }
                if let result
                {
                    self.dismiss(animated: true) { self.completion(identity, result) }
                }
                else
                {
                    self.updateSignButton()
                    self.showAlert("改包失败：请检查 Bundle ID 格式与插件文件（.deb 需先解包，添加里面的 .dylib）。")
                }
            }
        }
    }

    private func showAlert(_ message: String)
    {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    /// 改名 / 改 Bundle ID / 换图标 / 嵌入插件后重新打包 IPA。
    /// 插件只嵌入包内（.framework 进 Frameworks/，.dylib/.bundle 进包根目录，
    /// .zip 解包后取其中的插件）；底座没有 dylib 加载命令注入，
    /// 嵌入不等于自动加载，见汇报说明。
    private static func rewriteIPA(at ipaURL: URL, name: String, bundleID: String,
                                   icon: UIImage?, plugins: [URL]) throws -> URL
    {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("xix-custom-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let appURL = try fm.unzipAppBundle(at: ipaURL, to: work)
        let plistURL = appURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        if !name.isEmpty
        {
            plist["CFBundleDisplayName"] = name
            plist["CFBundleName"] = name
        }
        if !bundleID.isEmpty
        {
            plist["CFBundleIdentifier"] = bundleID
        }
        if let icon, let png = icon.pngData()
        {
            var names: [String] = ["AppIcon60x60@2x.png", "AppIcon60x60@3x.png", "Icon.png"]
            if let icons = plist["CFBundleIcons"] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String]
            {
                names += files.map { $0.hasSuffix(".png") ? $0 : $0 + ".png" }
            }
            for file in Set(names)
            {
                try? png.write(to: appURL.appendingPathComponent(file))
            }
        }
        let newData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try newData.write(to: plistURL)

        for plugin in plugins
        {
            try embedPlugin(at: plugin, into: appURL)
        }
        return try fm.zipAppBundle(at: appURL)
    }

    private static func embedPlugin(at pluginURL: URL, into appURL: URL) throws
    {
        let fm = FileManager.default
        switch pluginURL.pathExtension.lowercased()
        {
        case "dylib", "bundle":
            let destination = appURL.appendingPathComponent(pluginURL.lastPathComponent)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: pluginURL, to: destination)

        case "framework":
            let frameworksURL = appURL.appendingPathComponent("Frameworks", isDirectory: true)
            try fm.createDirectory(at: frameworksURL, withIntermediateDirectories: true)
            let destination = frameworksURL.appendingPathComponent(pluginURL.lastPathComponent)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: pluginURL, to: destination)

        case "zip":
            let extractURL = fm.temporaryDirectory
                .appendingPathComponent("xix-plugin-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: extractURL, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: extractURL) }
            try fm.unzipArchive(at: pluginURL, to: extractURL)
            guard let enumerator = fm.enumerator(at: extractURL, includingPropertiesForKeys: nil) else { return }
            var embedded = false
            for case let fileURL as URL in enumerator
            {
                let ext = fileURL.pathExtension.lowercased()
                guard ["dylib", "framework", "bundle"].contains(ext) else { continue }
                // 跳过 framework/bundle 内部的嵌套文件，只嵌最外层。
                let relative = fileURL.path.replacingOccurrences(of: extractURL.path + "/", with: "")
                let components = relative.split(separator: "/").dropLast()
                if components.contains(where: { $0.hasSuffix(".framework") || $0.hasSuffix(".bundle") })
                {
                    continue
                }
                try embedPlugin(at: fileURL, into: appURL)
                embedded = true
                if ext != "dylib"
                {
                    enumerator.skipDescendants()
                }
            }
            if !embedded
            {
                throw CocoaError(.fileReadCorruptFile)
            }

        default:
            // .deb 是 ar 包，底座无解析器：如实失败，不假装嵌入成功。
            throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    // MARK: - 小控件工厂

    private static func styleField(_ field: UITextField)
    {
        field.borderStyle = .roundedRect
        field.backgroundColor = ShellTheme.card
        field.textColor = ShellTheme.primaryText
        field.font = .systemFont(ofSize: 16)
        field.heightAnchor.constraint(equalToConstant: 48).isActive = true
    }

    private static func makeSectionTitle(_ text: String) -> UILabel
    {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 15, weight: .bold)
        label.textColor = ShellTheme.primaryText
        return label
    }

    private static func makeHint(_ text: String) -> UILabel
    {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13)
        label.textColor = ShellTheme.secondaryText
        label.numberOfLines = 0
        return label
    }

    private static func makeSmallButton(title: String, symbol: String, target: Any, action: Selector) -> UIButton
    {
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 5
        configuration.baseBackgroundColor = ShellTheme.card
        configuration.baseForegroundColor = ShellTheme.accentColor
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            return outgoing
        }
        let button = UIButton(configuration: configuration)
        button.setTitle(title, for: .normal)
        button.addTarget(target, action: action, for: .touchUpInside)
        return button
    }
}

#endif
