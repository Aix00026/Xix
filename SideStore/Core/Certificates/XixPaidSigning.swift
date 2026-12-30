//
//  XixPaidSigning.swift
//  Xix 一期新增：付费证书签名身份（用户自备 p12 + .mobileprovision）
//
//  目标位置：SideStore/Core/Certificates/XixPaidSigning.swift
//  （AltStore / SideStore / Shared 为同一 SideStore target 的文件系统同步组，
//    放入该目录即自动纳入工程，无需改 project.pbxproj；例外集未逐项核实。）
//
//  串联方式（全部基于底座已有真实接口，未编造）：
//    - 导入 p12：CertificatesView（我的 → Signing Certificate）→
//      CertificatesViewModel 用 ALTCertificate(p12Data:password:) 解析，
//      CertificateManager.shared.saveCertificate / setActiveCertificate 存钥匙串。
//    - 导入描述文件：ProfileManagementView →
//      ProfileManager.shared.importProfile(data:) 落盘，
//      analyzeCertificates / getMatchingCertificate 做证书配对分析。
//    - 就绪判定：ProfileManager.shared.isProfileReadyToSign(profile)
//      （有匹配私钥证书且描述文件未过期）。
//    - 签名管线：PipelineRunner 注入 context.overrideProvisioningProfile /
//      overrideSigningCertificate 后，FetchProvisioningProfilesOperation 走
//      override 分支（不取登录团队）；其余原先调用
//      AuthManager.shared.getAuthenticatedTeam() 的 Operation 改走
//      context.xixSigningTeam()，付费模式用描述文件的团队，
//      从而无 Apple ID 登录也能走完签名闭环（待真机验证）。
//
//  红线：不卖/不共享证书，用户自备；本文件不保存密码/私钥，
//  只在 UserDefaults 存所选描述文件的 UUID 与模式开关。
//  状态：未编译、未真机验证。
//

import Foundation
import SideSign
#if canImport(UIKit)
import UIKit
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

enum XixPaidSigning
{
    private static let modeKey = "xix.signingModePaid"
    private static let profileUUIDKey = "xix.paidProfileUUID"

    /// 当前是否选了付费证书签名（false = Apple ID 签名，底座原流程）。
    static var isPaidModeSelected: Bool
    {
        get { UserDefaults.standard.bool(forKey: modeKey) }
        set { UserDefaults.standard.set(newValue, forKey: modeKey) }
    }

    static var selectedProfileUUID: UUID?
    {
        get {
            guard let string = UserDefaults.standard.string(forKey: profileUUIDKey) else { return nil }
            return UUID(uuidString: string)
        }
        set {
            UserDefaults.standard.set(newValue?.uuidString, forKey: profileUUIDKey)
        }
    }

    /// 选择 Apple ID 签名（清除付费选择）。
    static func selectAppleID()
    {
        isPaidModeSelected = false
        selectedProfileUUID = nil
    }

    /// 选择某个已导入的付费描述文件签名。
    static func selectPaidProfile(_ profile: ALTProvisioningProfile)
    {
        isPaidModeSelected = true
        selectedProfileUUID = profile.uuid
    }

    /// 全部已导入描述文件（ProfileManager 落盘目录）。
    static func allProfiles() -> [ALTProvisioningProfile]
    {
        ProfileManager.shared.getAllLocalProfiles()
    }

    /// 用户自己导入的配对证书：只认导入列表里的 p12。
    /// 内置/嵌入证书（Xix 自身签名嵌入的 p12、活动证书）一律不算，
    /// 没有内置付费证书，必须用户自己导入 p12 + 描述文件。
    static func userImportedCertificate(for profile: ALTProvisioningProfile) -> ALTCertificate?
    {
        func clean(_ serial: String) -> String
        {
            var value = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if value.hasPrefix("0X") { value.removeFirst(2) }
            while value.hasPrefix("0") && value.count > 1 { value.removeFirst() }
            return value
        }
        let imported = CertificateManager.shared.getAllLocalCertificates()
        for profileCert in profile.certificates
        {
            if let cert = imported.first(where: { clean($0.serialNumber) == clean(profileCert.serialNumber) })
            {
                return cert
            }
        }
        return nil
    }

    /// 付费描述文件是否可用：未过期 + 有用户自己导入的配对 p12。
    static func isReady(_ profile: ALTProvisioningProfile) -> Bool
    {
        profile.expirationDate > Date() && userImportedCertificate(for: profile) != nil
    }

    /// 可直接签名的描述文件：有用户自己导入的匹配私钥证书且未过期。
    static func readyProfiles() -> [ALTProvisioningProfile]
    {
        allProfiles().filter { isReady($0) }
    }

    /// 当前选定且仍就绪的付费描述文件；未选/已删/过期/丢私钥时返回 nil，
    /// 调用方应回退 Apple ID 流程或提示用户重新导入，不要假装能签。
    ///
    /// 证书包里常常有多张描述文件（通配一张 + 固定一张），导入时全部
    /// 落盘。签名必须优先用通配那张：通配能给每个应用派生唯一包名、
    /// 多个共存不顶包、扩展保留；固定 ID 只能留一个应用还要剥扩展。
    /// 以前只认用户点选的那张 UUID，选到固定那张就顶包/剥扩展，
    /// 而别的签名软件自动挑通配那张，所以随便装不顶包。
    /// 这里：选中的是通配就用选中的；选中的是固定但另有就绪的通配
    /// （优先同团队、其次前缀更具体的、再比到期晚的）就改用通配；
    /// 只有固定一张才用固定（剥扩展逻辑在 profileCanSignExtensions）。
    static func selectedReadyProfile() -> ALTProvisioningProfile?
    {
        guard isPaidModeSelected, let uuid = selectedProfileUUID,
              let profile = ProfileManager.shared.getProfile(uuid: uuid),
              isReady(profile)
        else { return nil }
        if isWildcardProfile(profile) { return profile }
        let wildcards = readyProfiles().filter { isWildcardProfile($0) }
        guard !wildcards.isEmpty else { return profile }
        let ranked = wildcards.sorted { lhs, rhs in
            let lhsSameTeam = lhs.teamIdentifier == profile.teamIdentifier
            let rhsSameTeam = rhs.teamIdentifier == profile.teamIdentifier
            if lhsSameTeam != rhsSameTeam { return lhsSameTeam }
            if lhs.bundleIdentifier.count != rhs.bundleIdentifier.count {
                return lhs.bundleIdentifier.count > rhs.bundleIdentifier.count
            }
            return lhs.expirationDate > rhs.expirationDate
        }
        return ranked.first ?? profile
    }

    /// 界面标注：这张是通配还是固定，别让用户靠猜。
    /// 显示的 bundleIdentifier 是解析原样（通配带 .*），不截断。
    static func profileKindText(_ profile: ALTProvisioningProfile) -> String
    {
        isWildcardProfile(profile) ? "通配" : "固定"
    }

    /// 描述文件 Bundle ID 是否覆盖目标应用（支持末尾通配，如 com.example.* 或 *）。
    static func profile(_ profile: ALTProvisioningProfile, matches bundleIdentifier: String) -> Bool
    {
        let pattern = profile.bundleIdentifier
        if pattern == "*" { return true }
        if pattern.hasSuffix("*") {
            // com.example.* 与 com.example* 两种通配写法都认。
            let prefix = String(pattern.dropLast())
            return bundleIdentifier.hasPrefix(prefix)
        }
        return pattern == bundleIdentifier
    }

    /// 当前选定、就绪、且覆盖目标 Bundle ID 的付费描述文件。
    /// 不覆盖时返回 nil，避免拿错描述文件签别的应用。
    static func selectedReadyProfile(matching bundleIdentifier: String) -> ALTProvisioningProfile?
    {
        guard let profile = selectedReadyProfile(),
              self.profile(profile, matches: bundleIdentifier)
        else { return nil }
        return profile
    }

    static func isWildcardProfile(_ profile: ALTProvisioningProfile) -> Bool
    {
        profile.bundleIdentifier.hasSuffix("*")
    }

    /// 描述文件能否签应用扩展。
    /// 通配（如 com.example.* / *）：扩展派生到通配前缀下即可签，保留扩展。
    /// 固定 ID（如 app.example.lightning167，无通配）：只精确覆盖主包名本身；
    /// 扩展包名必须以主包名为前缀且不等于主包名（如 固定ID.扩展后缀），
    /// 永远落在固定 ID 之外，任何派生都签不了，签名器必报
    /// Could not find matching provisioning profile。真方案是自动剥掉
    /// 扩展（小组件/灵动岛/分享等）和 Watch 伴侣，只签主应用，
    /// 这样任意 IPA 都能装；桌面同一时间只能留一个付费应用，
    /// 签下一个会顶掉上一个（PipelineRunner 已有顶掉警告弹窗）。
    static func profileCanSignExtensions(_ profile: ALTProvisioningProfile) -> Bool
    {
        isWildcardProfile(profile)
    }

    /// 付费签名实际使用的 Bundle ID。
    /// 通配描述文件给每个应用派生唯一 ID，多个应用可共存；
    /// 固定 ID 描述文件物理上只能对应桌面上一个应用。
    static func targetBundleIdentifier(profile: ALTProvisioningProfile,
                                       originalBundleIdentifier: String,
                                       preferredBundleIdentifier: String?) -> String
    {
        let pattern = profile.bundleIdentifier
        guard isWildcardProfile(profile) else { return pattern }
        if let preferredBundleIdentifier,
           self.profile(profile, matches: preferredBundleIdentifier)
        {
            return preferredBundleIdentifier
        }
        if self.profile(profile, matches: originalBundleIdentifier)
        {
            return originalBundleIdentifier
        }
        // com.example.* 这类通配只覆盖前缀下：把原包名完整拼到前缀后，
        // 不同原应用得到不同 ID，同一应用每次派生结果稳定。
        var prefix = String(pattern.dropLast()) // com.example. / com.example
        if !prefix.isEmpty && !prefix.hasSuffix(".") { prefix += "." }
        let sanitized = originalBundleIdentifier.lowercased().map { character -> Character in
            character.isLetter || character.isNumber || character == "." || character == "-" ? character : "-"
        }
        return prefix + String(sanitized)
    }

    /// 扩展包名派生：必须落在派生后的主包名之下，
    /// 从而落在通配描述文件前缀内。原扩展 ID 是
    /// 「原主包名.后缀」时换成「派生主包名.后缀」；
    /// 不以原主包名开头的扩展（个别应用乱写）也拼到
    /// 派生主包名之下，绝不保留通配外的原扩展 ID，
    /// 否则签名器报找不到匹配的描述文件。
    static func extensionBundleIdentifier(originalExtensionBundleIdentifier: String,
                                          originalAppBundleIdentifiers: [String],
                                          targetAppBundleIdentifier: String) -> String
    {
        let ext = originalExtensionBundleIdentifier
        if ext == targetAppBundleIdentifier || ext.hasPrefix(targetAppBundleIdentifier + ".") {
            return ext
        }
        for original in originalAppBundleIdentifiers where !original.isEmpty {
            if ext == original { return targetAppBundleIdentifier }
            if ext.hasPrefix(original + ".") {
                return targetAppBundleIdentifier + String(ext.dropFirst(original.count))
            }
        }
        let sanitized = ext.lowercased().map { character -> Character in
            character.isLetter || character.isNumber || character == "." || character == "-" ? character : "-"
        }
        return targetAppBundleIdentifier + "." + String(sanitized)
    }

    /// 描述文件对应的签名团队。type 取 .organization：
    /// TeamType.allowedFeatures 对 individual / organization 同为付费集，
    /// 对签名流程等价；真实团队类型描述文件里没有，未核实、待真机确认。
    static func team(for profile: ALTProvisioningProfile) -> ALTTeam
    {
        ALTTeam(identifier: profile.teamIdentifier,
                name: profile.teamName,
                type: .organization)
    }
}

extension InstallAppOperationContext
{
    /// 本次管线是否走付费证书签名（PipelineRunner 注入 xixPaidTeam 后为 true）。
    var isXixPaidSigning: Bool { xixPaidTeam != nil }

    /// 签名团队：付费模式用描述文件团队（无 Apple ID 登录闭环的关键），
    /// 否则沿用底座登录团队（未登录时抛 OperationError.notAuthenticated）。
    func xixSigningTeam() async throws -> ALTTeam
    {
        if let xixPaidTeam { return xixPaidTeam }
        return try await AuthManager.shared.getAuthenticatedTeam()
    }
}


/// 付费 OTA 打开系统安装确认后，系统没有把用户点「安装」还是「取消」
/// 回报给 Xix。记录切换先挂起，由自动检测确认桌面真装好后才激活，
/// 不再弹「桌面装好了吗」让用户选；取消/失败时检测不到，保留旧记录。
struct XixPendingPaidInstall: Codable
{
    let originalBundleIdentifier: String
    let resignedBundleIdentifier: String
    let appName: String
    let createdAt: Date
    /// 打开系统安装确认前，该 resigned ID 是否已在桌面（固定 ID 冲突时为旧应用）。
    /// 旧版本挂起记录没有此字段，为 nil。
    var baselineInstalled: Bool? = nil
    /// 安装前桌面上占着该 ID 的应用名（固定 ID 冲突时区分新旧应用）。
    var baselineOccupantName: String? = nil
}

/// 桌面安装状态真检测（不靠猜、不问用户）：
/// 1. LSApplicationWorkspace.applicationIsInstalled（系统按包名查）；
/// 2. 重签时注入的唯一导出 UTI 是否已被系统声明（底座删已卸载应用同款判定）；
/// 3. 重签时注入的唯一 URL scheme（sidestore-<resignedID>）canOpenURL。
/// 任一为真即桌面真有该包名应用。固定 ID 冲突时包名相同，
/// 再用 LSApplicationProxy 的桌面显示名区分占位的是新应用还是旧应用。
enum XixInstallDetector
{
    struct Snapshot
    {
        let isInstalled: Bool
        let occupantName: String?
    }

    static func snapshot(resignedBundleIdentifier: String) -> Snapshot
    {
        Snapshot(isInstalled: isInstalled(resignedBundleIdentifier: resignedBundleIdentifier),
                 occupantName: occupantName(resignedBundleIdentifier: resignedBundleIdentifier))
    }

    static func isInstalled(resignedBundleIdentifier: String) -> Bool
    {
        if workspaceIsInstalled(resignedBundleIdentifier) { return true }
        #if canImport(UniformTypeIdentifiers)
        if UTType(InstalledApp.installedAppUTI(forBundleIdentifier: resignedBundleIdentifier))?.isDeclared == true {
            return true
        }
        #endif
        #if canImport(UIKit)
        if let url = URL(string: "sidestore-" + resignedBundleIdentifier + "://"),
           UIApplication.shared.canOpenURL(url) {
            return true
        }
        #endif
        return false
    }

    /// 待确认安装是否已被检测为真装好。
    static func isDetectedInstalled(_ pending: XixPendingPaidInstall) -> Bool
    {
        let now = snapshot(resignedBundleIdentifier: pending.resignedBundleIdentifier)
        guard now.isInstalled else { return false }
        if pending.baselineInstalled == false {
            // 安装前桌面没有这个包名，现在有了，就是这次装上的。
            return true
        }
        if let occupant = now.occupantName, !occupant.isEmpty {
            // 固定 ID：桌面占位应用名已变成新应用，才算装好；
            // 还是旧应用名说明用户取消了或还没装完，继续等。
            return occupant == pending.appName
        }
        // 拿不到占位名：旧版本挂起记录（无基线）且包名已在桌面，
        // 按已装好处理，避免记录永远挂起不显示。
        return pending.baselineInstalled == nil
    }

    private static func workspaceIsInstalled(_ bundleIdentifier: String) -> Bool
    {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject,
              workspace.responds(to: NSSelectorFromString("applicationIsInstalled:"))
        else { return false }
        let result = workspace.perform(NSSelectorFromString("applicationIsInstalled:"),
                                       with: bundleIdentifier)?.takeUnretainedValue()
        return (result as? NSNumber)?.boolValue ?? false
    }

    private static func occupantName(resignedBundleIdentifier: String) -> String?
    {
        guard let proxyClass = NSClassFromString("LSApplicationProxy") as? NSObject.Type,
              proxyClass.responds(to: NSSelectorFromString("applicationProxyForIdentifier:")),
              let proxy = proxyClass.perform(NSSelectorFromString("applicationProxyForIdentifier:"),
                                             with: resignedBundleIdentifier)?.takeUnretainedValue() as? NSObject
        else { return nil }
        for selector in ["localizedName", "itemName", "bundleDisplayName"] {
            if proxy.responds(to: NSSelectorFromString(selector)),
               let name = proxy.perform(NSSelectorFromString(selector))?.takeUnretainedValue() as? String,
               !name.isEmpty {
                return name
            }
        }
        return nil
    }
}

extension XixPaidSigning
{
    private static let pendingInstallsKey = "xix.pendingPaidInstalls"

    static var pendingPaidInstalls: [XixPendingPaidInstall]
    {
        guard let data = UserDefaults.standard.data(forKey: pendingInstallsKey),
              let installs = try? JSONDecoder().decode([XixPendingPaidInstall].self, from: data)
        else { return [] }
        return installs
    }

    static func enqueuePendingPaidInstall(_ install: XixPendingPaidInstall)
    {
        var installs = pendingPaidInstalls.filter {
            $0.originalBundleIdentifier != install.originalBundleIdentifier
        }
        installs.append(install)
        if let data = try? JSONEncoder().encode(installs)
        {
            UserDefaults.standard.set(data, forKey: pendingInstallsKey)
        }
    }

    static func removePendingPaidInstall(originalBundleIdentifier: String)
    {
        let installs = pendingPaidInstalls.filter {
            $0.originalBundleIdentifier != originalBundleIdentifier
        }
        if let data = try? JSONEncoder().encode(installs)
        {
            UserDefaults.standard.set(data, forKey: pendingInstallsKey)
        }
    }
}
