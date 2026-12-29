//
//  XixAixSourceViewController.swift
//  Xix：Aix 内置源的激活 / 续费兑换半屏、下载中心，以及源页共享的
//  小工具（拼音搜索、图标缓存、黑底白字按钮、触觉反馈）。
//
//  红线：卡密输入框为安全输入，不自动填充、不记录历史、不落盘明文；
//  界面只显示卡密尾号与设备 ID 尾号，完整 UDID 不展示、不分享；
//  内置源专属地址不展示、不复制、不导出（见 XixAixSource.swift）。
//  原创界面，全简体中文，蓝主题。
//

#if os(iOS)
import UIKit
import CoreData

// MARK: - 源页共享 UI 小工具

enum XixSourceUI
{
    /// 跟随外面主题选的颜色（选啥色就啥色，含黑色主题）。
    static var blue: UIColor { ShellTheme.accentColor }

    static func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light)
    {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func successHaptic()
    {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func errorHaptic()
    {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// 黑底白字胶囊按钮（源页主操作统一用这个）。
    static func blackCapsuleButton(title: String, fontSize: CGFloat = 15) -> UIButton
    {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = ShellTheme.accentColor
        config.baseForegroundColor = ShellTheme.onAccentColor
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: fontSize, weight: .semibold)
            return attributes
        }
        let button = UIButton(configuration: config)
        return button
    }

    /// 以半屏（可上拉到全屏）方式弹出，带抓手。
    static func presentHalfSheet(_ viewController: UIViewController, from presenter: UIViewController)
    {
        viewController.modalPresentationStyle = .pageSheet
        if let sheet = viewController.sheetPresentationController
        {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 20
        }
        presenter.present(viewController, animated: true)
    }

    // MARK: 拼音 / 首字母搜索

    /// 把中文名转成拼音全拼（无空格）与首字母串。
    /// 例：「工具箱」→ ("gongjuxiang", "gjx")；英文名按单词取首字母。
    static func pinyinKeys(for text: String) -> (full: String, initials: String)
    {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let syllables = latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let full = syllables.joined()
        let initials = syllables.compactMap { $0.first }.map(String.init).joined()
        return (full, initials)
    }

    /// 查询串归一化：小写、去空格。
    static func normalizedQuery(_ query: String) -> String
    {
        query.lowercased().replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 名称 / 拼音全拼 / 首字母任一命中即算匹配。
    /// `keys` 传预计算好的 pinyinKeys，避免每次按键对上千条重算转写。
    static func matches(query: String, texts: [String], keys: (full: String, initials: String)? = nil) -> Bool
    {
        let normalized = normalizedQuery(query)
        guard !normalized.isEmpty else { return true }
        for text in texts where text.localizedCaseInsensitiveContains(query)
        {
            return true
        }
        let keys = keys ?? pinyinKeys(for: texts.first ?? "")
        return keys.full.contains(normalized) || keys.initials.hasPrefix(normalized)
    }

    // MARK: 格式化

    static func sizeText(_ bytes: Int64?) -> String?
    {
        guard let bytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let minuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func dayText(_ date: Date?) -> String?
    {
        guard let date else { return nil }
        return dayFormatter.string(from: date)
    }

    static func minuteText(_ date: Date?) -> String?
    {
        guard let date else { return nil }
        return minuteFormatter.string(from: date)
    }
}

// MARK: - 远程图标缓存（源页 / 下载中心共用）

final class XixRemoteImageLoader
{
    static let shared = XixRemoteImageLoader()

    private let cache = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: [(UIImage?) -> Void]] = [:]
    private let lock = NSLock()

    private init()
    {
        cache.countLimit = 400
    }

    func cachedImage(for url: URL) -> UIImage?
    {
        cache.object(forKey: url as NSURL)
    }

    /// 回调在主线程。同一 URL 的并发请求合并成一次下载。
    func load(_ url: URL, completion: @escaping (UIImage?) -> Void)
    {
        if let image = cachedImage(for: url)
        {
            DispatchQueue.main.async { completion(image) }
            return
        }

        lock.lock()
        if inFlight[url] != nil
        {
            inFlight[url]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[url] = [completion]
        lock.unlock()

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap { UIImage(data: $0) }
            guard let self else { return }
            if let image
            {
                self.cache.setObject(image, forKey: url as NSURL)
            }
            self.lock.lock()
            let callbacks = self.inFlight.removeValue(forKey: url) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for callback in callbacks { callback(image) }
            }
        }.resume()
    }
}

/// 给图标视图挂远程图：先占位，回来后核对 URL 还对得上才换图，
/// 避免列表复用时串图。`token` 由调用方存当前 URL。
func xixSetRemoteIcon(_ imageView: UIImageView, url: URL?, placeholderSymbol: String,
                      placeholderImage: UIImage? = nil)
{
    imageView.layer.setValue(url, forKey: "xixIconURL")
    imageView.image = placeholderImage ?? UIImage(systemName: placeholderSymbol)
    imageView.tintColor = XixSourceUI.blue
    imageView.contentMode = placeholderImage == nil ? .scaleAspectFit : .scaleAspectFill
    guard let url else { return }
    if let cached = XixRemoteImageLoader.shared.cachedImage(for: url)
    {
        imageView.image = cached
        imageView.contentMode = .scaleAspectFill
        return
    }
    XixRemoteImageLoader.shared.load(url) { [weak imageView] image in
        guard let imageView, let image else { return }
        // 调用方在复用时会先重置占位；这里再核对一次当前任务 URL。
        guard (imageView.layer.value(forKey: "xixIconURL") as? URL) == url else { return }
        imageView.image = image
        imageView.contentMode = .scaleAspectFill
    }
}

// MARK: - 下载记录（下载中心「已完成 / 失败」的真实来源之一）
//
// 底座没有统一的下载队列对外接口：进行中的任务挂在
// AppManager 的 installationProgress / refreshProgress（按包名查），
// 已完成只能从已安装应用反推。Xix 自己发起的获取（Aix 详情页点
// 「获取」）在这里记一笔，下载中心再与实时进度、已安装列表合并展示。

struct XixDownloadRecord: Codable, Identifiable
{
    enum State: String, Codable
    {
        case downloading
        case finished
        case failed
    }

    let id: String
    var name: String
    var bundleIdentifier: String
    var iconURLString: String?
    var date: Date
    var state: State
    var message: String?
}

enum XixDownloadRecordStore
{
    static let didChangeNotification = Notification.Name("com.aix.xix.downloadRecordsDidChange")

    private static let defaultsKey = "xix.downloadRecords.v1"
    private static let maxRecords = 100

    static func records() -> [XixDownloadRecord]
    {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([XixDownloadRecord].self, from: data)
        else { return [] }
        return decoded.sorted { $0.date > $1.date }
    }

    private static func save(_ records: [XixDownloadRecord])
    {
        let trimmed = Array(records.sorted { $0.date > $1.date }.prefix(maxRecords))
        if let data = try? JSONEncoder().encode(trimmed)
        {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// 开始一笔下载；同包名旧的进行中记录直接复用，避免重复行。
    @discardableResult
    static func start(name: String, bundleIdentifier: String, iconURL: URL?) -> String
    {
        var hidden = hiddenBundleIDs
        hidden.remove(bundleIdentifier)
        hiddenBundleIDs = hidden
        var all = records()
        if let index = all.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier && $0.state == .downloading })
        {
            all[index].date = Date()
            all[index].name = name
            all[index].iconURLString = iconURL?.absoluteString
            let id = all[index].id
            save(all)
            return id
        }
        let record = XixDownloadRecord(
            id: UUID().uuidString, name: name, bundleIdentifier: bundleIdentifier,
            iconURLString: iconURL?.absoluteString, date: Date(),
            state: .downloading, message: nil)
        all.append(record)
        save(all)
        return record.id
    }

    static func finish(id: String, success: Bool, message: String? = nil)
    {
        var all = records()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].state = success ? .finished : .failed
        all[index].date = Date()
        all[index].message = message
        save(all)
    }

    /// 清除时刻：已完成列表还会从已安装应用反推，只删记录会立刻
    /// 重新冒出来，所以同时记下清除时间，之前的已安装不再展示。
    static var clearedThrough: Date
    {
        get { Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "xix.downloadClearedThrough")) }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "xix.downloadClearedThrough") }
    }

    static var hiddenBundleIDs: Set<String>
    {
        get { Set(UserDefaults.standard.stringArray(forKey: "xix.downloadHidden") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "xix.downloadHidden") }
    }

    /// 清掉已完成与失败记录；进行中的保留。真清除：反推的已安装
    /// 记录靠 clearedThrough 一并挡住，不会再冒出来。
    static func clearFinished()
    {
        clearedThrough = Date()
        save(records().filter { $0.state == .downloading })
    }

    /// 左滑删除单条：删记录 + 隐藏该包名的反推记录。
    static func deleteRecord(bundleIdentifier: String)
    {
        var hidden = hiddenBundleIDs
        hidden.insert(bundleIdentifier)
        hiddenBundleIDs = hidden
        save(records().filter { $0.bundleIdentifier != bundleIdentifier })
    }
}

// MARK: - 激活 / 续费兑换半屏
//
// 点 Aix 详情右上钥匙、或未激活时点「获取」，都弹这个半屏。
// 设备 ID 自动取配对 UDID（safeFetchUDID），取不到就提示先配对，
// 不提供手填 UDID 为主的路径；界面只露尾号。

final class XixAixActivationSheetViewController: UIViewController
{
    /// 激活成功后回调（调用方可接着发起刚才的获取）。
    var onActivated: (() -> Void)?

    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let deviceLabel = UILabel()
    private let deviceSpinner = UIActivityIndicatorView(style: .medium)
    private let cardField = UITextField()
    private let pasteButton = UIButton(type: .system)
    private let activateButton = XixSourceUI.blackCapsuleButton(title: "激活", fontSize: 17)
    private let deactivateButton = UIButton(type: .system)
    private let errorLabel = UILabel()
    private let hintLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    private var isWorking = false
    private var pairedUDID: String?

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText

        statusLabel.font = .systemFont(ofSize: 15)
        statusLabel.textColor = ShellTheme.secondaryText
        statusLabel.numberOfLines = 0

        deviceLabel.font = .systemFont(ofSize: 15)
        deviceLabel.textColor = ShellTheme.primaryText
        deviceLabel.numberOfLines = 0
        deviceSpinner.color = XixSourceUI.blue
        deviceSpinner.hidesWhenStopped = true

        cardField.placeholder = "输入源卡卡密（AIXS- 开头）"
        cardField.borderStyle = .roundedRect
        cardField.isSecureTextEntry = true
        cardField.autocapitalizationType = .allCharacters
        cardField.autocorrectionType = .no
        cardField.textContentType = .none
        cardField.returnKeyType = .done
        cardField.keyboardType = .asciiCapable
        cardField.delegate = self
        cardField.addTarget(self, action: #selector(cardFieldChanged), for: .editingChanged)
        cardField.heightAnchor.constraint(equalToConstant: 50).isActive = true

        pasteButton.setTitle("粘贴", for: .normal)
        pasteButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        pasteButton.setTitleColor(XixSourceUI.blue, for: .normal)
        pasteButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)

        activateButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        activateButton.addTarget(self, action: #selector(activateTapped), for: .touchUpInside)

        deactivateButton.setTitle("解除本机绑定", for: .normal)
        deactivateButton.setTitleColor(.systemRed, for: .normal)
        deactivateButton.titleLabel?.font = .systemFont(ofSize: 15)
        deactivateButton.addTarget(self, action: #selector(deactivateTapped), for: .touchUpInside)

        errorLabel.font = .systemFont(ofSize: 14)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true

        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.textColor = ShellTheme.secondaryText
        hintLabel.numberOfLines = 0
        hintLabel.text = "卡密与本机设备绑定，一张卡只能绑一台设备。"
            + "续费兑换直接输入新卡密即可，到期时间顺延。"
            + "内置源为专属使用，不提供分享或复制源网址。"
            + "没有卡密请联系卖家购买源卡。"

        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = ShellTheme.secondaryText
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let deviceRow = UIStackView(arrangedSubviews: [deviceSpinner, deviceLabel])
        deviceRow.axis = .horizontal
        deviceRow.spacing = 8
        deviceRow.alignment = .center

        let cardRow = UIStackView(arrangedSubviews: [cardField, pasteButton])
        cardRow.axis = .horizontal
        cardRow.spacing = 12
        cardRow.alignment = .center
        cardField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [
            titleLabel, statusLabel, deviceRow, cardRow,
            errorLabel, activateButton, deactivateButton, hintLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        view.addSubview(scrollView)
        view.addSubview(closeButton)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -48),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
        ])

        refreshState()
        fetchPairedUDID()
    }

    private func refreshState()
    {
        let stored = XixAixSourceStore.load()
        let activated = stored != nil
        titleLabel.text = activated ? "续费 / 兑换" : "激活 Aix 源"
        if let stored
        {
            if let expiresAt = stored.expiresAt, let text = XixSourceUI.minuteText(expiresAt)
            {
                statusLabel.text = "会员到期：\(text)（\(stored.cardSuffix)）"
            }
            else
            {
                statusLabel.text = "已激活（\(stored.cardSuffix)）"
            }
        }
        else
        {
            statusLabel.text = "未激活：可以浏览全部应用，点「获取」下载需要先激活。"
        }
        deactivateButton.isHidden = !activated
        updateActivateButton()
    }

    private func updateActivateButton()
    {
        let hasCard = !(cardField.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let ready = !isWorking && pairedUDID != nil && hasCard
        activateButton.isEnabled = ready
        activateButton.alpha = ready ? 1 : 0.35
        let title = XixAixSourceStore.isActivated ? "续费兑换" : "激活并添加源"
        activateButton.configuration?.title = isWorking ? "处理中…" : title
        cardField.isEnabled = !isWorking
        pasteButton.isEnabled = !isWorking
        deactivateButton.isEnabled = !isWorking
    }

    /// 自动取配对 UDID：只显示尾号，完整值不进界面。
    private func fetchPairedUDID()
    {
        deviceLabel.text = "正在读取本机配对信息…"
        deviceSpinner.startAnimating()
        Task { @MainActor in
            defer { self.deviceSpinner.stopAnimating() }
            do
            {
                let udid = try await PairingFileManager.shared.resolveUDID()
                self.pairedUDID = udid
                self.deviceLabel.text = "本机已配对 · 设备 ID 尾号 \(udid.suffix(4))"
            }
            catch
            {
                self.pairedUDID = nil
                self.deviceLabel.text = (error as? LocalizedError)?.errorDescription
                    ?? "设备号没读出来，请重试。"
            }
            self.updateActivateButton()
        }
    }

    @objc private func cardFieldChanged()
    {
        errorLabel.isHidden = true
        updateActivateButton()
    }

    @objc private func pasteTapped()
    {
        XixSourceUI.haptic()
        if let text = UIPasteboard.general.string
        {
            cardField.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            cardFieldChanged()
        }
    }

    @objc private func closeTapped()
    {
        XixSourceUI.haptic()
        dismiss(animated: true)
    }

    @objc private func activateTapped()
    {
        guard !isWorking, pairedUDID != nil,
              let rawCode = cardField.text, !rawCode.isEmpty else { return }
        XixSourceUI.haptic(.medium)
        isWorking = true
        errorLabel.isHidden = true
        updateActivateButton()

        Task { @MainActor in
            do
            {
                // 激活器内部会再次自动取配对 UDID 并绑卡，不用手填。
                try await XixAixSourceActivator.activate(cardCode: rawCode)
                self.cardField.text = nil
                self.isWorking = false
                XixSourceUI.successHaptic()
                let callback = self.onActivated
                self.dismiss(animated: true) { callback?() }
            }
            catch
            {
                self.isWorking = false
                XixSourceUI.errorHaptic()
                self.errorLabel.text = (error as? LocalizedError)?.errorDescription
                    ?? "激活失败，请稍后重试。"
                self.errorLabel.isHidden = false
                self.refreshState()
            }
        }
    }

    @objc private func deactivateTapped()
    {
        guard !isWorking else { return }
        XixSourceUI.haptic()
        let alert = UIAlertController(
            title: "解除本机绑定？",
            message: "将从源页移除 Aix 软件源并清除本机激活信息。"
                + "服务端绑定可能仍在，换机激活如提示已绑定，请联系卖家解绑。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "解除绑定", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.isWorking = true
            self.updateActivateButton()
            Task { @MainActor in
                do
                {
                    try await XixAixSourceActivator.deactivate()
                    self.isWorking = false
                    self.refreshState()
                }
                catch
                {
                    self.isWorking = false
                    self.errorLabel.text = (error as? LocalizedError)?.errorDescription
                        ?? "解除绑定失败，请稍后重试。"
                    self.errorLabel.isHidden = false
                    self.refreshState()
                }
            }
        })
        present(alert, animated: true)
    }
}

extension XixAixActivationSheetViewController: UITextFieldDelegate
{
    func textFieldShouldReturn(_ textField: UITextField) -> Bool
    {
        textField.resignFirstResponder()
        activateTapped()
        return true
    }
}

// MARK: - 下载中心（半屏）
//
// 正在下载：扫已安装 / 待安装 / 全部源应用的包名，逐个查
// AppManager 的实时进度（底座没有对外枚举队列的接口，这是能拿到
// 的真实状态）；已完成：Xix 下载记录 + 已安装应用（按安装时间）；
// 失败：Xix 下载记录里的失败项。打开期间定时刷新进度条，
// 并监听进度变化通知重扫。

final class XixDownloadCenterViewController: UIViewController, UITableViewDataSource, UITableViewDelegate
{
    private struct Item
    {
        var name: String
        var bundleIdentifier: String
        var iconURL: URL?
        var localIcon: UIImage?
        var detail: String
        var progress: Double? // 非 nil = 正在下载
        var isFailed: Bool = false
    }

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private var timer: Timer?

    private var activeItems: [Item] = []
    private var finishedItems: [Item] = []
    private var failedItems: [Item] = []

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        let titleLabel = UILabel()
        titleLabel.text = "下载中心"
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText

        let clearButton = UIButton(type: .system)
        clearButton.setTitle("清除记录", for: .normal)
        clearButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        clearButton.setTitleColor(XixSourceUI.blue, for: .normal)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = ShellTheme.secondaryText
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [titleLabel, clearButton, closeButton])
        header.axis = .horizontal
        header.spacing = 16
        header.alignment = .center
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)

        tableView.backgroundColor = ShellTheme.background
        tableView.separatorStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(XixDownloadCell.self, forCellReuseIdentifier: "XixDownloadCell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        emptyLabel.text = "暂无下载任务\n在源里点「获取」后，进度会显示在这里。"
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = ShellTheme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            tableView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])

        NotificationCenter.default.addObserver(
            self, selector: #selector(progressDidChange),
            name: AppManager.didChangeAppProgressNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(progressDidChange),
            name: XixDownloadRecordStore.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(progressDidChange),
            name: PendingIPAStore.didChangeNotification, object: nil)

        reload()
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshActiveProgress()
        }
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    @objc private func closeTapped()
    {
        XixSourceUI.haptic()
        dismiss(animated: true)
    }

    @objc private func clearTapped()
    {
        XixSourceUI.haptic()
        XixDownloadRecordStore.clearFinished()
        reload()
    }

    @objc private func progressDidChange()
    {
        // 进度通知可能在后台线程发出。
        DispatchQueue.main.async { [weak self] in self?.reload() }
    }

    // MARK: 数据合并

    private func reload()
    {
        let context = DatabaseManager.shared.viewContext

        // 候选包名 → 名称 / 图标：源应用 + 已安装 + 待安装 + 下载记录。
        var names: [String: (name: String, iconURL: URL?)] = [:]
        let storeRequest = StoreApp.fetchRequest() as NSFetchRequest<StoreApp>
        storeRequest.propertiesToFetch = ["name", "bundleIdentifier", "iconURL"]
        storeRequest.returnsObjectsAsFaults = false
        for app in (try? context.fetch(storeRequest)) ?? []
        {
            names[app.bundleIdentifier] = (app.name, app.iconURL)
        }

        let installedRequest = InstalledApp.fetchRequest() as NSFetchRequest<InstalledApp>
        installedRequest.returnsObjectsAsFaults = false
        let installed = (try? context.fetch(installedRequest)) ?? []
        for app in installed where names[app.bundleIdentifier] == nil
        {
            names[app.bundleIdentifier] = (app.name, app.storeApp?.iconURL)
        }

        var localIcons: [String: UIImage] = [:]
        for item in PendingIPAStore.shared.items
        {
            if names[item.bundleIdentifier] == nil
            {
                names[item.bundleIdentifier] = (item.name, nil)
            }
            localIcons[item.bundleIdentifier] = PendingIPAStore.shared.icon(for: item)
        }

        let records = XixDownloadRecordStore.records()
        for record in records where names[record.bundleIdentifier] == nil
        {
            names[record.bundleIdentifier] = (record.name, record.iconURLString.flatMap { URL(string: $0) })
        }

        // 正在下载：逐个包名查实时进度。
        var active: [Item] = []
        var activeIDs = Set<String>()
        for (bundleID, info) in names
        {
            guard let progress = AppManager.shared.refreshProgress(forBundleID: bundleID),
                  !progress.isCancelled, progress.fractionCompleted < 1.0 else { continue }
            activeIDs.insert(bundleID)
            active.append(Item(
                name: info.name, bundleIdentifier: bundleID, iconURL: info.iconURL,
                localIcon: localIcons[bundleID],
                detail: "正在下载安装…" + (XixFastDownloader.speedText(bundleID: bundleID).map { " · \($0)" } ?? ""),
                progress: progress.fractionCompleted))
        }
        // 记录里标了进行中、但进度还没注册上的（刚点获取），也先显示。
        for record in records where record.state == .downloading && !activeIDs.contains(record.bundleIdentifier)
        {
            active.append(Item(
                name: record.name, bundleIdentifier: record.bundleIdentifier,
                iconURL: record.iconURLString.flatMap { URL(string: $0) },
                localIcon: nil, detail: "准备中…", progress: 0))
        }
        activeItems = active.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        // 已完成：下载记录（成功）+ 已安装应用，按时间倒序去重。
        var finished: [Item] = []
        var finishedIDs = Set<String>()
        for record in records where record.state == .finished && !activeIDs.contains(record.bundleIdentifier)
        {
            finishedIDs.insert(record.bundleIdentifier)
            finished.append(Item(
                name: record.name, bundleIdentifier: record.bundleIdentifier,
                iconURL: record.iconURLString.flatMap { URL(string: $0) },
                localIcon: nil,
                detail: "已完成 · \(XixSourceUI.minuteText(record.date) ?? "")",
                progress: nil))
        }
        let installedSorted = installed.sorted { $0.installedDate > $1.installedDate }
        for app in installedSorted.prefix(50)
        where !finishedIDs.contains(app.bundleIdentifier) && !activeIDs.contains(app.bundleIdentifier)
            && app.installedDate > XixDownloadRecordStore.clearedThrough
            && !XixDownloadRecordStore.hiddenBundleIDs.contains(app.bundleIdentifier)
        {
            finished.append(Item(
                name: app.name, bundleIdentifier: app.bundleIdentifier,
                iconURL: app.storeApp?.iconURL, localIcon: nil,
                detail: "已安装 · \(XixSourceUI.dayText(app.installedDate) ?? "")",
                progress: nil))
        }
        finishedItems = finished

        failedItems = records.filter { $0.state == .failed && !XixDownloadRecordStore.hiddenBundleIDs.contains($0.bundleIdentifier) }.map { record in
            Item(name: record.name, bundleIdentifier: record.bundleIdentifier,
                 iconURL: record.iconURLString.flatMap { URL(string: $0) },
                 localIcon: nil,
                 detail: record.message ?? "下载失败",
                 progress: nil, isFailed: true)
        }

        emptyLabel.isHidden = !(activeItems.isEmpty && finishedItems.isEmpty && failedItems.isEmpty)
        tableView.reloadData()
    }

    /// 定时只更新进行中进度，不重扫全库。
    private func refreshActiveProgress()
    {
        guard !activeItems.isEmpty else { return }
        var changed = false
        for index in activeItems.indices
        {
            let bundleID = activeItems[index].bundleIdentifier
            if let progress = AppManager.shared.refreshProgress(forBundleID: bundleID),
               !progress.isCancelled, progress.fractionCompleted < 1.0
            {
                activeItems[index].progress = progress.fractionCompleted
                activeItems[index].detail = "正在下载安装…" + (XixFastDownloader.speedText(bundleID: bundleID).map { " · \($0)" } ?? "")
            }
            else if activeItems[index].progress != nil
            {
                changed = true // 已结束，整表重扫归类
            }
        }
        if changed
        {
            reload()
        }
        else
        {
            tableView.reloadData()
        }
    }

    // MARK: 表格

    private var sections: [(title: String, items: [Item])]
    {
        var result: [(String, [Item])] = []
        if !activeItems.isEmpty { result.append((title: "正在下载", items: activeItems)) }
        if !finishedItems.isEmpty { result.append((title: "已完成", items: finishedItems)) }
        if !failedItems.isEmpty { result.append((title: "下载失败", items: failedItems)) }
        return result
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        sections[section].items.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        let label = UILabel()
        label.text = sections[section].title
        label.font = .systemFont(ofSize: 15, weight: .bold)
        label.textColor = ShellTheme.primaryText
        let container = UIView()
        container.backgroundColor = ShellTheme.background
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 42 }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "XixDownloadCell", for: indexPath) as! XixDownloadCell
        let item = sections[indexPath.section].items[indexPath.row]
        cell.configure(name: item.name, detail: item.detail,
                       progress: item.progress, isFailed: item.isFailed,
                       iconURL: item.iconURL, localIcon: item.localIcon,
                       isPaused: XixFastDownloader.isPaused(bundleID: item.bundleIdentifier))
        cell.onTogglePause = { [weak self] in
            XixSourceUI.haptic(.medium)
            if XixFastDownloader.isPaused(bundleID: item.bundleIdentifier)
            {
                XixFastDownloader.shared.resume(bundleID: item.bundleIdentifier)
            }
            else
            {
                XixFastDownloader.shared.pause(bundleID: item.bundleIdentifier)
            }
            self?.reload()
        }
        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { 76 }

    /// 左滑删除（带触感反馈）。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration?
    {
        let item = sections[indexPath.section].items[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
            XixSourceUI.haptic(.medium)
            if item.progress != nil
            {
                XixFastDownloader.shared.cancel(bundleID: item.bundleIdentifier)
            }
            XixDownloadRecordStore.deleteRecord(bundleIdentifier: item.bundleIdentifier)
            self?.reload()
            completion(true)
        }
        delete.image = UIImage(systemName: "trash")
        let config = UISwipeActionsConfiguration(actions: [delete])
        config.performsFirstActionWithFullSwipe = true
        return config
    }
}

private final class XixDownloadCell: UITableViewCell
{
    private let cardView = UIView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let percentLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let pauseButton = UIButton(type: .system)
    var onTogglePause: (() -> Void)?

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

        iconView.layer.cornerRadius = 12
        iconView.clipsToBounds = true
        iconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(iconView)

        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.numberOfLines = 1
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = ShellTheme.secondaryText
        detailLabel.numberOfLines = 1
        percentLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        percentLabel.textColor = XixSourceUI.blue
        progressView.progressTintColor = XixSourceUI.blue
        progressView.trackTintColor = ShellTheme.separator

        let textStack = UIStackView(arrangedSubviews: [nameLabel, detailLabel, progressView])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(percentLabel)
        pauseButton.tintColor = XixSourceUI.blue
        pauseButton.translatesAutoresizingMaskIntoConstraints = false
        pauseButton.addAction(UIAction { [weak self] _ in self?.onTogglePause?() }, for: .touchUpInside)
        cardView.addSubview(pauseButton)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            iconView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStack.trailingAnchor.constraint(equalTo: percentLabel.leadingAnchor, constant: -10),
            percentLabel.trailingAnchor.constraint(equalTo: pauseButton.leadingAnchor, constant: -6),
            percentLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            pauseButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10),
            pauseButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            pauseButton.widthAnchor.constraint(equalToConstant: 36),
            pauseButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, detail: String, progress: Double?,
                   isFailed: Bool, iconURL: URL?, localIcon: UIImage?, isPaused: Bool = false)
    {
        nameLabel.text = name
        detailLabel.text = detail
        detailLabel.textColor = isFailed ? .systemRed : ShellTheme.secondaryText
        pauseButton.isHidden = progress == nil
        pauseButton.setImage(UIImage(systemName: isPaused ? "play.circle.fill" : "pause.circle.fill",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 26)), for: .normal)
        if let progress
        {
            progressView.isHidden = false
            progressView.progress = Float(progress)
            percentLabel.text = "\(Int((progress * 100).rounded()))%"
            percentLabel.isHidden = false
        }
        else
        {
            progressView.isHidden = true
            percentLabel.isHidden = true
        }
        if let localIcon
        {
            iconView.layer.setValue(nil, forKey: "xixIconURL")
            iconView.image = localIcon
            iconView.contentMode = .scaleAspectFill
        }
        else
        {
            xixSetRemoteIcon(iconView, url: iconURL, placeholderSymbol: "app.fill")
        }
    }
}

// MARK: - 全屏激活页（「我的」等入口用；表单与半屏共用一份）

final class XixAixSourceViewController: UIViewController
{
    private let statusLabel = UILabel()
    private let openButton = XixSourceUI.blackCapsuleButton(title: "激活 / 续费兑换", fontSize: 17)
    private let hintLabel = UILabel()

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "Aix 软件源"
        view.backgroundColor = ShellTheme.background

        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.textColor = ShellTheme.primaryText
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0

        openButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)

        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = ShellTheme.secondaryText
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.text = "输入购买的源卡卡密后，Xix 会把 Aix 软件源添加到源页，"
            + "之后在源页浏览、安装应用即可。卡密与本机绑定，"
            + "换机或重装后可能需要重新绑定。"
            + "内置源为专属使用，不提供分享或复制源网址。"

        let stack = UIStackView(arrangedSubviews: [statusLabel, openButton, hintLabel])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 32),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
        ])
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        if let stored = XixAixSourceStore.load()
        {
            if let expiresAt = stored.expiresAt, let text = XixSourceUI.minuteText(expiresAt)
            {
                statusLabel.text = "已激活 · 会员到期 \(text)"
            }
            else
            {
                statusLabel.text = XixAixSourceStore.displayText
            }
        }
        else
        {
            statusLabel.text = "尚未激活"
        }
    }

    @objc private func openTapped()
    {
        XixSourceUI.haptic()
        let sheet = XixAixActivationSheetViewController()
        sheet.onActivated = { [weak self] in
            self?.viewWillAppear(false)
        }
        XixSourceUI.presentHalfSheet(sheet, from: self)
    }
}
#endif
