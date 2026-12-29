//
//  XixAixSource.swift
//  Xix 内置 Aix 软件源：源卡卡密激活 + 防分享
//  红线：包内不写死专属源地址；卡密经 HTTPS 发验证端点，不落盘明文、
//  不进日志；服务端下发的专属源地址只存钥匙串、不展示、不分享、不导出。
//

#if os(iOS)
import Foundation
import UIKit
import CryptoKit
import Security
import CoreData

enum XixAixSourceConfig
{
    static let activationEndpoint: URL? =
        URL(string: "https://rbenfaykuxukjcojbves.supabase.co/functions/v1/aix-bind?action=verify")
    static let drawEndpoint: URL? =
        URL(string: "https://rbenfaykuxukjcojbves.supabase.co/functions/v1/aix-bind?action=draw")
    static let cardPrefix = "AIXS-"
}

// MARK: - 本机设备 ID（UDID，用户填一次）

enum XixDeviceIDStore
{
    private static let key = "xix.deviceID"

    static var deviceID: String?
    {
        get { UserDefaults.standard.string(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static var displayText: String
    {
        guard let id = deviceID, id.count >= 4 else { return "未填写" }
        return "设备 ID 尾号 \(id.suffix(4))"
    }

    static func normalized(_ raw: String) -> String?
    {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEF-")
        guard (25...40).contains(id.count),
              id.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { return nil }
        return id
    }
}

// MARK: - 接口模型（aix-bind verify 定版字段）

struct XixAixActivationRequest: Encodable
{
    let key: String
    let udid: String
}

struct XixAixActivationResponse: Decodable
{
    let ok: Bool?
    let sourceURL: URL?
    let tokenExpiresAt: Date?

    enum CodingKeys: String, CodingKey
    {
        case ok
        case sourceURL = "source_url"
        case tokenExpiresAt = "token_expires_at"
    }
}

struct XixServerErrorBody: Decodable
{
    let error: String?
    let message: String?
}

enum XixAixSourceError: LocalizedError
{
    case endpointNotConfigured
    case invalidCardFormat
    case missingDeviceID
    case serverRejected(message: String)
    case network
    case keychain(status: OSStatus)
    case sourceAddFailed(message: String)

    var errorDescription: String?
    {
        switch self
        {
        case .endpointNotConfigured:
            return "Aix 源激活尚未开通，请等待后续版本。"
        case .invalidCardFormat:
            return "卡密格式不正确，源卡卡密以 \(XixAixSourceConfig.cardPrefix) 开头。"
        case .missingDeviceID:
            return "先配对设备，再激活。配对在「我的 → 设备」里。"
        case .serverRejected(let message):
            return message
        case .network:
            return "网络请求失败，请检查网络后重试。"
        case .keychain:
            return "保存激活信息失败，请重试。"
        case .sourceAddFailed(let message):
            return "激活成功但添加源失败：\(message)请到源页重试。"
        }
    }
}

// MARK: - 添加源（接底座源引擎）

protocol XixSourceAdding
{
    func addSource(url: URL, name: String) async throws
    static func syncFailureText(_ error: Error) -> String
    func removeSource(url: URL) async throws
}

struct XixSourceAdder: XixSourceAdding
{
    static func syncFailureText(_ error: Error) -> String
    {
        let ns = error as NSError
        var text = "专属源同步失败（\(ns.domain) \(ns.code)）：\(error.localizedDescription)"
        if ns.code == 401 || ns.code == 403
        {
            text += " 激活可能已过期，点右上钥匙重新输入卡密激活后再试。"
        }
        return text
    }

    func addSource(url: URL, name: String) async throws
    {
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let source = try await AppManager.shared.fetchSource(
            sourceURL: url, managedObjectContext: context)
        if try await source.isAdded() { return }
        try await context.performAsync { try context.save() }
        NotificationCenter.default.post(
            name: AppManager.didAddSourceNotification, object: source)
    }

    /// 直接同步专属源到本地数据库，返回同步到的应用数。
    /// #115 下载失败根因：刷新只拉了公开 preview，专属源从没
    /// 真正同步进本地，点获取在本地库里找不到应用。
    func syncExclusiveSource() async throws -> Int
    {
        guard let stored = XixAixSourceStore.load() else
        {
            throw XixAixSourceError.serverRejected(message: "还没激活，先输入源卡卡密激活。")
        }
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let source: Source
        do
        {
            source = try await AppManager.shared.fetchSource(
                sourceURL: stored.sourceURL, managedObjectContext: context)
        }
        catch
        {
            // 网络类错误自动重试一次；仍失败带详细原因（域/码/原文），
            // 不再只提示检查网络。401/403 多半激活过期，提示重新激活。
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain
            {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                do
                {
                    source = try await AppManager.shared.fetchSource(
                        sourceURL: stored.sourceURL, managedObjectContext: context)
                }
                catch
                {
                    throw XixAixSourceError.serverRejected(
                        message: Self.syncFailureText(error))
                }
            }
            else
            {
                throw XixAixSourceError.serverRejected(
                    message: Self.syncFailureText(error))
            }
        }
        let count = try await context.performAsync { () -> Int in
            try context.save()
            return source.apps.count
        }
        NotificationCenter.default.post(
            name: AppManager.didFetchSourceNotification, object: nil)
        return count
    }

    func removeSource(url: URL) async throws
    {
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        try await context.performAsync {
            let sources = try context.fetch(Source.fetchRequest())
            for source in sources where source.sourceURL == url
            {
                context.delete(source)
            }
            try context.save()
        }
        NotificationCenter.default.post(
            name: AppManager.didRemoveSourceNotification, object: nil)
    }
}

// MARK: - 激活状态（钥匙串）

enum XixAixSourceStore
{
    private static let service = "com.aix.xix.aix-source"
    private static let account = "activation"

    struct StoredActivation: Codable
    {
        let sourceURL: URL
        let sourceName: String
        let expiresAt: Date?
        let cardSuffix: String
        let activatedAt: Date
    }

    static var isActivated: Bool { load() != nil }

    /// 激活记录还在但已过期：界面要显示已过期，点获取走续费，
    /// 不能当已激活去同步专属源吃 401。
    static var isExpired: Bool
    {
        guard let expiresAt = load()?.expiresAt else { return false }
        return expiresAt < Date()
    }

    static var isActivatedValid: Bool { isActivated && !isExpired }

    static var displayText: String
    {
        guard let stored = load() else { return "未激活" }
        if isExpired { return "已过期 · \(stored.cardSuffix)" }
        return "已激活 · \(stored.cardSuffix)"
    }

    static func save(sourceURL: URL, sourceName: String,
                     expiresAt: Date?, cardSuffix: String) throws
    {
        let stored = StoredActivation(
            sourceURL: sourceURL, sourceName: sourceName,
            expiresAt: expiresAt, cardSuffix: cardSuffix,
            activatedAt: Date())
        let data = try JSONEncoder().encode(stored)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] =
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw XixAixSourceError.keychain(status: status)
        }
    }

    static func load() -> StoredActivation?
    {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return try? JSONDecoder().decode(StoredActivation.self, from: data)
    }

    static func clear()
    {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 激活流程

enum XixAixSourceActivator
{
    static func normalizedCardCode(_ raw: String) throws -> String
    {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.hasPrefix(XixAixSourceConfig.cardPrefix),
              code.count > XixAixSourceConfig.cardPrefix.count
        else { throw XixAixSourceError.invalidCardFormat }
        return code
    }

    static func activate(cardCode rawCode: String,
                         sourceAdder: XixSourceAdding = XixSourceAdder()) async throws
    {
        guard let endpoint = XixAixSourceConfig.activationEndpoint else
        {
            throw XixAixSourceError.endpointNotConfigured
        }
        let udid: String
        do { udid = try await PairingFileManager.shared.resolveUDID() }
        catch {
            throw XixAixSourceError.serverRejected(
                message: (error as? LocalizedError)?.errorDescription ?? "设备号没读出来，请重试。")
        }
        XixDeviceIDStore.deviceID = udid
        let cardCode = try normalizedCardCode(rawCode)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            XixAixActivationRequest(key: cardCode, udid: udid))

        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw XixAixSourceError.network }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else
        {
            let body = try? decoder.decode(XixServerErrorBody.self, from: data)
            throw XixAixSourceError.serverRejected(
                message: body?.message ?? "激活失败，卡密无效或已绑定其他设备。")
        }

        let activation = try decoder.decode(XixAixActivationResponse.self, from: data)
        guard let sourceURL = activation.sourceURL else
        {
            throw XixAixSourceError.serverRejected(message: "服务端未下发源地址，请稍后重试。")
        }
        try XixAixSourceStore.save(
            sourceURL: sourceURL, sourceName: "Aix 软件源",
            expiresAt: activation.tokenExpiresAt,
            cardSuffix: "卡密尾号 \(cardCode.suffix(4))")
        do { try await sourceAdder.addSource(url: sourceURL, name: "Aix 软件源") }
        catch
        {
            throw XixAixSourceError.sourceAddFailed(
                message: (error as? LocalizedError)?.errorDescription ?? "添加源失败。")
        }
    }

    static func deactivate(sourceAdder: XixSourceAdding = XixSourceAdder()) async throws
    {
        if let stored = XixAixSourceStore.load()
        {
            try await sourceAdder.removeSource(url: stored.sourceURL)
        }
        XixAixSourceStore.clear()
    }
}

// MARK: - 内置源防分享

enum XixProtectedSource
{
    private static var protectedDigests: Set<String>
    {
        guard let stored = XixAixSourceStore.load() else { return [] }
        return [digest(of: stored.sourceURL)]
    }

    static func digest(of url: URL) -> String
    {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isProtectedSource(url: URL) -> Bool
    {
        protectedDigests.contains(digest(of: url))
    }

    static func displayName(for url: URL, fallback: String) -> String
    {
        guard isProtectedSource(url: url),
              let stored = XixAixSourceStore.load()
        else { return fallback }
        return stored.sourceName
    }

    enum BlockedAction { case share, copyURL, export, editURL, longPressMenu }

    static func isBlocked(_ action: BlockedAction, for url: URL) -> Bool
    {
        _ = action
        return isProtectedSource(url: url)
    }
}
#endif
