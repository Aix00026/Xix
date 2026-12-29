//
//  SourcesViewController.swift
//  AltStore
//
//  Created by Riley Testut on 3/17/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//
//  Xix 源页：左上大标题只写「软件源」三字（无任何装饰），右上胶囊
//  （下载中心 + 添加源），搜索框，「我的应用源」卡片列表；内置 Aix
//  固定第一项、不可删、不可分享地址，点进 Aix 详情（本文件下半部）。
//  普通自加源保留原有添加 / 删除 / 详情（storyboard segue 不动）。
//  storyboard 仍以 collectionViewController 实例化本类，所以保留
//  UICollectionViewController 壳与原 FetchedResults 数据源，界面用
//  叠加的卡片表格呈现，collection 本身不滚动、不露面。
//

@preconcurrency import UIKit
import CoreData
import Nuke

private extension UIAction.Identifier
{
    static let showDetails = UIAction.Identifier("io.sidestore.showDetails")
    static let showError = UIAction.Identifier("io.sidestore.showError")
}

final class SourcesViewController: UICollectionViewController
{
    var deepLinkSourceURL: URL? {
        didSet {
            self.handleAddSourceDeepLink()
        }
    }

    private lazy var dataSource = self.makeDataSource()

    private weak var _installingApp: StoreApp?

    // Xix 源页界面
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let searchController = UISearchController(searchResultsController: nil)
    private var searchQuery = ""

    /// 内置 Aix 的应用数 / 图标：先用上次缓存，再拉 preview 更新。
    private var aixAppCount: Int? = {
        let count = UserDefaults.standard.integer(forKey: "xix.aixPreviewCount")
        return count > 0 ? count : nil
    }()
    private var aixIconURL: URL? = UserDefaults.standard.string(forKey: "xix.aixPreviewIconURL")
        .flatMap { URL(string: $0) }
    private var aixSummaryFailed = false
    private var lastSummaryLoad: Date?

    private enum Row
    {
        case aix
        case source(Source)
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()

        // 左上就是「软件源」三个字，不要别的标题装饰。
        // 系统大标题在真机上只占位不显示字（与「我的」页同问题），
        // 改自绘左上标题，不依赖系统大标题。
        #if !os(tvOS)
        navigationItem.largeTitleDisplayMode = .never
        #endif
        navigationItem.title = nil
        navigationItem.backButtonDisplayMode = .minimal
        let sourceTitleLabel = UILabel()
        sourceTitleLabel.text = "软件源"
        sourceTitleLabel.font = .systemFont(ofSize: 28, weight: .bold)
        sourceTitleLabel.textColor = ShellTheme.primaryText
        sourceTitleLabel.sizeToFit()
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: sourceTitleLabel)

        #if os(iOS)
        navigationItem.rightBarButtonItems = [
            ShellTheme.systemBarButton(symbol: "plus", accessibilityLabel: "添加软件源") { [weak self] in self?.addSourceTapped() },
            ShellTheme.systemBarButton(symbol: "arrow.down.circle", accessibilityLabel: "下载中心") { [weak self] in self?.openDownloadCenter() },
        ]
        #endif

        let layout = self.makeLayout()
        self.collectionView.collectionViewLayout = layout
        self.navigationController?.view.tintColor = XixSourceUI.blue

        self.collectionView.register(AppBannerCollectionViewCell.self, forCellWithReuseIdentifier: CellContentGenericCellIdentifier)
        self.collectionView.dataSource = self.dataSource
        self.collectionView.prefetchDataSource = self.dataSource
        self.dataSource.contentView = self.collectionView
        self.collectionView.allowsSelectionDuringEditing = false
        self.collectionView.isScrollEnabled = false
        self.collectionView.alwaysBounceVertical = false

        view.backgroundColor = ShellTheme.background
        collectionView.backgroundColor = ShellTheme.background
        navigationController?.view.backgroundColor = ShellTheme.background
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = ShellTheme.background
        navAppearance.shadowColor = .clear
        navAppearance.titleTextAttributes = [.foregroundColor: ShellTheme.primaryText]
        navAppearance.largeTitleTextAttributes = [.foregroundColor: ShellTheme.primaryText]
        navigationItem.standardAppearance = navAppearance
        navigationItem.scrollEdgeAppearance = navAppearance
        navigationItem.compactAppearance = navAppearance

        // 搜索框：搜索应用或软件源
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.placeholder = "搜索应用或软件源"
        searchController.searchBar.tintColor = XixSourceUI.blue
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        // 「我的应用源」卡片列表
        tableView.backgroundColor = ShellTheme.background
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(XixSourceCardCell.self, forCellReuseIdentifier: "XixSourceCardCell")
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: collectionView.frameLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: collectionView.frameLayoutGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: collectionView.frameLayoutGuide.bottomAnchor),
        ])

        let refreshControl = UIRefreshControl()
        refreshControl.tintColor = ShellTheme.secondaryText
        refreshControl.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        emptyLabel.text = "没有找到相关应用或软件源"
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = ShellTheme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        tableView.backgroundView = emptyLabel

        NotificationCenter.default.addObserver(self, selector: #selector(SourcesViewController.showInstallingAppToastView(_:)), name: AppManager.willInstallAppFromNewSourceNotification, object: nil)

        self.update()
        loadAixSummary()
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        // 激活状态 / 源列表可能在详情页变过，回来刷新一遍。
        self.update()
        // 应用数 / 图标也跟着更新（60 秒内不重复拉，避免切页刷网络）。
        if lastSummaryLoad.map({ Date().timeIntervalSince($0) > 60 }) ?? true
        {
            loadAixSummary()
        }
    }

    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)
        self.handleAddSourceDeepLink()
    }

    /// 右上胶囊：下载中心图标 + 加号添加源（去掉旧的 Aix 文字按钮）。
    private func makeCapsuleBarView() -> UIView
    {
        // 默认浅底深图标，没点不自动变深变白；图标烘焙原色防液态玻璃冲白，按下才变主题色。
        let capsule = UIView()
        capsule.backgroundColor = .white
        capsule.layer.cornerRadius = 18
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor

        let downloadButton = UIButton(type: .custom)
        downloadButton.setImage(ShellTheme.darkBarIcon("arrow.down.circle", pointSize: 22), for: .normal)
        downloadButton.setImage(ShellTheme.darkBarIcon("arrow.down.circle", pointSize: 22, color: ShellTheme.accentColor), for: .highlighted)
        downloadButton.accessibilityLabel = "下载中心"
        downloadButton.addTarget(self, action: #selector(openDownloadCenter), for: .touchUpInside)

        let addButton = UIButton(type: .custom)
        addButton.setImage(ShellTheme.darkBarIcon("plus", pointSize: 20), for: .normal)
        addButton.setImage(ShellTheme.darkBarIcon("plus", pointSize: 20, color: ShellTheme.accentColor), for: .highlighted)
        addButton.accessibilityLabel = "添加软件源"
        addButton.addTarget(self, action: #selector(addSourceTapped), for: .touchUpInside)

        let divider = UIView()
        divider.backgroundColor = UIColor.black.withAlphaComponent(0.15)

        for subview in [downloadButton, divider, addButton]
        {
            subview.translatesAutoresizingMaskIntoConstraints = false
            capsule.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            capsule.widthAnchor.constraint(equalToConstant: 92),
            capsule.heightAnchor.constraint(equalToConstant: 36),
            downloadButton.leadingAnchor.constraint(equalTo: capsule.leadingAnchor),
            downloadButton.topAnchor.constraint(equalTo: capsule.topAnchor),
            downloadButton.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
            downloadButton.widthAnchor.constraint(equalToConstant: 45),
            divider.leadingAnchor.constraint(equalTo: downloadButton.trailingAnchor),
            divider.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            divider.widthAnchor.constraint(equalToConstant: 0.5),
            divider.heightAnchor.constraint(equalToConstant: 20),
            addButton.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            addButton.trailingAnchor.constraint(equalTo: capsule.trailingAnchor),
            addButton.topAnchor.constraint(equalTo: capsule.topAnchor),
            addButton.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
        ])
        return capsule
    }


    @objc private func openDownloadCenter()
    {
        XixSourceUI.haptic()
        XixSourceUI.presentHalfSheet(XixDownloadCenterViewController(), from: self)
    }

    @objc private func addSourceTapped()
    {
        XixSourceUI.haptic()
        // 走原有添加源流程（storyboard 的 addSource segue）。
        performSegue(withIdentifier: "addSource", sender: nil)
    }

    @objc func openAixSource()
    {
        XixSourceUI.haptic()
        navigationController?.pushViewController(XixAixPreviewViewController(), animated: true)
    }

    // MARK: 列表数据

    /// 普通自加源（内置 Aix 的专属源从这里剔除，由固定第一行代表，
    /// 避免激活后列表里出现两个 Aix；它也因此没有删除 / 分享入口）。
    private var ordinarySources: [Source]
    {
        let sources = self.dataSource.fetchedResultsController.fetchedObjects ?? []
        return sources.filter {
            $0.identifier != Source.altStoreIdentifier
                && !XixProtectedSource.isProtectedSource(url: $0.sourceURL)
        }
    }

    private var rows: [Row]
    {
        var result: [Row] = []
        if aixMatchesSearch
        {
            result.append(.aix)
        }
        for source in ordinarySources where sourceMatchesSearch(source)
        {
            result.append(.source(source))
        }
        return result
    }

    private var aixMatchesSearch: Bool
    {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        if XixSourceUI.matches(query: query, texts: ["Aix", "软件源", "内置源"])
        {
            return true
        }
        // 搜索框写的是「搜索应用或软件源」：Aix 里的应用名也要能搜到，
        // 用上次进详情时缓存的名称+简介匹配，命中就露出 Aix 行。
        let names = UserDefaults.standard.stringArray(forKey: "xix.aixPreviewNames") ?? []
        return names.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private func sourceMatchesSearch(_ source: Source) -> Bool
    {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        if XixSourceUI.matches(query: query, texts: [source.name, source.subtitle ?? ""])
        {
            return true
        }
        // 搜应用名也能找到它所在的源。
        return source.apps.contains { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func update()
    {
        emptyLabel.isHidden = !rows.isEmpty
        tableView.reloadData()
    }

    /// 拉 preview 拿 Aix 的应用数与图标（未激活也能显示真实数量）。
    @objc private func pullToRefresh()
    {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        update()
        loadAixSummary { [weak self] in
            self?.tableView.refreshControl?.endRefreshing()
        }
    }

    private func loadAixSummary(completion: (() -> Void)? = nil)
    {
        lastSummaryLoad = Date()
        Task { @MainActor in
            guard let summary = try? await XixAixPreviewLoader.loadSummary() else
            {
                // 拉不到别永远「加载中…」：没缓存时副行明说点开重试。
                self.aixSummaryFailed = true
                self.update()
                completion?()
                return
            }
            self.aixSummaryFailed = false
            self.aixAppCount = summary.appCount
            self.aixIconURL = summary.iconURL
            UserDefaults.standard.set(summary.appCount, forKey: "xix.aixPreviewCount")
            if let iconURL = summary.iconURL
            {
                UserDefaults.standard.set(iconURL.absoluteString, forKey: "xix.aixPreviewIconURL")
            }
            self.update()
            completion?()
        }
    }
}

extension SourcesViewController: UISearchResultsUpdating
{
    func updateSearchResults(for searchController: UISearchController)
    {
        searchQuery = searchController.searchBar.text ?? ""
        update()
    }
}

extension SourcesViewController: UITableViewDataSource, UITableViewDelegate
{
    func numberOfSections(in tableView: UITableView) -> Int
    {
        // 搜不到时整段隐藏，不留一个孤零零的「我的应用源」标题。
        rows.isEmpty ? 0 : 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        rows.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        let label = UILabel()
        label.text = "我的应用源"
        label.font = .systemFont(ofSize: 17, weight: .bold)
        label.textColor = ShellTheme.primaryText
        let container = UIView()
        container.backgroundColor = ShellTheme.background
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 48 }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { 84 }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "XixSourceCardCell", for: indexPath) as! XixSourceCardCell
        switch rows[indexPath.row]
        {
        case .aix:
            let activated = XixAixSourceStore.isActivatedValid
            let expired = XixAixSourceStore.isExpired
            let countText = aixAppCount.map { "\($0) 个应用" }
                ?? (aixSummaryFailed ? "加载失败，点开重试" : "加载中…")
            cell.configure(
                name: "Aix",
                subtitle: "\(countText) · 内置源",
                iconURL: aixIconURL,
                pillText: expired ? "已过期" : (activated ? "已激活" : "未激活"),
                pillHighlighted: activated,
                placeholderImage: XixEmbeddedIcons.aix)
        case .source(let source):
            let numberOfApps = source.apps.filter { StoreApp.visibleAppsPredicate.evaluate(with: $0) }.count
            var subtitle = "\(numberOfApps) 个应用"
            if source.error != nil
            {
                subtitle += " · 更新出错"
            }
            else if let subtitleText = source.subtitle, !subtitleText.isEmpty
            {
                subtitle += " · \(subtitleText)"
            }
            cell.configure(
                name: source.name,
                subtitle: subtitle,
                iconURL: source.effectiveIconURL,
                pillText: nil,
                pillHighlighted: false)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        XixSourceUI.haptic()
        switch rows[indexPath.row]
        {
        case .aix:
            openAixSource()
        case .source(let source):
            showSourceDetails(for: source)
        }
    }

    /// 左滑删除只给普通自加源；内置 Aix 没有删除入口。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration?
    {
        guard case .source(let source) = rows[indexPath.row] else { return nil }
        let removeAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
            guard let self else { completion(false); return }
            XixSourceUI.haptic(.medium)
            self.remove(source, completionHandler: completion)
        }
        removeAction.image = UIImage(systemName: "trash.fill")
        let config = UISwipeActionsConfiguration(actions: [removeAction])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    /// 长按菜单：普通源可看详情 / 删除；Aix 只有看详情，
    /// 不提供分享 / 复制地址。
    func tableView(_ tableView: UITableView,
                   contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration?
    {
        switch rows[indexPath.row]
        {
        case .aix:
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(children: [
                    UIAction(title: "查看详情", image: UIImage(systemName: "chevron.right")) { _ in
                        self?.openAixSource()
                    },
                ])
            }
        case .source(let source):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(children: [
                    UIAction(title: "查看详情", image: UIImage(systemName: "chevron.right")) { _ in
                        self?.showSourceDetails(for: source)
                    },
                    UIAction(title: "删除源", image: UIImage(systemName: "trash"),
                             attributes: .destructive) { _ in
                        self?.remove(source)
                    },
                ])
            }
        }
    }
}

/// 源列表卡片：图标 / 源名 / N 个应用，右侧可选状态胶囊与箭头。
private final class XixSourceCardCell: UITableViewCell
{
    private let cardView = UIView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let pillLabel = UILabel()
    private var pillWidthConstraint: NSLayoutConstraint!
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardView.backgroundColor = ShellTheme.card
        cardView.layer.cornerRadius = 16
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        iconView.layer.cornerRadius = 13
        iconView.clipsToBounds = true
        iconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(iconView)

        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.numberOfLines = 1
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = ShellTheme.secondaryText
        subtitleLabel.numberOfLines = 1

        pillLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        pillLabel.textAlignment = .center
        pillLabel.layer.cornerRadius = 11
        pillLabel.clipsToBounds = true
        pillLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.tintColor = ShellTheme.secondaryText
        chevronView.contentMode = .scaleAspectFit
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        let textStack = UIStackView(arrangedSubviews: [nameLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)
        cardView.addSubview(pillLabel)
        cardView.addSubview(chevronView)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            iconView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: pillLabel.leadingAnchor, constant: -10),
            pillLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            pillLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            pillLabel.heightAnchor.constraint(equalToConstant: 22),
            chevronView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
            chevronView.heightAnchor.constraint(equalToConstant: 18),
        ])
        pillWidthConstraint = pillLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 52)
        pillWidthConstraint.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, subtitle: String, iconURL: URL?,
                   pillText: String?, pillHighlighted: Bool,
                   placeholderImage: UIImage? = nil)
    {
        nameLabel.text = name
        subtitleLabel.text = subtitle
        if let pillText
        {
            pillLabel.isHidden = false
            pillWidthConstraint.isActive = true
            pillLabel.text = pillText
            // 黑色主题深色下强调色反白，白字会看不见，文字色随强调色反转
            pillLabel.textColor = pillHighlighted ? ShellTheme.onAccentColor : ShellTheme.secondaryText
            pillLabel.backgroundColor = pillHighlighted
                ? XixSourceUI.blue
                : ShellTheme.separator
        }
        else
        {
            pillLabel.isHidden = true
            pillLabel.text = nil
            pillWidthConstraint.isActive = false
        }
        xixSetRemoteIcon(iconView, url: iconURL, placeholderSymbol: "tray.full.fill",
                         placeholderImage: placeholderImage)
    }
}

// MARK: - 底座源引擎接线（原有行为保留：添加 / 删除 / 详情 / 深链）

private extension SourcesViewController
{
    func makeLayout() -> UICollectionViewCompositionalLayout
    {
        var configuration = UICollectionLayoutListConfiguration(appearance: .grouped)
        #if !os(tvOS)
        configuration.showsSeparators = false
        #endif
        configuration.backgroundColor = .clear

        #if !os(tvOS)
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self else { return UISwipeActionsConfiguration(actions: []) }

            let source = self.dataSource.item(at: indexPath)
            var actions: [UIContextualAction] = []

            if source.identifier != Source.altStoreIdentifier && !XixProtectedSource.isProtectedSource(url: source.sourceURL)
            {
                // Prevent users from removing AltStore / built-in Aix source.
                let removeAction = UIContextualAction(style: .destructive,
                                                      title: "删除") { _, _, completion in
                    self.remove(source, completionHandler: completion)
                }
                removeAction.image = UIImage(systemName: "trash.fill")
                actions.append(removeAction)
            }

            if let error = source.error
            {
                let viewErrorAction = UIContextualAction(style: .normal,
                                                         title: "查看错误") { _, _, completion in
                    self.present(error)
                    completion(true)
                }
                viewErrorAction.backgroundColor = .systemYellow
                viewErrorAction.image = UIImage(systemName: "exclamationmark.circle.fill")
                actions.append(viewErrorAction)
            }

            let config = UISwipeActionsConfiguration(actions: actions)
            config.performsFirstActionWithFullSwipe = false
            return config
        }
        #endif

        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        return layout
    }

    func makeDataSource() -> FetchedResultsCollectionViewPrefetchingDataSource<Source, UIImage>
    {
        let fetchRequest = Source.fetchRequest() as NSFetchRequest<Source>
        fetchRequest.predicate = NSPredicate(format: "%K != %@", #keyPath(Source.identifier), Source.altStoreIdentifier)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Source.name, ascending: true),
                                        NSSortDescriptor(keyPath: \Source.identifier, ascending: true)]

        let fetchedResultsController = NSFetchedResultsController(fetchRequest: fetchRequest, managedObjectContext: DatabaseManager.shared.viewContext, sectionNameKeyPath: nil, cacheName: nil)
        fetchedResultsController.delegate = self

        let dataSource = FetchedResultsCollectionViewPrefetchingDataSource<Source, UIImage>(fetchedResultsController: fetchedResultsController)
        dataSource.proxy = self
        dataSource.cellConfigurationHandler = { [weak self] (cell, source, indexPath) in
            guard let self else { return }

            // collection 本身不露面（界面是叠加的卡片表格），
            // 这里保留原配置，保证数据源与预取行为不变。
            let cell = cell as! AppBannerCollectionViewCell
            cell.layoutMargins.top = 5
            cell.layoutMargins.bottom = 5
            cell.layoutMargins.left = self.view.layoutMargins.left
            cell.layoutMargins.right = self.view.layoutMargins.right
            cell.bannerView.configure(for: source)
            cell.bannerView.iconImageView.image = nil
            cell.bannerView.iconImageView.isIndicatingActivity = true

            let numberOfApps = source.apps.filter { StoreApp.visibleAppsPredicate.evaluate(with: $0) }.count
            UIView.performWithoutAnimation {
                cell.bannerView.button.style = .custom
                let contentWidth: CGFloat
                if let error = source.error
                {
                    let image = UIImage(systemName: "exclamationmark")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                    cell.bannerView.button.setImage(image, for: .normal)
                    cell.bannerView.button.setTitle(nil, for: .normal)
                    cell.bannerView.button.tintColor = .systemYellow.withAlphaComponent(0.75)
                    contentWidth = image?.size.width ?? 7.0
                    let action = UIAction(identifier: .showError) { _ in
                        self.present(error)
                    }
                    cell.bannerView.button.addAction(action, for: .primaryActionTriggered)
                    cell.bannerView.button.removeAction(identifiedBy: .showDetails, for: .primaryActionTriggered)
                }
                else
                {
                    let text = numberOfApps.description
                    cell.bannerView.button.setImage(nil, for: .normal)
                    cell.bannerView.button.setTitle(text, for: .normal)
                    cell.bannerView.button.tintColor = .white.withAlphaComponent(0.2)
                    let font = UIFont.boldSystemFont(ofSize: 14)
                    contentWidth = (text as NSString).size(withAttributes: [.font: font]).width
                    let action = UIAction(identifier: .showDetails) { _ in
                        self.showSourceDetails(for: source)
                    }
                    cell.bannerView.button.addAction(action, for: .primaryActionTriggered)
                    cell.bannerView.button.removeAction(identifiedBy: .showError, for: .primaryActionTriggered)
                }

                var config = cell.bannerView.button.configuration ?? UIButton.Configuration.plain()
                config.cornerStyle = .capsule
                let horizontalPadding = max(0, (31.0 - contentWidth) / 2.0)
                config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: horizontalPadding, bottom: 0, trailing: horizontalPadding)
                cell.bannerView.button.configuration = config
            }

            let dateText: String
            if let lastUpdatedDate = source.lastUpdatedDate
            {
                dateText = Date().relativeDateString(since: lastUpdatedDate, dateFormatter: Date.shortDateFormatter)
            }
            else
            {
                dateText = "从未"
            }
            cell.bannerView.subtitleLabel.text = "最近更新：\(dateText)"
            cell.bannerView.subtitleLabel.numberOfLines = 1
            cell.bannerView.accessibilityLabel = source.name + "\n最近更新：\(dateText)。\n\(numberOfApps) 个应用"

            if source.identifier != Source.altStoreIdentifier && !XixProtectedSource.isProtectedSource(url: source.sourceURL)
            {
                cell.accessories = [.delete(displayed: .whenEditing)]
            }
            else
            {
                cell.accessories = []
            }
            cell.bannerView.accessibilityTraits.remove(.button)
            cell.layoutIfNeeded()
        }
        dataSource.prefetchHandler = { (source, indexPath) in
            guard let imageURL = source.effectiveIconURL else { return nil }
            return try await ImagePipeline.shared.image(for: imageURL)
        }
        dataSource.prefetchCompletionHandler = { (cell, image, indexPath, error) in
            let cell = cell as! AppBannerCollectionViewCell
            cell.bannerView.iconImageView.isIndicatingActivity = false
            cell.bannerView.iconImageView.image = image
            if let error = error
            {
                debugLog("Error loading image: \(error)")
            }
        }

        return dataSource
    }

    @IBSegueAction
    func makeSourceDetailViewController(_ coder: NSCoder, sender: Any?) -> UIViewController?
    {
        guard let source = sender as? Source else { return nil }
        let sourceDetailViewController = SourceDetailViewController(source: source, coder: coder)
        return sourceDetailViewController
    }

    @IBAction
    func unwindFromAddSource(_ segue: UIStoryboardSegue)
    {
    }

    func handleAddSourceDeepLink()
    {
        Task {
            guard let url = self.deepLinkSourceURL, self.view.window != nil else { return }

            // Only handle deep link once.
            self.deepLinkSourceURL = nil
            self.navigationItem.leftBarButtonItem?.isIndicatingActivity = true

            func finish(_ result: Result<Void, Error>)
            {
                DispatchQueue.main.async {
                    switch result
                    {
                    case .success: break
                    case .failure(let error) where error is CancellationError: break

                    case .failure(var error as SourceError):
                        let title = "无法把「\(error.$source.name)」添加到 Xix。"
                        error.errorTitle = title
                        self.present(error)

                    case .failure(let error as NSError):
                        self.present(error.withLocalizedTitle("无法添加软件源"))
                    }

                    self.navigationItem.leftBarButtonItem?.isIndicatingActivity = false
                }
            }

            let backgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            let source = try await AppManager.shared.fetchSource(sourceURL: url, managedObjectContext: backgroundContext)
            await MainActor.run {
                showSourceDetails(for: source)
            }
            finish(.success(()))
        }
    }

    func present(_ error: Error)
    {
        if let transitionCoordinator = self.transitionCoordinator
        {
            transitionCoordinator.animate(alongsideTransition: nil) { _ in
                self.present(error)
            }
            return
        }

        let nsError = error as NSError
        let title = nsError.localizedTitle // OK if nil.
        let message = [nsError.localizedDescription, nsError.localizedDebugDescription, nsError.localizedRecoverySuggestion].compactMap { $0 }.joined(separator: "\n\n")

        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertController.addAction(.ok)
        self.present(alertController, animated: true, completion: nil)
    }

    func remove(_ source: Source, completionHandler: ((Bool) -> Void)? = nil)
    {
        // 内置 Aix 永不从这里删除（界面上也没有入口，双保险）。
        guard !XixProtectedSource.isProtectedSource(url: source.sourceURL) else
        {
            completionHandler?(false)
            return
        }
        Task {
            do
            {
                try await AppManager.shared.remove(source, presentingViewController: self)
                completionHandler?(true)
            }
            catch is CancellationError
            {
                completionHandler?(false)
            }
            catch
            {
                completionHandler?(false)
                self.present(error)
            }
        }
    }

    func showSourceDetails(for source: Source)
    {
        self.performSegue(withIdentifier: "showSourceDetails", sender: source)
    }

    @objc func showInstallingAppToastView(_ notification: Notification)
    {
        guard let app = notification.object as? StoreApp else { return }
        self._installingApp = app

        let text = "正在下载 \(app.name)…"
        let toastView = ToastView(text: text, detailText: "点按查看进度。")
        toastView.addTarget(self, action: #selector(SourcesViewController.showAppDetail), for: .touchUpInside)
        toastView.show(in: self)
    }

    @objc func showAppDetail()
    {
        guard let app = self._installingApp else { return }
        self._installingApp = nil

        let appViewController = AppViewController.makeAppViewController(app: app)
        self.navigationController?.pushViewController(appViewController, animated: true)
    }
}

extension SourcesViewController
{
    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath)
    {
        self.collectionView.deselectItem(at: indexPath, animated: true)

        let source = self.dataSource.item(at: indexPath)
        self.showSourceDetails(for: source)
    }
}

extension SourcesViewController: NSFetchedResultsControllerDelegate
{
    func controllerWillChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>)
    {
        self.dataSource.controllerWillChangeContent(controller)
    }

    func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>)
    {
        self.dataSource.controllerDidChangeContent(controller)
        self.update()
    }

    func controller(_ controller: NSFetchedResultsController<NSFetchRequestResult>, didChange anObject: Any, at indexPath: IndexPath?, for type: NSFetchedResultsChangeType, newIndexPath: IndexPath?)
    {
        self.dataSource.controller(controller, didChange: anObject, at: indexPath, for: type, newIndexPath: newIndexPath)
    }

    func controller(_ controller: NSFetchedResultsController<NSFetchRequestResult>, didChange sectionInfo: NSFetchedResultsSectionInfo, atSectionIndex sectionIndex: Int, for type: NSFetchedResultsChangeType)
    {
        self.dataSource.controller(controller, didChange: sectionInfo, atSectionIndex: sectionIndex, for: type)
    }
}

// MARK: - Aix 详情（未激活可浏览全部，点「获取」才要卡密）
//
// 数据来自公开 preview.json（只有名称 / 简介 / 图标 / 版本信息，
// 没有下载地址）；真正的下载走激活后下发的专属源，地址不展示。

struct XixAixPreviewResponse: Decodable
{
    struct App: Decodable
    {
        struct Version: Decodable
        {
            let version: String?
            let date: String?
            let size: Int64?
            let minOSVersion: String?

            private enum CodingKeys: String, CodingKey
            {
                case version, date, size, minOSVersion
            }

            // 容错解码：个别条目字段类型不齐时不拖垮整份 preview。
            init(from decoder: Decoder) throws
            {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let text = try? container.decodeIfPresent(String.self, forKey: .version)
                {
                    version = text
                }
                else if let number = try? container.decodeIfPresent(Double.self, forKey: .version)
                {
                    version = String(number)
                }
                else
                {
                    version = nil
                }
                date = (try? container.decodeIfPresent(String.self, forKey: .date)) ?? nil
                if let intSize = try? container.decodeIfPresent(Int64.self, forKey: .size)
                {
                    size = intSize
                }
                else if let doubleSize = try? container.decodeIfPresent(Double.self, forKey: .size)
                {
                    size = Int64(doubleSize)
                }
                else
                {
                    size = nil
                }
                minOSVersion = (try? container.decodeIfPresent(String.self, forKey: .minOSVersion)) ?? nil
            }
        }

        let name: String
        let bundleIdentifier: String?
        let developerName: String?
        let subtitle: String?
        let localizedDescription: String?
        let iconURL: URL?
        let category: String?
        let versions: [Version]?

        var latestVersion: Version? { versions?.first }

        private enum CodingKeys: String, CodingKey
        {
            case name, bundleIdentifier, developerName, subtitle
            case localizedDescription, iconURL, category, versions
        }

        init(from decoder: Decoder) throws
        {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? container.decode(String.self, forKey: .name)) ?? ""
            bundleIdentifier = (try? container.decodeIfPresent(String.self, forKey: .bundleIdentifier)) ?? nil
            developerName = (try? container.decodeIfPresent(String.self, forKey: .developerName)) ?? nil
            subtitle = (try? container.decodeIfPresent(String.self, forKey: .subtitle)) ?? nil
            localizedDescription = (try? container.decodeIfPresent(String.self, forKey: .localizedDescription)) ?? nil
            iconURL = (try? container.decodeIfPresent(URL.self, forKey: .iconURL)) ?? nil
            category = (try? container.decodeIfPresent(String.self, forKey: .category)) ?? nil
            versions = (try? container.decodeIfPresent([Version].self, forKey: .versions)) ?? nil
        }
    }

    let name: String?
    let subtitle: String?
    let description: String?
    let iconURL: URL?
    let apps: [App]
}

enum XixAixPreviewLoader
{
    static let previewURL = URL(string: "https://aix00026.github.io/Aix/preview.json")!

    struct Summary
    {
        let appCount: Int
        let iconURL: URL?
    }

    private struct SummaryResponse: Decodable
    {
        struct CountOnly: Decodable {}
        let iconURL: URL?
        let apps: [CountOnly]
    }

    private static func fetchData() async throws -> Data
    {
        var request = URLRequest(url: previewURL, timeoutInterval: 20)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        // 404/5xx 的 HTML 页不能拿去解码装成「检查网络」。
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode)
        {
            throw NSError(domain: "XixAixPreview", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "源数据拉取失败（HTTP \(http.statusCode)），稍后再试。"])
        }
        return data
    }

    static func loadSummary() async throws -> Summary
    {
        let data = try await fetchData()
        let response = try JSONDecoder().decode(SummaryResponse.self, from: data)
        guard !response.apps.isEmpty else
        {
            throw NSError(domain: "XixAixPreview", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "源数据为空，稍后再试。"])
        }
        return Summary(appCount: response.apps.count, iconURL: response.iconURL)
    }

    static func load() async throws -> XixAixPreviewResponse
    {
        let data = try await fetchData()
        let response = try JSONDecoder().decode(XixAixPreviewResponse.self, from: data)
        guard !response.apps.isEmpty else
        {
            throw NSError(domain: "XixAixPreview", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "源数据为空，稍后再试。"])
        }
        return response
    }

    /// preview 里日期有 ISO8601（带 Z）和 yyyy-MM-dd 两种写法。
    static func parseDate(_ raw: String?) -> Date?
    {
        guard let raw, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: raw) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: raw)
    }
}

/// 详情页一行应用：预计算拼音键、分类、版本日期，搜索 / 过滤不重算。
struct XixAixAppItem
{
    enum Bucket
    {
        case plugin   // 插件
        case tool     // 工具
        case app      // 应用
        case media    // 影音
        case game     // 游戏
    }

    let app: XixAixPreviewResponse.App
    let pinyinFull: String
    let pinyinInitials: String
    let bucket: Bucket
    let isGitHub: Bool
    let versionDate: Date?

    init(app: XixAixPreviewResponse.App)
    {
        self.app = app
        let keys = XixSourceUI.pinyinKeys(for: app.name)
        self.pinyinFull = keys.full
        self.pinyinInitials = keys.initials
        self.versionDate = XixAixPreviewLoader.parseDate(app.latestVersion?.date)

        let category = (app.category ?? "").lowercased()

        // 分类以 preview 的 category 为准；关键词只兜底 other/未知类，
        // 且只看名称+简介——简介里「无越狱/插件化」曾把音乐、影音
        // 应用大批误分进插件（40 个里大半是误报）。
        let shortText = [app.name, app.subtitle ?? ""].joined(separator: " ").lowercased()
        func shortContainsAny(_ keywords: [String]) -> Bool
        {
            keywords.contains { shortText.contains($0) }
        }
        let isPlugin = (shortText.contains("插件") && !shortText.contains("插件化"))
            || shortContainsAny(["tweak", "注入插件"])
        if isPlugin
        {
            self.bucket = .plugin
        }
        else if category == "games"
        {
            self.bucket = .game
        }
        else if ["entertainment", "photo-video", "music", "video"].contains(category)
        {
            self.bucket = .media
        }
        else if ["utilities", "developer", "developer-tools"].contains(category)
        {
            self.bucket = .tool
        }
        else if ["books", "social", "lifestyle", "education", "productivity",
                 "health", "health-fitness", "finance", "navigation",
                 "graphics", "networking", "weather"].contains(category)
        {
            self.bucket = .app
        }
        else if shortContainsAny(["游戏", "模拟器", "emulator"])
        {
            self.bucket = .game
        }
        else if shortContainsAny(["视频", "音乐", "播放", "影音", "电视", "直播", "电台", "音频", "漫画", "iptv", "movie", "player"])
        {
            self.bucket = .media
        }
        else if shortContainsAny(["工具", "文件管理", "下载器"])
        {
            self.bucket = .tool
        }
        else
        {
            self.bucket = .app
        }

        // GitHub 分类只认图标托管在 GitHub 或名称/简介明说，
        // 简介全文含 github 的有 631 个，整类就没意义了。
        self.isGitHub = (app.iconURL?.host?.contains("github") ?? false)
            || shortText.contains("github")
    }

    func matches(query: String) -> Bool
    {
        XixSourceUI.matches(
            query: query,
            texts: [app.name, app.subtitle ?? "", app.bundleIdentifier ?? "", app.developerName ?? ""],
            keys: (full: pinyinFull, initials: pinyinInitials))
    }

    /// 卡片副行：版本 · 体积 · 日期（缺哪项省哪项）。
    var metaText: String
    {
        var parts: [String] = []
        if let version = app.latestVersion?.version, !version.isEmpty
        {
            parts.append("v\(version)")
        }
        if let size = XixSourceUI.sizeText(app.latestVersion?.size)
        {
            parts.append(size)
        }
        if let day = XixSourceUI.dayText(versionDate)
        {
            parts.append(day)
        }
        return parts.joined(separator: " · ")
    }
}

final class XixAixPreviewViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating
{
    private enum Category: CaseIterable
    {
        case recent, all, plugin, tool, app, media, game, github

        var title: String
        {
            switch self
            {
            case .recent: return "最近更新"
            case .all: return "全部"
            case .plugin: return "插件"
            case .tool: return "工具"
            case .app: return "应用"
            case .media: return "影音"
            case .game: return "游戏"
            case .github: return "GitHub"
            }
        }
    }

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)
    private let refreshControl = UIRefreshControl()
    private let emptyLabel = UILabel()
    private let loadingSpinner = UIActivityIndicatorView(style: .large)
    private let loadingLabel = UILabel()
    private let retryButton = XixSourceUI.blackCapsuleButton(title: "重新加载")

    // 头部：源信息卡 / 公告 / 分类 / 应用计数
    private let headerContainer = UIView()
    private let infoIconView = UIImageView()
    private let infoSubtitleLabel = UILabel()
    private let infoSyncLabel = UILabel()
    private let infoStatusLabel = UILabel()
    private let infoCountLabel = UILabel()
    private let announcementBodyLabel = UILabel()
    private let announcementChevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    private let categoryScrollView = UIScrollView()
    private let categoryStack = UIStackView()
    private var categoryButtons: [UIButton] = []
    private let countLabel = UILabel()

    private var items: [XixAixAppItem] = []
    private var filtered: [XixAixAppItem] = []
    private var selectedCategory: Category = .all
    private var searchQuery = ""
    private var sourceSubtitle: String?
    private var sourceIconURL: URL?
    private var lastSyncDate: Date?
    private var announcementExpanded = false
    private var installedVersions: [String: String] = [:]
    private var startingBundleIDs: Set<String> = []
    private var isLoading = false
    private var hasLoaded = false
    private var loadFailed = false

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "Aix"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = ShellTheme.background

        // 右上：刷新 + 钥匙（数组首项最靠右，所以钥匙放前面）。
        navigationItem.rightBarButtonItems = [
            ShellTheme.systemBarButton(symbol: "key.fill", accessibilityLabel: "激活") { [weak self] in self?.openActivation() },
            ShellTheme.systemBarButton(symbol: "arrow.clockwise", accessibilityLabel: "刷新") { [weak self] in self?.refreshTapped() },
        ]

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.placeholder = "名称、拼音或首字母"
        searchController.searchBar.tintColor = XixSourceUI.blue
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        tableView.backgroundColor = ShellTheme.background
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(XixAixAppCell.self, forCellReuseIdentifier: "XixAixAppCell")
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        refreshControl.tintColor = XixSourceUI.blue
        refreshControl.addTarget(self, action: #selector(refreshTapped), for: .valueChanged)
        tableView.refreshControl = refreshControl

        emptyLabel.text = "没有找到相关应用"
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = ShellTheme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        tableView.backgroundView = emptyLabel

        loadingSpinner.color = XixSourceUI.blue
        loadingSpinner.hidesWhenStopped = true
        loadingLabel.text = "正在加载 Aix 源…"
        loadingLabel.font = .systemFont(ofSize: 15)
        loadingLabel.textColor = ShellTheme.secondaryText
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(refreshTapped), for: .touchUpInside)
        let loadingStack = UIStackView(arrangedSubviews: [loadingSpinner, loadingLabel, retryButton])
        loadingStack.axis = .vertical
        loadingStack.spacing = 12
        loadingStack.alignment = .center
        loadingStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingStack)
        NSLayoutConstraint.activate([
            loadingStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])

        buildHeader()
        tableView.tableHeaderView = headerContainer

        NotificationCenter.default.addObserver(
            self, selector: #selector(progressDidChange),
            name: AppManager.didChangeAppProgressNotification, object: nil)

        refreshInstalledIDs()
        loadPreview()
    }

    private var downloadTimer: Timer?

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        refreshInfoCard()
        refreshInstalledIDs()
        tableView.reloadData()
        downloadTimer?.invalidate()
        downloadTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self,
                  XixDownloadRecordStore.records().contains(where: { $0.state == .downloading })
            else { return }
            self.tableView.reloadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        downloadTimer?.invalidate()
        downloadTimer = nil
    }

    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()
        layoutHeaderIfNeeded()
    }

    // MARK: 头部搭建

    private func buildHeader()
    {
        // 源信息卡
        let infoCard = UIView()
        infoCard.backgroundColor = ShellTheme.card
        infoCard.layer.cornerRadius = 16

        infoIconView.layer.cornerRadius = 14
        infoIconView.clipsToBounds = true
        infoIconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        infoIconView.translatesAutoresizingMaskIntoConstraints = false

        let infoNameLabel = UILabel()
        infoNameLabel.text = "Aix"
        infoNameLabel.font = .systemFont(ofSize: 20, weight: .bold)
        infoNameLabel.textColor = ShellTheme.primaryText

        infoSubtitleLabel.font = .systemFont(ofSize: 13)
        infoSubtitleLabel.textColor = ShellTheme.secondaryText
        infoSubtitleLabel.numberOfLines = 1
        infoSyncLabel.font = .systemFont(ofSize: 13)
        infoSyncLabel.textColor = ShellTheme.secondaryText
        infoStatusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        infoStatusLabel.textColor = XixSourceUI.blue

        let infoTextStack = UIStackView(arrangedSubviews: [
            infoNameLabel, infoSubtitleLabel, infoSyncLabel, infoStatusLabel,
        ])
        infoTextStack.axis = .vertical
        infoTextStack.spacing = 3
        infoTextStack.translatesAutoresizingMaskIntoConstraints = false

        infoCountLabel.font = .systemFont(ofSize: 24, weight: .bold)
        infoCountLabel.textColor = XixSourceUI.blue
        infoCountLabel.textAlignment = .right
        let infoCountUnitLabel = UILabel()
        infoCountUnitLabel.text = "个应用"
        infoCountUnitLabel.font = .systemFont(ofSize: 13)
        infoCountUnitLabel.textColor = ShellTheme.secondaryText
        infoCountUnitLabel.textAlignment = .right
        let infoCountStack = UIStackView(arrangedSubviews: [infoCountLabel, infoCountUnitLabel])
        infoCountStack.axis = .vertical
        infoCountStack.spacing = 0
        infoCountStack.alignment = .trailing
        infoCountStack.translatesAutoresizingMaskIntoConstraints = false
        // 数字不许被左边长文案挤成「10...」：数字抗压缩、文案可截断。
        infoCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        infoCountUnitLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        infoSubtitleLabel.lineBreakMode = .byTruncatingTail
        infoSyncLabel.lineBreakMode = .byTruncatingTail
        infoStatusLabel.lineBreakMode = .byTruncatingTail

        infoCard.addSubview(infoIconView)
        infoCard.addSubview(infoTextStack)
        infoCard.addSubview(infoCountStack)
        NSLayoutConstraint.activate([
            infoIconView.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 14),
            infoIconView.centerYAnchor.constraint(equalTo: infoCard.centerYAnchor),
            infoIconView.widthAnchor.constraint(equalToConstant: 60),
            infoIconView.heightAnchor.constraint(equalToConstant: 60),
            infoTextStack.leadingAnchor.constraint(equalTo: infoIconView.trailingAnchor, constant: 12),
            infoTextStack.topAnchor.constraint(equalTo: infoCard.topAnchor, constant: 14),
            infoTextStack.bottomAnchor.constraint(equalTo: infoCard.bottomAnchor, constant: -14),
            infoTextStack.trailingAnchor.constraint(lessThanOrEqualTo: infoCountStack.leadingAnchor, constant: -10),
            infoCountStack.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -24),
            infoCountStack.centerYAnchor.constraint(equalTo: infoCard.centerYAnchor),
        ])

        // 公告卡（展开 / 收起）
        let announcementCard = UIView()
        announcementCard.backgroundColor = ShellTheme.card
        announcementCard.layer.cornerRadius = 16
        let announcementTitle = UILabel()
        announcementTitle.text = "公告"
        announcementTitle.font = .systemFont(ofSize: 15, weight: .bold)
        announcementTitle.textColor = ShellTheme.primaryText
        announcementChevron.tintColor = ShellTheme.secondaryText
        announcementChevron.contentMode = .scaleAspectFit
        announcementBodyLabel.font = .systemFont(ofSize: 14)
        announcementBodyLabel.textColor = ShellTheme.secondaryText
        announcementBodyLabel.numberOfLines = 2
        announcementBodyLabel.text = "欢迎使用 Aix 内置源：这里收录开源免费的 iOS 应用，每日自动检查更新。"
            + "未激活可以浏览全部应用，点「获取」下载时需要输入源卡卡密激活；"
            + "卡密与本机设备绑定，一张卡只能绑一台设备，续费点右上角钥匙兑换。"
            + "内置源为专属使用，不提供分享或复制源网址。应用均为开源项目，"
            + "个别游戏移植版需要自备正版文件，请按应用说明操作。"
        let announcementHeader = UIStackView(arrangedSubviews: [announcementTitle, announcementChevron])
        announcementHeader.axis = .horizontal
        announcementHeader.alignment = .center
        announcementTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let announcementStack = UIStackView(arrangedSubviews: [announcementHeader, announcementBodyLabel])
        announcementStack.axis = .vertical
        announcementStack.spacing = 6
        announcementStack.translatesAutoresizingMaskIntoConstraints = false
        announcementCard.addSubview(announcementStack)
        NSLayoutConstraint.activate([
            announcementStack.topAnchor.constraint(equalTo: announcementCard.topAnchor, constant: 12),
            announcementStack.leadingAnchor.constraint(equalTo: announcementCard.leadingAnchor, constant: 14),
            announcementStack.trailingAnchor.constraint(equalTo: announcementCard.trailingAnchor, constant: -14),
            announcementStack.bottomAnchor.constraint(equalTo: announcementCard.bottomAnchor, constant: -12),
            announcementChevron.widthAnchor.constraint(equalToConstant: 16),
            announcementChevron.heightAnchor.constraint(equalToConstant: 16),
        ])
        announcementCard.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(announcementTapped)))
        announcementCard.isUserInteractionEnabled = true

        // 分类横滑
        categoryScrollView.showsHorizontalScrollIndicator = false
        categoryStack.axis = .horizontal
        categoryStack.spacing = 8
        categoryStack.alignment = .center
        categoryStack.translatesAutoresizingMaskIntoConstraints = false
        categoryScrollView.addSubview(categoryStack)
        NSLayoutConstraint.activate([
            categoryStack.topAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.topAnchor),
            categoryStack.leadingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.leadingAnchor),
            categoryStack.trailingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.trailingAnchor),
            categoryStack.bottomAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.bottomAnchor),
            categoryStack.heightAnchor.constraint(equalTo: categoryScrollView.frameLayoutGuide.heightAnchor),
        ])
        for (index, category) in Category.allCases.enumerated()
        {
            var config = UIButton.Configuration.filled()
            config.title = category.title
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 14, weight: .semibold)
                return attributes
            }
            let button = UIButton(configuration: config)
            button.tag = index
            button.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
            categoryButtons.append(button)
            categoryStack.addArrangedSubview(button)
        }
        refreshCategoryButtons()

        countLabel.font = .systemFont(ofSize: 15, weight: .bold)
        countLabel.textColor = ShellTheme.primaryText
        countLabel.text = "应用 共 0 个"

        let headerStack = UIStackView(arrangedSubviews: [
            infoCard, announcementCard, categoryScrollView, countLabel,
        ])
        headerStack.axis = .vertical
        headerStack.spacing = 14
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerStack)
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 12),
            headerStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -16),
            headerStack.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -10),
            categoryScrollView.heightAnchor.constraint(equalToConstant: 36),
        ])
        refreshInfoCard()
    }

    private var lastHeaderWidth: CGFloat = 0

    private func layoutHeaderIfNeeded()
    {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        let fitting = headerContainer.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        if abs(headerContainer.frame.height - fitting.height) > 0.5 || lastHeaderWidth != width
        {
            lastHeaderWidth = width
            headerContainer.frame = CGRect(x: 0, y: 0, width: width, height: fitting.height)
            tableView.tableHeaderView = headerContainer
        }
    }

    private func refreshInfoCard()
    {
        infoSubtitleLabel.text = sourceSubtitle ?? "收录开源 iOS 应用，每日自动更新"
        if let lastSyncDate, let text = XixSourceUI.minuteText(lastSyncDate)
        {
            infoSyncLabel.text = "最近同步：\(text)"
        }
        else
        {
            infoSyncLabel.text = "最近同步：—"
        }
        if let stored = XixAixSourceStore.load()
        {
            if XixAixSourceStore.isExpired, let expiresAt = stored.expiresAt,
               let text = XixSourceUI.minuteText(expiresAt)
            {
                infoStatusLabel.text = "已过期（\(text)），点钥匙续费"
            }
            else if let expiresAt = stored.expiresAt, let text = XixSourceUI.minuteText(expiresAt)
            {
                infoStatusLabel.text = "会员到期：\(text)"
            }
            else
            {
                infoStatusLabel.text = "已激活"
            }
        }
        else
        {
            infoStatusLabel.text = "未激活"
        }
        let cachedCount = UserDefaults.standard.integer(forKey: "xix.aixPreviewCount")
        infoCountLabel.text = items.isEmpty
            ? (cachedCount > 0 ? "\(cachedCount)" : "—")
            : "\(items.count)"
        xixSetRemoteIcon(infoIconView, url: sourceIconURL, placeholderSymbol: "tray.full.fill", placeholderImage: XixEmbeddedIcons.aix)
    }

    private func refreshCategoryButtons()
    {
        for (index, button) in categoryButtons.enumerated()
        {
            let selected = Category.allCases[index] == selectedCategory
            button.configuration?.baseBackgroundColor = selected ? ShellTheme.accentColor : ShellTheme.card
            button.configuration?.baseForegroundColor = selected ? ShellTheme.onAccentColor : ShellTheme.primaryText
        }
    }
}

extension XixAixPreviewViewController
{
    // MARK: 加载与过滤

    @objc private func refreshTapped()
    {
        XixSourceUI.haptic()
        loadPreview()
        // 刷新必须同时同步专属源到本地，否则点获取还是找不到应用。
        // 同步失败要说出来，不能刷新完装没事、点获取才报错。
        if XixAixSourceStore.isActivatedValid
        {
            Task { @MainActor in
                do { _ = try await XixSourceAdder().syncExclusiveSource() }
                catch
                {
                    self.showMessage(
                        title: "专属源同步失败",
                        message: (error as? LocalizedError)?.errorDescription
                            ?? "请检查网络后重试。")
                }
            }
        }
    }

    private func loadPreview()
    {
        guard !isLoading else
        {
            // 正在加载时下拉刷新：转圈要停，不能挂着不结束。
            refreshControl.endRefreshing()
            return
        }
        isLoading = true
        loadFailed = false
        retryButton.isHidden = true
        if !hasLoaded
        {
            loadingSpinner.startAnimating()
            loadingLabel.isHidden = false
        }

        Task { @MainActor in
            defer
            {
                self.isLoading = false
                self.loadingSpinner.stopAnimating()
                self.refreshControl.endRefreshing()
            }
            do
            {
                // 解码 + 拼音预计算放后台，1000 条不卡界面。
                let loaded = try await Task.detached(priority: .userInitiated) { () -> (XixAixPreviewResponse, [XixAixAppItem]) in
                    let response = try await XixAixPreviewLoader.load()
                    return (response, response.apps.map { XixAixAppItem(app: $0) })
                }.value
                self.items = loaded.1
                self.sourceSubtitle = loaded.0.subtitle
                self.sourceIconURL = loaded.0.iconURL
                self.lastSyncDate = Date()
                self.hasLoaded = true
                self.loadingLabel.isHidden = true
                UserDefaults.standard.set(self.items.count, forKey: "xix.aixPreviewCount")
                UserDefaults.standard.set(
                    self.items.map { $0.app.name + " " + ($0.app.subtitle ?? "") },
                    forKey: "xix.aixPreviewNames")
                if let iconURL = self.sourceIconURL
                {
                    UserDefaults.standard.set(iconURL.absoluteString, forKey: "xix.aixPreviewIconURL")
                }
                self.refreshInfoCard()
                self.layoutHeaderIfNeeded()
                self.applyFilter()
            }
            catch
            {
                self.loadFailed = true
                if !self.hasLoaded
                {
                    self.loadingLabel.isHidden = false
                    self.loadingLabel.text = "Aix 源加载失败，请检查网络后重试。"
                    self.retryButton.isHidden = false
                }
                else
                {
                    self.showMessage(title: "刷新失败", message: "请检查网络后重试。")
                }
            }
        }
    }

    private func applyFilter()
    {
        let categoryItems: [XixAixAppItem]
        switch selectedCategory
        {
        case .recent:
            categoryItems = items.sorted {
                ($0.versionDate ?? .distantPast) > ($1.versionDate ?? .distantPast)
            }
        case .all:
            categoryItems = items
        case .plugin:
            categoryItems = items.filter { $0.bucket == .plugin }
        case .tool:
            categoryItems = items.filter { $0.bucket == .tool }
        case .app:
            categoryItems = items.filter { $0.bucket == .app }
        case .media:
            categoryItems = items.filter { $0.bucket == .media }
        case .game:
            categoryItems = items.filter { $0.bucket == .game }
        case .github:
            categoryItems = items.filter { $0.isGitHub }
        }

        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        filtered = query.isEmpty ? categoryItems : categoryItems.filter { $0.matches(query: query) }
        countLabel.text = "应用 共 \(filtered.count) 个"
        emptyLabel.isHidden = !(hasLoaded && filtered.isEmpty)
        tableView.reloadData()
    }

    func updateSearchResults(for searchController: UISearchController)
    {
        searchQuery = searchController.searchBar.text ?? ""
        applyFilter()
    }

    @objc private func categoryTapped(_ sender: UIButton)
    {
        let category = Category.allCases[sender.tag]
        guard category != selectedCategory else { return }
        XixSourceUI.haptic()
        selectedCategory = category
        refreshCategoryButtons()
        applyFilter()
        if !filtered.isEmpty
        {
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: false)
        }
    }

    @objc private func announcementTapped()
    {
        XixSourceUI.haptic()
        announcementExpanded.toggle()
        announcementBodyLabel.numberOfLines = announcementExpanded ? 0 : 2
        announcementChevron.image = UIImage(
            systemName: announcementExpanded ? "chevron.up" : "chevron.down")
        layoutHeaderIfNeeded()
        tableView.beginUpdates()
        tableView.endUpdates()
    }

    @objc private func openActivation()
    {
        XixSourceUI.haptic()
        let sheet = XixAixActivationSheetViewController()
        sheet.onActivated = { [weak self] in
            self?.refreshInfoCard()
            self?.tableView.reloadData()
        }
        XixSourceUI.presentHalfSheet(sheet, from: self)
    }

    @objc private func progressDidChange()
    {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshInstalledIDs()
            self.tableView.reloadData()
        }
    }

    private func refreshInstalledIDs()
    {
        let request = InstalledApp.fetchRequest() as NSFetchRequest<InstalledApp>
        request.propertiesToFetch = ["bundleIdentifier", "version"]
        let installed = (try? DatabaseManager.shared.viewContext.fetch(request)) ?? []
        // 包名大小写不敏感比对，并记住已装版本好判断有没有更新。
        installedVersions = Dictionary(
            installed.map { ($0.bundleIdentifier.lowercased(), $0.version) },
            uniquingKeysWith: { first, _ in first })
    }

    // MARK: 表格

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        filtered.count
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { 92 }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "XixAixAppCell", for: indexPath) as! XixAixAppCell
        let item = filtered[indexPath.row]
        let bundleID = item.app.bundleIdentifier ?? ""
        let state: XixAixAppCell.State
        if XixDownloadRecordStore.downloadedRecord(bundleIdentifier: bundleID) != nil
        {
            state = .downloaded
        }
        else if let record = XixDownloadRecordStore.record(bundleIdentifier: bundleID),
                record.state == .downloading
        {
            let bytes = XixFastDownloader.bytes(bundleID: bundleID)
            let total = bytes.total > 0 ? bytes.total : (record.sizeBytes ?? item.app.latestVersion?.size ?? 0)
            let fraction = total > 0 ? min(1, Double(bytes.written) / Double(total)) : 0
            state = .downloading(fraction: fraction, written: bytes.written, total: total,
                                 paused: XixFastDownloader.isPaused(bundleID: bundleID))
        }
        else if let installedVersion = installedVersions[bundleID.lowercased()]
        {
            // 已装但源里有新版：按钮变「更新」能点，不再灰死。
            if let latest = item.app.latestVersion?.version,
               !latest.isEmpty, latest != installedVersion
            {
                state = .update
            }
            else
            {
                state = .installed
            }
        }
        else
        {
            state = .get
        }
        cell.configure(item: item, state: state)
        cell.onGet = { [weak self] in
            self?.getTapped(item)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        XixSourceUI.haptic()
        let item = filtered[indexPath.row]
        let detail = XixAixAppDetailViewController(item: item)
        detail.onGet = { [weak self] in
            self?.getTapped(item)
        }
        navigationController?.pushViewController(detail, animated: true)
    }

    // MARK: 获取 / 安装

    private func getTapped(_ item: XixAixAppItem)
    {
        XixSourceUI.haptic(.medium)
        guard XixAixSourceStore.isActivatedValid else
        {
            // 未激活能看全部，点获取才弹卡密激活；激活完接着装这个。
            let sheet = XixAixActivationSheetViewController()
            sheet.onActivated = { [weak self] in
                self?.refreshInfoCard()
                self?.tableView.reloadData()
                self?.startInstall(item)
            }
            XixSourceUI.presentHalfSheet(sheet, from: self)
            return
        }
        startInstall(item)
    }

    private func startInstall(_ item: XixAixAppItem)
    {
        guard let bundleID = item.app.bundleIdentifier, !bundleID.isEmpty else
        {
            showMessage(title: "无法获取", message: "这个应用缺少包名信息，暂时无法下载。")
            return
        }
        // 已下载：点「导入」进待安装列表（照参考流程，下载与导入分开）。
        if XixDownloadRecordStore.downloadedRecord(bundleIdentifier: bundleID) != nil
        {
            Task { @MainActor in
                do
                {
                    try await XixDownloadRecordStore.importDownloaded(bundleIdentifier: bundleID)
                    XixSourceUI.successHaptic()
                    ToastView(text: "已导入待安装", detailText: "去「应用」页签名安装。").show(in: self)
                }
                catch
                {
                    self.showMessage(title: "导入失败", message: error.localizedDescription)
                }
                self.tableView.reloadData()
            }
            return
        }
        // 正在下载：点圆环暂停/继续。
        if XixFastDownloader.isActive(bundleID: bundleID)
        {
            if XixFastDownloader.isPaused(bundleID: bundleID)
            {
                XixFastDownloader.shared.resume(bundleID: bundleID)
            }
            else
            {
                XixFastDownloader.shared.pause(bundleID: bundleID)
            }
            tableView.reloadData()
            return
        }

        // 同步专属源那几秒里连点获取会起两笔下载抢同一文件，挡住。
        guard !startingBundleIDs.contains(bundleID) else { return }
        startingBundleIDs.insert(bundleID)
        let recordID = XixDownloadRecordStore.start(
            name: item.app.name, bundleIdentifier: bundleID, iconURL: item.app.iconURL,
            version: item.app.latestVersion?.version, sizeBytes: item.app.latestVersion?.size)

        Task { @MainActor in
            defer { self.startingBundleIDs.remove(bundleID) }
            var storeApp = self.findStoreApp(bundleIdentifier: bundleID, name: item.app.name)
            // 本地专属源是旧的、preview 已有新版时先同步，
            // 不然下下来的是旧版还以为是最新。
            let localVersion = storeApp?.latestAvailableVersion?.version
            let previewVersion = item.app.latestVersion?.version
            if storeApp == nil
                || (previewVersion != nil && localVersion != previewVersion)
            {
                // 直接同步专属源（不是只拉 preview），同步完再找。
                do
                {
                    let syncedCount = try await XixSourceAdder().syncExclusiveSource()
                    debugLog("[XixAix] exclusive source synced: \(syncedCount) apps")
                }
                catch
                {
                    let message = (error as? LocalizedError)?.errorDescription
                        ?? "专属源同步失败，请检查网络后重试。"
                    XixDownloadRecordStore.finish(id: recordID, success: false, message: message)
                    self.showMessage(title: "同步失败", message: message)
                    return
                }
                storeApp = self.findStoreApp(bundleIdentifier: bundleID, name: item.app.name)
            }
            guard let storeApp else
            {
                XixDownloadRecordStore.finish(
                    id: recordID, success: false,
                    message: "专属源已同步，但没找到这个应用。")
                self.showMessage(
                    title: "还没同步到",
                    message: "专属源已同步，但里面没找到「\(item.app.name)」（包名 \(bundleID)）。可能源数据还没更新，等一会儿再试。")
                return
            }

            guard let version = storeApp.latestAvailableVersion else
            {
                XixDownloadRecordStore.finish(id: recordID, success: false, message: "没有可下载的版本。")
                self.showMessage(title: "无法下载", message: "这个应用没有可下载的版本。")
                return
            }
            // 记下下载地址：杀后台后下载中心点「继续」能真正续下。
            XixDownloadRecordStore.setDownloadURL(id: recordID, url: version.downloadURL)
            // 只下载保存 IPA，不直接签名安装；下完点「导入」进待安装。
            let progress = Progress(totalUnitCount: 75)
            do
            {
                let tempURL = try await XixFastDownloader.shared.download(
                    url: version.downloadURL, bundleID: bundleID, progress: progress)
                let fileName = "\(recordID).ipa"
                let destination = XixDownloadRecordStore.downloadsDirectory
                    .appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                    .flatMap { Int64($0) } ?? 0
                XixDownloadRecordStore.markDownloaded(
                    id: recordID, fileName: fileName, sizeBytes: size,
                    version: item.app.latestVersion?.version)
                XixSourceUI.successHaptic()
                ToastView(text: "下载完成", detailText: "点「导入」加入待安装。").show(in: self)
            }
            catch
            {
                if (error as? URLError)?.code == .cancelled
                {
                    XixDownloadRecordStore.finish(id: recordID, success: false, message: "已取消下载")
                }
                else
                {
                    XixDownloadRecordStore.finish(
                        id: recordID, success: false, message: error.localizedDescription)
                    XixSourceUI.errorHaptic()
                    self.showMessage(title: "下载失败", message: error.localizedDescription)
                }
            }
            self.tableView.reloadData()
        }
    }

    private func findStoreApp(bundleIdentifier: String, name: String) -> StoreApp?
    {
        func fetch(predicate: NSPredicate) -> [StoreApp]
        {
            let request = StoreApp.fetchRequest() as NSFetchRequest<StoreApp>
            request.predicate = predicate
            request.returnsObjectsAsFaults = false
            return (try? DatabaseManager.shared.viewContext.fetch(request)) ?? []
        }
        // 按包名大小写不敏感找。
        // 只按包名找：按名称兜底会把同名不同包的应用下错。
        let matches = fetch(predicate: NSPredicate(
            format: "%K ==[c] %@", #keyPath(StoreApp.bundleIdentifier), bundleIdentifier))
        return matches.first { app in
            guard let sourceURL = app.source?.sourceURL else { return false }
            return XixProtectedSource.isProtectedSource(url: sourceURL)
        } ?? matches.first
    }

    private func syncAllSources() async
    {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            AppManager.shared.updateAllSources { _ in
                continuation.resume()
            }
        }
    }

    private func showMessage(title: String, message: String)
    {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

/// Aix 应用卡片：图标 / 名称 / 简介 / 版本·体积·日期 / 获取按钮。
private final class XixAixAppCell: UITableViewCell
{
    enum State
    {
        case get
        case update
        case installed
        case downloaded
        case downloading(fraction: Double, written: Int64, total: Int64, paused: Bool)
    }

    var onGet: (() -> Void)?

    private let cardView = UIView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let metaLabel = UILabel()
    private let getButton = XixSourceUI.blackCapsuleButton(title: "获取")
    private let ringView = XixProgressRingView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardView.backgroundColor = ShellTheme.card
        cardView.layer.cornerRadius = 16
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        iconView.layer.cornerRadius = 14
        iconView.clipsToBounds = true
        iconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(iconView)

        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.numberOfLines = 1
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = ShellTheme.secondaryText
        subtitleLabel.numberOfLines = 1
        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = ShellTheme.secondaryText
        metaLabel.numberOfLines = 1

        let textStack = UIStackView(arrangedSubviews: [nameLabel, subtitleLabel, metaLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)

        getButton.translatesAutoresizingMaskIntoConstraints = false
        getButton.addTarget(self, action: #selector(getButtonTapped), for: .touchUpInside)
        cardView.addSubview(getButton)
        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.isHidden = true
        ringView.onTap = { [weak self] in self?.onGet?() }
        cardView.addSubview(ringView)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            iconView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: getButton.leadingAnchor, constant: -10),
            getButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            getButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            getButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            getButton.heightAnchor.constraint(equalToConstant: 32),
            ringView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -18),
            ringView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 30),
            ringView.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func getButtonTapped()
    {
        onGet?()
    }

    func configure(item: XixAixAppItem, state: State)
    {
        nameLabel.text = item.app.name.isEmpty ? "未命名应用" : item.app.name
        subtitleLabel.text = [item.app.subtitle, item.app.developerName].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "暂无简介"
        metaLabel.text = item.metaText
        xixSetRemoteIcon(iconView, url: item.app.iconURL, placeholderSymbol: "app.fill", fallbackName: item.app.name)

        ringView.isHidden = true
        getButton.isHidden = false
        metaLabel.text = item.metaText
        switch state
        {
        case .get:
            getButton.isEnabled = true
            getButton.alpha = 1
            getButton.configuration?.title = "获取"
            getButton.configuration?.baseBackgroundColor = ShellTheme.accentColor
            getButton.configuration?.baseForegroundColor = ShellTheme.onAccentColor
        case .update:
            getButton.isEnabled = true
            getButton.alpha = 1
            getButton.configuration?.title = "更新"
            getButton.configuration?.baseBackgroundColor = ShellTheme.accentColor
            getButton.configuration?.baseForegroundColor = ShellTheme.onAccentColor
        case .installed:
            getButton.isEnabled = false
            getButton.alpha = 1
            getButton.configuration?.title = "已安装"
            getButton.configuration?.baseBackgroundColor = ShellTheme.separator
            getButton.configuration?.baseForegroundColor = ShellTheme.secondaryText
        case .downloaded:
            getButton.isEnabled = true
            getButton.alpha = 1
            getButton.configuration?.title = "导入"
            getButton.configuration?.baseBackgroundColor = ShellTheme.accentColor
            getButton.configuration?.baseForegroundColor = ShellTheme.onAccentColor
        case .downloading(let fraction, let written, let total, let paused):
            getButton.isHidden = true
            ringView.isHidden = false
            ringView.setProgress(fraction, paused: paused)
            if total > 0
            {
                metaLabel.text = (paused ? "已暂停 · " : "")
                    + "\(XixSourceUI.sizeText(max(written, 0)) ?? "0 KB") / \(XixSourceUI.sizeText(total) ?? "")"
            }
            else
            {
                metaLabel.text = paused ? "已暂停" : "正在下载…"
            }
        }
    }
}

/// 点应用卡片进的简介页：图标 / 名称 / 元信息 / 完整简介 / 获取。
private final class XixAixAppDetailViewController: UIViewController
{
    var onGet: (() -> Void)?

    private let item: XixAixAppItem
    private var getButton: UIButton?
    private var stateTimer: Timer?

    init(item: XixAixAppItem)
    {
        self.item = item
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = item.app.name
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = ShellTheme.background

        let iconView = UIImageView()
        iconView.layer.cornerRadius = 18
        iconView.clipsToBounds = true
        iconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        xixSetRemoteIcon(iconView, url: item.app.iconURL, placeholderSymbol: "app.fill", fallbackName: item.app.name)

        let nameLabel = UILabel()
        nameLabel.text = item.app.name
        nameLabel.font = .systemFont(ofSize: 22, weight: .bold)
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.numberOfLines = 0

        let subtitleLabel = UILabel()
        subtitleLabel.text = item.app.subtitle?.isEmpty == false ? item.app.subtitle : "暂无简介"
        subtitleLabel.font = .systemFont(ofSize: 15)
        subtitleLabel.textColor = ShellTheme.secondaryText
        subtitleLabel.numberOfLines = 0

        let metaLabel = UILabel()
        var metaParts = [item.metaText]
        if let developer = item.app.developerName, !developer.isEmpty
        {
            metaParts.append("开发者 \(developer)")
        }
        if let minOS = item.app.latestVersion?.minOSVersion, !minOS.isEmpty
        {
            metaParts.append("需 iOS \(minOS) 以上")
        }
        metaLabel.text = metaParts.filter { !$0.isEmpty }.joined(separator: " · ")
        metaLabel.font = .systemFont(ofSize: 13)
        metaLabel.textColor = ShellTheme.secondaryText
        metaLabel.numberOfLines = 0

        let descriptionLabel = UILabel()
        descriptionLabel.text = [item.app.localizedDescription, item.app.subtitle].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "暂无简介。"
        descriptionLabel.font = .systemFont(ofSize: 15)
        descriptionLabel.textColor = ShellTheme.primaryText
        descriptionLabel.numberOfLines = 0

        let getButton = XixSourceUI.blackCapsuleButton(title: "获取", fontSize: 17)
        self.getButton = getButton
        getButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        getButton.addTarget(self, action: #selector(getTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [
            iconView, nameLabel, subtitleLabel, metaLabel, descriptionLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        view.addSubview(scrollView)
        getButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(getButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: getButton.topAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
            iconView.widthAnchor.constraint(equalToConstant: 84),
            iconView.heightAnchor.constraint(equalToConstant: 84),
            getButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            getButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            getButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        refreshButton()
        stateTimer?.invalidate()
        stateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshButton()
        }
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        stateTimer?.invalidate()
        stateTimer = nil
    }

    /// 按钮跟列表同状态：下载中显示进度、已下载变导入、已装变已安装，
    /// 不能永远写「获取」点了才知道在暂停。
    private func refreshButton()
    {
        guard let getButton else { return }
        let bundleID = item.app.bundleIdentifier ?? ""
        var title = "获取"
        var enabled = true
        if XixFastDownloader.isActive(bundleID: bundleID)
        {
            let bytes = XixFastDownloader.bytes(bundleID: bundleID)
            let total = bytes.total > 0 ? bytes.total : (item.app.latestVersion?.size ?? 0)
            let percent = total > 0 ? Int(min(1, Double(bytes.written) / Double(total)) * 100) : 0
            title = XixFastDownloader.isPaused(bundleID: bundleID)
                ? "继续下载 \(percent)%" : "暂停下载 \(percent)%"
        }
        else if XixDownloadRecordStore.downloadedRecord(bundleIdentifier: bundleID) != nil
        {
            title = "导入待安装"
        }
        else
        {
            let request = InstalledApp.fetchRequest() as NSFetchRequest<InstalledApp>
            request.predicate = NSPredicate(
                format: "%K ==[c] %@", #keyPath(InstalledApp.bundleIdentifier), bundleID)
            if let installed = (try? DatabaseManager.shared.viewContext.fetch(request))?.first
            {
                if let latest = item.app.latestVersion?.version,
                   !latest.isEmpty, latest != installed.version
                {
                    title = "更新到 v\(latest)"
                }
                else
                {
                    title = "已安装"
                    enabled = false
                }
            }
        }
        getButton.configuration?.title = title
        getButton.isEnabled = enabled
        getButton.alpha = enabled ? 1 : 0.5
    }

    @objc private func getTapped()
    {
        onGet?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.refreshButton()
        }
    }
}
