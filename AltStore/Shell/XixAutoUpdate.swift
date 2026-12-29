//
//  XixAutoUpdate.swift
//  Xix 新增需求二：设置「自动更新」开关（打开 Xix 时检查源新版）
//
//  目标位置：AltStore/Shell/XixAutoUpdate.swift
//  （文件系统同步组，放入即纳入工程；例外集未逐项核实。）
//
//  行为定版：
//    - 开关打开：打开/回到前台 Xix 时自动检查已添加源的新版，
//      有新版自动下载，并用该应用原来的签名方式
//      （Apple ID / 付费证书）重签覆盖安装，数据保留。
//    - 开关关闭：只检查并提示有新版，不自动下载安装。
//    - 真后台静默更新做不到：iOS 后台任务由系统调度、不保证执行，
//      且签名安装要走配对隧道（minimuxer 回环）与网络校验，
//      应用被杀/设备锁定/隧道未连时无法可靠完成。底座后台续签
//      同理是「尽量」而非保证。本功能不承诺后台静默，
//      可用快捷指令自动化定时打开 Xix 触发检查（见方案文档）。
//  数据保留前提（缺一不可，骨架中逐项守卫）：
//    新版 IPA 的 Bundle ID 与已安装一致、签名团队与原来一致。
//    任一不一致都跳过自动安装并提示，绝不拿新应用冒充覆盖旧数据。
//  状态：骨架，未编译、未真机验证；源目录/已安装列表/安装管线
//  三处接线点为协议占位，接线时对底座真实接口实现。
//

#if os(iOS)
import Foundation

// MARK: - 设置

enum XixAutoUpdateSettings
{
    private static let enabledKey = "xix.autoUpdate.enabled"
    private static let wifiOnlyKey = "xix.autoUpdate.wifiOnly"
    private static let lastCheckKey = "xix.autoUpdate.lastCheckAt"

    /// 自动更新开关，默认关闭：自动下载重签是重操作，
    /// 必须用户主动打开，不默认替用户装新版。
    static var isEnabled: Bool
    {
        // 自动更新默认关（入口隐藏期间强制关，恢复入口后改回读 UserDefaults）。
        get { false }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// 只在 Wi-Fi 下自动下载，默认打开，避免偷跑流量下大包。
    static var wifiOnly: Bool
    {
        get {
            if UserDefaults.standard.object(forKey: wifiOnlyKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: wifiOnlyKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: wifiOnlyKey) }
    }

    static var lastCheckAt: Date?
    {
        get { UserDefaults.standard.object(forKey: lastCheckKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastCheckKey) }
    }

    /// 打开 Xix 时的检查节流：距上次检查不足该间隔不重复查源。
    static let minimumCheckInterval: TimeInterval = 6 * 60 * 60
}

// MARK: - 安装记录（原签名方式的依据）

/// 每个经 Xix 安装的应用留一条记录，自动更新据此用原签名方式重签。
/// 现状缺口：底座续签始终用当前活跃团队，未见逐应用签名身份记录
/// （01 报告已标注未核实），所以这条记录必须在安装成功时由 Xix 写入，
/// 老应用无记录时自动更新只提示、不自动装，避免换团队签丢数据。
struct XixInstalledAppRecord: Codable
{
    let bundleIdentifier: String
    let appName: String
    let installedVersion: String
    /// 来源源的标识（源地址摘要即可，不要存含 token 的完整专属地址）。
    let sourceIdentifier: String?
    /// 原签名方式：Apple ID 团队标识，或付费描述文件 UUID。
    let signingTeamIdentifier: String?
    let paidProfileUUID: UUID?
    let installedAt: Date
}

enum XixInstalledAppRecordStore
{
    private static let key = "xix.installedAppRecords"

    static func all() -> [String: XixInstalledAppRecord]
    {
        guard let data = UserDefaults.standard.data(forKey: key),
              let records = try? JSONDecoder().decode(
                [String: XixInstalledAppRecord].self, from: data)
        else { return [:] }
        return records
    }

    static func record(for bundleIdentifier: String) -> XixInstalledAppRecord?
    {
        all()[bundleIdentifier]
    }

    /// 安装/更新成功后调用，覆盖旧记录。
    static func save(_ record: XixInstalledAppRecord)
    {
        var records = all()
        records[record.bundleIdentifier] = record
        if let data = try? JSONEncoder().encode(records)
        {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func remove(bundleIdentifier: String)
    {
        var records = all()
        records.removeValue(forKey: bundleIdentifier)
        if let data = try? JSONEncoder().encode(records)
        {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - 接线占位（对底座真实接口实现）

/// 源里某个应用的最新版信息。
struct XixSourceAppUpdate
{
    let bundleIdentifier: String
    let appName: String
    let latestVersion: String
    let downloadURL: URL
    let sourceIdentifier: String
}

/// 已安装应用的当前状态。
struct XixInstalledAppState
{
    let bundleIdentifier: String
    let appName: String
    let installedVersion: String
}

/// 检查更新的数据来源：接线时实现为
/// 「刷新全部已添加源 → 源应用列表与已安装列表按 Bundle ID 对照」，
/// 复用底座源引擎与 InstalledApp，不另造一套源解析。
protocol XixUpdateChecking
{
    func installedApps() async throws -> [XixInstalledAppState]
    func latestVersions() async throws -> [String: XixSourceAppUpdate]
}

/// 下载 + 原签名方式重签 + 覆盖安装的执行者。
/// 接线时实现为底座安装管线（AppManager / PipelineRunner）：
/// 付费证书走 XixPaidSigning 选定描述文件注入，
/// Apple ID 走底座活跃团队；安装前必须校验下载包 Bundle ID。
protocol XixUpdateInstalling
{
    /// 当前是否 Wi-Fi（wifiOnly 开关守卫用）。
    func isOnWiFi() -> Bool
    /// 下载新版并覆盖安装；失败抛错且不得破坏已安装的旧版。
    func downloadResignAndInstall(
        update: XixSourceAppUpdate,
        record: XixInstalledAppRecord) async throws
}

// MARK: - 检查与执行

struct XixPendingUpdate
{
    let installed: XixInstalledAppState
    let update: XixSourceAppUpdate
    /// 无安装记录或签名身份对不上时为 nil，只提示不自动装。
    let record: XixInstalledAppRecord?
    let skipReason: String?
}

enum XixAutoUpdateCoordinator
{
    private static var isRunning = false

    /// 版本比较：按点分段数字比较，忽略非数字后缀；
    /// 源版本格式五花八门时宁可判「无新版」也不误装降级包。
    static func isNewer(_ latest: String, than installed: String) -> Bool
    {
        func parts(_ version: String) -> [Int]
        {
            version.split(separator: ".").map { segment in
                Int(segment.prefix(while: \.isNumber)) ?? 0
            }
        }
        let new = parts(latest)
        let old = parts(installed)
        for index in 0..<max(new.count, old.count)
        {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// 打开/回到前台时调用。force 为快捷指令深链触发时传 true，
    /// 跳过节流但仍受自动更新开关约束（关 = 只提示）。
    /// 返回待更新列表供界面提示；开关打开且可自动装的已在内部串行执行。
    @MainActor
    static func checkOnLaunch(
        checker: XixUpdateChecking,
        installer: XixUpdateInstalling,
        force: Bool = false) async -> [XixPendingUpdate]
    {
        guard !isRunning else { return [] }
        if !force, let last = XixAutoUpdateSettings.lastCheckAt,
           Date().timeIntervalSince(last) < XixAutoUpdateSettings.minimumCheckInterval
        {
            return []
        }
        isRunning = true
        defer { isRunning = false }

        let pending: [XixPendingUpdate]
        do
        {
            pending = try await collectPendingUpdates(checker: checker)
        }
        catch
        {
            // 查源失败静默跳过（下次打开再查），不弹窗打扰，
            // 也不更新 lastCheckAt，避免失败后六小时不再重试。
            return []
        }
        XixAutoUpdateSettings.lastCheckAt = Date()

        guard XixAutoUpdateSettings.isEnabled else
        {
            // 开关关闭：只返回列表供界面提示，不下载不安装。
            return pending
        }
        if XixAutoUpdateSettings.wifiOnly && !installer.isOnWiFi()
        {
            return pending
        }

        // 串行逐个更新：同时重签多个应用会抢配对隧道与签名配额，
        // 且失败时分不清是哪个包的问题。单个失败不中断其余，
        // 失败的应用保留旧版，下次打开再试。
        var remaining: [XixPendingUpdate] = []
        for item in pending
        {
            guard let record = item.record, item.skipReason == nil else
            {
                remaining.append(item)
                continue
            }
            do
            {
                try await installer.downloadResignAndInstall(
                    update: item.update, record: record)
                let updated = XixInstalledAppRecord(
                    bundleIdentifier: record.bundleIdentifier,
                    appName: record.appName,
                    installedVersion: item.update.latestVersion,
                    sourceIdentifier: item.update.sourceIdentifier,
                    signingTeamIdentifier: record.signingTeamIdentifier,
                    paidProfileUUID: record.paidProfileUUID,
                    installedAt: Date())
                XixInstalledAppRecordStore.save(updated)
            }
            catch
            {
                remaining.append(item)
            }
        }
        return remaining
    }

    private static func collectPendingUpdates(
        checker: XixUpdateChecking) async throws -> [XixPendingUpdate]
    {
        let installed = try await checker.installedApps()
        let latest = try await checker.latestVersions()

        return installed.compactMap { app in
            // Xix 本身不自动更新：运行中重签自己风险高，只走手动更新提示。
            guard app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  let update = latest[app.bundleIdentifier],
                  isNewer(update.latestVersion, than: app.installedVersion)
            else { return nil }

            let record = XixInstalledAppRecordStore.record(for: app.bundleIdentifier)
            var skipReason: String?
            if record == nil
            {
                skipReason = "无原签名方式记录，请手动更新一次后即可自动更新。"
            }
            else if record?.paidProfileUUID != nil,
                    XixPaidSigning.selectedReadyProfile(matching: app.bundleIdentifier) == nil
            {
                // 原付费描述文件已过期/被删/不再覆盖该 Bundle ID：
                // 换签名方式会变团队、丢数据，必须停下来让用户处理。
                skipReason = "原付费证书已不可用，请先在「我的 → 付费证书」处理。"
            }

            return XixPendingUpdate(
                installed: app, update: update,
                record: record, skipReason: skipReason)
        }
    }
}
#endif
