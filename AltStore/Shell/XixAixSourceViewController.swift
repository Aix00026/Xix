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
        for text in texts
        {
            // 带空格的查询（account atlas）也要命中，空格不算数。
            let squashed = text.lowercased().replacingOccurrences(of: " ", with: "")
            if squashed.contains(normalized)
            {
                return true
            }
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

        // 图标多在 jsDelivr/GitHub，单线路常加载不出显示未知占位：
        // 原址失败自动换镜像（jsDelivr <-> raw.githubusercontent）重试。
        Task { [weak self] in
            var image: UIImage?
            for candidate in Self.candidateURLs(for: url)
            {
                var request = URLRequest(url: candidate, timeoutInterval: 10)
                request.cachePolicy = .returnCacheDataElseLoad
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                   let loaded = UIImage(data: data)
                {
                    image = loaded
                    break
                }
            }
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
        }
    }
    static func candidateURLs(for url: URL) -> [URL]
    {
        var urls = [url]
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "cdn.jsdelivr.net", parts.count >= 4, parts[0] == "gh"
        {
            // /gh/user/repo@ref/path -> raw.githubusercontent.com/user/repo/ref/path
            let repoRef = parts[2].split(separator: "@", maxSplits: 1).map(String.init)
            if repoRef.count == 2
            {
                let rest = parts.dropFirst(3).joined(separator: "/")
                if let mirror = URL(string: "https://raw.githubusercontent.com/\(parts[1])/\(repoRef[0])/\(repoRef[1])/\(rest)")
                {
                    urls.append(mirror)
                }
            }
        }
        else if url.host == "raw.githubusercontent.com", parts.count >= 4
        {
            let rest = parts.dropFirst(3).joined(separator: "/")
            if let mirror = URL(string: "https://cdn.jsdelivr.net/gh/\(parts[0])/\(parts[1])@\(parts[2])/\(rest)")
            {
                urls.append(mirror)
            }
        }
        else if url.host == "github.com", parts.count >= 5, (parts[2] == "raw" || parts[2] == "blob")
        {
            let rest = parts.dropFirst(4).joined(separator: "/")
            if let mirror = URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(parts[1])/\(parts[3])/\(rest)")
            {
                urls.append(mirror)
            }
            if let mirror = URL(string: "https://cdn.jsdelivr.net/gh/\(parts[0])/\(parts[1])@\(parts[3])/\(rest)")
            {
                urls.append(mirror)
            }
        }
        return urls
    }
}

/// 给图标视图挂远程图：先占位，回来后核对 URL 还对得上才换图，
/// 避免列表复用时串图。`token` 由调用方存当前 URL。
func xixSetRemoteIcon(_ imageView: UIImageView, url: URL?, placeholderSymbol: String,
                      placeholderImage: UIImage? = nil, fallbackName: String? = nil)
{
    imageView.layer.setValue(url, forKey: "xixIconURL")
    // 图标加载不出时显示应用首字，不再一片未知占位。
    let letterImage = fallbackName.flatMap { name -> UIImage? in
        guard let first = name.trimmingCharacters(in: .whitespaces).first else { return nil }
        let size = CGSize(width: 112, height: 112)
        return UIGraphicsImageRenderer(size: size).image { _ in
            XixSourceUI.blue.withAlphaComponent(0.15).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let text = String(first).uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 52, weight: .bold),
                .foregroundColor: XixSourceUI.blue,
            ]
            let textSize = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                                  y: (size.height - textSize.height) / 2), withAttributes: attrs)
        }
    }
    imageView.image = placeholderImage ?? letterImage ?? UIImage(systemName: placeholderSymbol)
    imageView.tintColor = XixSourceUI.blue
    imageView.contentMode = (placeholderImage == nil && letterImage == nil) ? .scaleAspectFit : .scaleAspectFill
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


/// 圆形下载进度环（源列表与下载中心共用）：点按暂停/继续。
final class XixProgressRingView: UIView
{
    var onTap: (() -> Void)?
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let centerIcon = UIImageView()

    override init(frame: CGRect)
    {
        super.init(frame: frame)
        for layer in [trackLayer, progressLayer]
        {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineWidth = 3
            layer.lineCap = .round
            self.layer.addSublayer(layer)
        }
        trackLayer.strokeColor = ShellTheme.separator.cgColor
        progressLayer.strokeColor = XixSourceUI.blue.cgColor
        centerIcon.tintColor = XixSourceUI.blue
        centerIcon.contentMode = .scaleAspectFit
        centerIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(centerIcon)
        NSLayoutConstraint.activate([
            centerIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            centerIcon.widthAnchor.constraint(equalToConstant: 12),
            centerIcon.heightAnchor.constraint(equalToConstant: 12),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isUserInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { onTap?() }

    func setProgress(_ fraction: Double, paused: Bool)
    {
        progressLayer.strokeEnd = CGFloat(min(max(fraction, 0), 1))
        centerIcon.image = UIImage(systemName: paused ? "play.fill" : "pause.fill")
        accessibilityLabel = paused ? "继续下载" : "暂停下载"
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY),
                                radius: min(rect.width, rect.height) / 2,
                                startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true)
        trackLayer.path = path.cgPath
        progressLayer.path = path.cgPath
        trackLayer.frame = bounds
        progressLayer.frame = bounds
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
    // 下载完成保存的 IPA（Documents/XixDownloads），点「导入」进待安装。
    var version: String?
    var sizeBytes: Int64?
    var fileName: String?
    var imported: Bool?
    var downloadURLString: String?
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
        // 旧版已导入的记录也自动清掉（连同下载文件），不再留在下载中心。
        let imported = decoded.filter { $0.imported == true }
        if !imported.isEmpty
        {
            for record in imported
            {
                if let fileName = record.fileName
                {
                    try? FileManager.default.removeItem(
                        at: downloadsDirectory.appendingPathComponent(fileName))
                }
            }
            let kept = decoded.filter { $0.imported != true }
            if let encoded = try? JSONEncoder().encode(kept)
            {
                UserDefaults.standard.set(encoded, forKey: defaultsKey)
            }
            return kept.sorted { $0.date > $1.date }
        }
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
    static func start(name: String, bundleIdentifier: String, iconURL: URL?, version: String? = nil, sizeBytes: Int64? = nil) -> String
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
            all[index].version = version ?? all[index].version
            all[index].sizeBytes = sizeBytes ?? all[index].sizeBytes
            let id = all[index].id
            save(all)
            return id
        }
        let record = XixDownloadRecord(
            id: UUID().uuidString, name: name, bundleIdentifier: bundleIdentifier,
            iconURLString: iconURL?.absoluteString, date: Date(),
            state: .downloading, message: nil, version: version, sizeBytes: sizeBytes)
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

    /// 移除下载记录：删记录 + 已下载文件 + 隐藏反推记录。
    static func deleteRecord(bundleIdentifier: String)
    {
        var hidden = hiddenBundleIDs
        hidden.insert(bundleIdentifier)
        hiddenBundleIDs = hidden
        for record in records() where record.bundleIdentifier == bundleIdentifier
        {
            if let fileName = record.fileName
            {
                try? FileManager.default.removeItem(at: downloadsDirectory.appendingPathComponent(fileName))
            }
        }
        save(records().filter { $0.bundleIdentifier != bundleIdentifier })
    }

    static var downloadsDirectory: URL
    {
        let dir = FileManager.default.documentsDirectory
            .appendingPathComponent("XixDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func record(bundleIdentifier: String) -> XixDownloadRecord?
    {
        records().first { $0.bundleIdentifier == bundleIdentifier }
    }

    /// 已下载完成且文件还在的记录（源列表显示「导入」）。
    static func downloadedRecord(bundleIdentifier: String) -> XixDownloadRecord?
    {
        guard let record = record(bundleIdentifier: bundleIdentifier),
              record.state == .finished, let fileName = record.fileName,
              FileManager.default.fileExists(
                atPath: downloadsDirectory.appendingPathComponent(fileName).path)
        else { return nil }
        return record
    }

    static func markDownloaded(id: String, fileName: String, sizeBytes: Int64, version: String?)
    {
        var all = records()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].state = .finished
        all[index].date = Date()
        all[index].fileName = fileName
        all[index].sizeBytes = sizeBytes
        all[index].version = version
        all[index].imported = false
        all[index].message = nil
        save(all)
    }

    static func setDownloadURL(id: String, url: URL)
    {
        var all = records()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].downloadURLString = url.absoluteString
        save(all)
    }

    /// 把已下载 IPA 导入待安装列表；导入成功后自动删掉下载记录
    /// 和下载文件（待安装那边已复制一份，不受影响）。
    @MainActor
    static func importDownloaded(bundleIdentifier: String) async throws
    {
        guard let record = downloadedRecord(bundleIdentifier: bundleIdentifier),
              let fileName = record.fileName else { throw PendingIPAError.invalidIPA }
        _ = try await PendingIPAStore.shared.add(
            from: downloadsDirectory.appendingPathComponent(fileName))
        deleteRecord(bundleIdentifier: bundleIdentifier)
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
            if XixAixSourceStore.isExpired, let expiresAt = stored.expiresAt,
               let text = XixSourceUI.minuteText(expiresAt)
            {
                statusLabel.text = "已过期（\(text)），输入新卡密续费。"
            }
            else if let expiresAt = stored.expiresAt, let text = XixSourceUI.minuteText(expiresAt)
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
    struct Item
    {
        var name: String
        var version: String?
        var bundleIdentifier: String
        var iconURL: URL?
        var localIcon: UIImage?
        var detail: String
        var kind: Kind
        enum Kind { case downloading(Double, Bool), paused, downloaded(Bool), failed }
    }

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let selectButton = UIButton(type: .system)
    private let bottomBar = UIView()
    private let removeSelectedButton = UIButton(type: .system)
    private let clearFinishedButton = UIButton(type: .system)
    private let importSelectedButton = UIButton(type: .system)
    private var timer: Timer?
    private var bottomBarHeight: NSLayoutConstraint?
    private var isSelecting = false
    private var selectedIDs = Set<String>()
    private var sectionsData: [(title: String, items: [Item])] = []

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)), for: .normal)
        closeButton.tintColor = ShellTheme.primaryText
        closeButton.backgroundColor = ShellTheme.card
        closeButton.layer.cornerRadius = 16
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.text = "下载中心"
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = ShellTheme.primaryText
        titleLabel.textAlignment = .center

        selectButton.setTitle("选择", for: .normal)
        selectButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        selectButton.setTitleColor(XixSourceUI.blue, for: .normal)
        selectButton.backgroundColor = ShellTheme.card
        selectButton.layer.cornerRadius = 16
        selectButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)

        for subview in [closeButton, titleLabel, selectButton]
        {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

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

        bottomBar.backgroundColor = ShellTheme.card
        bottomBar.isHidden = true
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)
        removeSelectedButton.setTitle("移除所选", for: .normal)
        removeSelectedButton.setTitleColor(.systemRed, for: .normal)
        removeSelectedButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        removeSelectedButton.addTarget(self, action: #selector(removeSelectedTapped), for: .touchUpInside)
        importSelectedButton.setTitle("导入所选", for: .normal)
        importSelectedButton.setTitleColor(XixSourceUI.blue, for: .normal)
        importSelectedButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        importSelectedButton.addTarget(self, action: #selector(importSelectedTapped), for: .touchUpInside)
        clearFinishedButton.setTitle("清除已完成", for: .normal)
        clearFinishedButton.setTitleColor(ShellTheme.secondaryText, for: .normal)
        clearFinishedButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        clearFinishedButton.addTarget(self, action: #selector(clearFinishedTapped), for: .touchUpInside)
        for button in [removeSelectedButton, clearFinishedButton, importSelectedButton]
        {
            button.translatesAutoresizingMaskIntoConstraints = false
            bottomBar.addSubview(button)
        }

        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            closeButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            selectButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            selectButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            tableView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 14),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            removeSelectedButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 28),
            removeSelectedButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 12),
            clearFinishedButton.centerXAnchor.constraint(equalTo: bottomBar.centerXAnchor),
            clearFinishedButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 12),
            importSelectedButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -28),
            importSelectedButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 12),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])

        bottomBarHeight = bottomBar.heightAnchor.constraint(equalToConstant: 0)
        bottomBarHeight?.isActive = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(progressDidChange),
            name: XixDownloadRecordStore.didChangeNotification, object: nil)
        reload()
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            // 没在下载就别每半秒重刷整表（长按菜单/滚动都会被打断）。
            guard XixDownloadRecordStore.records().contains(where: { $0.state == .downloading })
            else { return }
            self?.reload()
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

    @objc private func selectTapped()
    {
        XixSourceUI.haptic()
        isSelecting.toggle()
        selectedIDs.removeAll()
        selectButton.setTitle(isSelecting ? "完成" : "选择", for: .normal)
        bottomBar.isHidden = !isSelecting
        bottomBarHeight?.constant = isSelecting ? 72 : 0
        reload()
    }

    @objc private func progressDidChange()
    {
        DispatchQueue.main.async { [weak self] in self?.reload() }
    }

    @objc private func clearFinishedTapped()
    {
        XixSourceUI.haptic(.medium)
        XixDownloadRecordStore.clearFinished()
        selectedIDs.removeAll()
        reload()
    }

    @objc private func removeSelectedTapped()
    {
        XixSourceUI.haptic(.medium)
        for bundleID in selectedIDs
        {
            XixFastDownloader.shared.cancel(bundleID: bundleID)
            XixDownloadRecordStore.deleteRecord(bundleIdentifier: bundleID)
        }
        selectedIDs.removeAll()
        reload()
    }

    @objc private func importSelectedTapped()
    {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty else { return }
        Task { @MainActor in
            var succeeded = 0
            var failedNames: [String] = []
            for bundleID in ids
            {
                do
                {
                    try await XixDownloadRecordStore.importDownloaded(bundleIdentifier: bundleID)
                    succeeded += 1
                }
                catch
                {
                    failedNames.append(
                        XixDownloadRecordStore.record(bundleIdentifier: bundleID)?.name ?? bundleID)
                }
            }
            if failedNames.isEmpty
            {
                XixSourceUI.successHaptic()
            }
            else
            {
                XixSourceUI.errorHaptic()
                let alert = UIAlertController(
                    title: "导入完成",
                    message: "成功 \(succeeded) 个，失败 \(failedNames.count) 个：\(failedNames.joined(separator: "、"))",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .default))
                self.present(alert, animated: true)
            }
            self.selectedIDs.removeAll()
            self.reload()
        }
    }

    private func reload()
    {
        var downloading: [Item] = []
        var paused: [Item] = []
        var downloaded: [Item] = []
        var failed: [Item] = []
        for record in XixDownloadRecordStore.records()
        {
            let iconURL = record.iconURLString.flatMap { URL(string: $0) }
            switch record.state
            {
            case .downloading:
                let bytes = XixFastDownloader.bytes(bundleID: record.bundleIdentifier)
                let total = bytes.total > 0 ? bytes.total : (record.sizeBytes ?? 0)
                let fraction = total > 0 ? min(1, Double(bytes.written) / Double(total)) : 0
                let isPaused = XixFastDownloader.isPaused(bundleID: record.bundleIdentifier)
                var detail: String
                if total > 0
                {
                    detail = (isPaused ? "已暂停 · " : "")
                        + "\(XixSourceUI.sizeText(max(bytes.written, 0)) ?? "0 KB") / \(XixSourceUI.sizeText(total) ?? "")"
                    if !isPaused, let speed = XixFastDownloader.speedText(bundleID: record.bundleIdentifier)
                    {
                        detail += " · \(speed)"
                    }
                }
                else
                {
                    detail = isPaused ? "已暂停" : "正在下载…"
                }
                let item = Item(name: record.name, version: record.version,
                                bundleIdentifier: record.bundleIdentifier, iconURL: iconURL,
                                localIcon: nil, detail: detail,
                                kind: isPaused ? .paused : .downloading(fraction, false))
                if isPaused { paused.append(item) } else { downloading.append(item) }
            case .finished:
                guard XixDownloadRecordStore.downloadedRecord(
                    bundleIdentifier: record.bundleIdentifier) != nil else
                {
                    // 文件没了别整行消失装没事：明说丢失，移除后可重新获取。
                    failed.append(Item(
                        name: record.name, version: record.version,
                        bundleIdentifier: record.bundleIdentifier, iconURL: iconURL,
                        localIcon: nil, detail: "下载文件已丢失，移除后回源页重新获取",
                        kind: .failed))
                    continue
                }
                let size = XixSourceUI.sizeText(record.sizeBytes) ?? ""
                downloaded.append(Item(
                    name: record.name, version: record.version,
                    bundleIdentifier: record.bundleIdentifier, iconURL: iconURL,
                    localIcon: nil,
                    detail: (record.imported == true ? "已导入 · " : "") + size,
                    kind: .downloaded(record.imported == true)))
            case .failed:
                if XixDownloadRecordStore.hiddenBundleIDs.contains(record.bundleIdentifier) { continue }
                failed.append(Item(name: record.name, version: record.version,
                                   bundleIdentifier: record.bundleIdentifier, iconURL: iconURL,
                                   localIcon: nil, detail: record.message ?? "下载失败",
                                   kind: .failed))
            }
        }
        sectionsData = []
        if !downloading.isEmpty { sectionsData.append((title: "正在下载", items: downloading)) }
        if !paused.isEmpty { sectionsData.append((title: "已暂停", items: paused)) }
        if !downloaded.isEmpty { sectionsData.append((title: "已下载", items: downloaded)) }
        if !failed.isEmpty { sectionsData.append((title: "下载失败", items: failed)) }
        emptyLabel.isHidden = !sectionsData.isEmpty
        tableView.reloadData()
    }

    func numberOfSections(in tableView: UITableView) -> Int { sectionsData.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        sectionsData[section].items.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        let label = UILabel()
        label.text = sectionsData[section].title
        label.font = .systemFont(ofSize: 12)
        label.textColor = ShellTheme.secondaryText
        let container = UIView()
        container.backgroundColor = ShellTheme.background
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 34 }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "XixDownloadCell", for: indexPath) as! XixDownloadCell
        let item = sectionsData[indexPath.section].items[indexPath.row]
        cell.configure(item: item, selecting: isSelecting,
                       selected: selectedIDs.contains(item.bundleIdentifier))
        cell.onAction = { [weak self] in self?.actionTapped(item) }
        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { 72 }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        guard isSelecting else { return }
        let item = sectionsData[indexPath.section].items[indexPath.row]
        XixSourceUI.haptic()
        if selectedIDs.contains(item.bundleIdentifier)
        {
            selectedIDs.remove(item.bundleIdentifier)
        }
        else
        {
            selectedIDs.insert(item.bundleIdentifier)
        }
        tableView.reloadData()
    }

    /// 长按菜单（照参考流程）：导入到空间 / 移除下载记录。无左滑删除。
    func tableView(_ tableView: UITableView,
                   contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration?
    {
        let item = sectionsData[indexPath.section].items[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIMenuElement] = []
            if case .downloaded = item.kind
            {
                actions.append(UIAction(title: "导入到空间",
                                        image: UIImage(systemName: "cube")) { _ in
                    XixSourceUI.haptic()
                    let alert = UIAlertController(
                        title: "导入到空间", message: "空间容器下一版开放，先导入待安装签名。",
                        preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "好", style: .default))
                    self?.present(alert, animated: true)
                })
            }
            actions.append(UIAction(title: "移除下载记录",
                                    image: UIImage(systemName: "trash"),
                                    attributes: .destructive) { _ in
                XixSourceUI.haptic(.medium)
                XixFastDownloader.shared.cancel(bundleID: item.bundleIdentifier)
                XixDownloadRecordStore.deleteRecord(bundleIdentifier: item.bundleIdentifier)
                self?.reload()
            })
            return UIMenu(children: actions)
        }
    }

    /// 任务已不在（杀后台/重启）时用记录里的地址重新续下，
    /// 分片还在盘上，下载器会接着下不归零。
    private func restartDownload(_ item: Item)
    {
        guard let record = XixDownloadRecordStore.record(bundleIdentifier: item.bundleIdentifier),
              let urlString = record.downloadURLString,
              let url = URL(string: urlString)
        else
        {
            let alert = UIAlertController(
                title: "无法继续",
                message: "这笔下载没有保存地址，回源页对这个应用重新点「获取」即可续下。",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
            return
        }
        UserDefaults.standard.set(false, forKey: "xix.dl.paused.\(item.bundleIdentifier)")
        reload()
        Task { @MainActor in
            do
            {
                let tempURL = try await XixFastDownloader.shared.download(
                    url: url, bundleID: item.bundleIdentifier,
                    progress: Progress(totalUnitCount: 75))
                let fileName = "\(record.id).ipa"
                let destination = XixDownloadRecordStore.downloadsDirectory
                    .appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                    .flatMap { Int64($0) } ?? 0
                XixDownloadRecordStore.markDownloaded(
                    id: record.id, fileName: fileName, sizeBytes: size,
                    version: record.version)
                XixSourceUI.successHaptic()
            }
            catch
            {
                if (error as? URLError)?.code != .cancelled
                {
                    XixDownloadRecordStore.finish(
                        id: record.id, success: false, message: error.localizedDescription)
                }
            }
            self.reload()
        }
    }

    private func actionTapped(_ item: Item)
    {
        XixSourceUI.haptic(.medium)
        switch item.kind
        {
        case .downloading:
            if XixFastDownloader.isActive(bundleID: item.bundleIdentifier)
            {
                XixFastDownloader.shared.pause(bundleID: item.bundleIdentifier)
                reload()
            }
            else
            {
                // 杀后台后任务没了，行还挂着「正在下载」：点它真续下。
                restartDownload(item)
            }
        case .paused:
            if XixFastDownloader.isActive(bundleID: item.bundleIdentifier)
            {
                XixFastDownloader.shared.resume(bundleID: item.bundleIdentifier)
                reload()
            }
            else
            {
                restartDownload(item)
            }
        case .downloaded(let imported):
            guard !imported else { return }
            Task { @MainActor in
                do
                {
                    try await XixDownloadRecordStore.importDownloaded(
                        bundleIdentifier: item.bundleIdentifier)
                    XixSourceUI.successHaptic()
                }
                catch
                {
                    let alert = UIAlertController(title: "导入失败",
                                                  message: error.localizedDescription,
                                                  preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "好", style: .default))
                    present(alert, animated: true)
                }
                reload()
            }
        case .failed:
            XixDownloadRecordStore.deleteRecord(bundleIdentifier: item.bundleIdentifier)
            reload()
        }
    }
}

private final class XixDownloadCell: UITableViewCell
{
    private let cardView = UIView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let ringView = XixProgressRingView()
    private let checkView = UIImageView()
    private var checkWidth: NSLayoutConstraint?
    var onAction: (() -> Void)?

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

        checkView.tintColor = XixSourceUI.blue
        checkView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(checkView)

        iconView.layer.cornerRadius = 12
        iconView.clipsToBounds = true
        iconView.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(iconView)

        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = ShellTheme.primaryText
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = ShellTheme.secondaryText
        let textStack = UIStackView(arrangedSubviews: [nameLabel, detailLabel])
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)

        actionButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        actionButton.setTitleColor(XixSourceUI.blue, for: .normal)
        actionButton.backgroundColor = XixSourceUI.blue.withAlphaComponent(0.12)
        actionButton.layer.cornerRadius = 15
        actionButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .touchUpInside)
        cardView.addSubview(actionButton)

        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.onTap = { [weak self] in self?.onAction?() }
        cardView.addSubview(ringView)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            checkView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            checkView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),

            checkView.heightAnchor.constraint(equalToConstant: 24),
            iconView.leadingAnchor.constraint(equalTo: checkView.trailingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -10),
            actionButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            actionButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            ringView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -18),
            ringView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 30),
            ringView.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func configure(item: XixDownloadCenterViewController.Item,
                               selecting: Bool, selected: Bool)
    {
        nameLabel.text = item.name + (item.version.map { "  v\($0)" } ?? "")
        detailLabel.text = item.detail
        checkView.isHidden = !selecting
        if checkWidth == nil
        {
            checkWidth = checkView.widthAnchor.constraint(equalToConstant: 0)
            checkWidth?.isActive = true
        }
        checkWidth?.constant = selecting ? 24 : 0
        checkView.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        if let localIcon = item.localIcon
        {
            iconView.layer.setValue(nil, forKey: "xixIconURL")
            iconView.image = localIcon
            iconView.contentMode = .scaleAspectFill
        }
        else
        {
            xixSetRemoteIcon(iconView, url: item.iconURL, placeholderSymbol: "app.fill")
        }
        switch item.kind
        {
        case .downloading(let fraction, let paused):
            actionButton.isHidden = true
            ringView.isHidden = false
            ringView.setProgress(fraction, paused: paused)
            detailLabel.textColor = ShellTheme.secondaryText
        case .paused:
            ringView.isHidden = true
            actionButton.isHidden = false
            actionButton.setTitle("继续", for: .normal)
            actionButton.isEnabled = true
            detailLabel.textColor = ShellTheme.secondaryText
        case .downloaded(let imported):
            ringView.isHidden = true
            actionButton.isHidden = false
            actionButton.setTitle(imported ? "已导入" : "导入", for: .normal)
            actionButton.isEnabled = !imported
            detailLabel.textColor = ShellTheme.secondaryText
        case .failed:
            ringView.isHidden = true
            actionButton.isHidden = false
            actionButton.setTitle("移除", for: .normal)
            actionButton.isEnabled = true
            detailLabel.textColor = .systemRed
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
