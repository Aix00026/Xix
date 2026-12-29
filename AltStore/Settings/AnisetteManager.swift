//
//  AnisetteManager.swift
//  SideStore
//
//  Created by Joseph Mattiello on 11/16/22.
//  Copyright © 2022 SideStore. All rights reserved.
//

import Foundation
import SideSign

public struct AnisetteManager {
    
    var menuURL: String {
        var url: String
        url = UserDefaults.standard.menuAnisetteURL
        return url
    }
    /// User defined URL from Settings/UserDefaults
    static var userURL: String? {
        var urlString: String?
        
        if UserDefaults.standard.textServer == false {
            urlString = UserDefaults.standard.textInputAnisetteURL
        }
        else {
            urlString = UserDefaults.standard.customAnisetteURL
        }
            
        
        // guard let urlString = UserDefaults.standard.customAnisetteURL, !urlString.isEmpty else { return nil }
        
        // Test it's a valid URL
        
        if let urlString = urlString {
            guard URL(string: urlString) != nil else {
            ELOG("UserDefaults has invalid `customAnisetteURL`")
            assertionFailure("UserDefaults has invalid `customAnisetteURL`")
            return nil
            }
        }
        return urlString
    }
    static var defaultURL: String {
        guard let url = Bundle.main.object(forInfoDictionaryKey: "ALTAnisetteURL") as? String else {
            assertionFailure("Info.plist has invalid `ALTAnisetteURL`")
            abort()
        }
        return url
    }
    static var currentURLString: String { userURL ?? defaultURL }
    // Force unwrap is safe here since we check validity before hand -- @JoeMatt
    
    /// User url or default from plist if none specified
    static var currentURL: URL { URL(string: currentURLString)! }
}

// MARK: - Xix 登录线路自动切换
//
// 根因（本地代码核查）：默认是本机验证模式（useOnDeviceAnisette 默认
// true），它要先下载 ADI 库在本机跑；远程模式则从服务器列表取数据。
// 原流程只在「取数据失败」时换服务器；服务器给了数据、但苹果在登录
// 时拒绝（-45063，多为 adi.pb 失效/与设备标识不匹配，或该服务器
// 出口被苹果风控）时，不换服务器、不清缓存，用户每点一次都在同一条
// 线路上撞。服务器列表在新装时还是空的（Documents 里没有
// anisette-servers.json，要联网同步才有），同步没完成就切远程会直接
// 报无服务器。下面把「换线路 + 清失效数据 + 列表为空先同步」收成
// 一个入口，登录页失败自动多轮重试时调用。界面文案不出现 Anisette。


enum XixLoginRoute
{
    /// 失败发生在哪一步，报错时说清，不让用户猜。
    enum Stage: String
    {
        case anisette = "取登录验证数据"
        case authenticate = "向苹果验证账号"
    }

    struct DiagnosticError: LocalizedError
    {
        let stage: Stage
        let routeName: String
        let underlying: Error

        var errorDescription: String?
        {
            "\(stage.rawValue)失败（\(routeName)）：\(underlying.localizedDescription)"
        }
    }

    static var currentRouteName: String
    {
        if UserDefaults.standard.useOnDeviceAnisette { return "本机验证" }
        let host = URL(string: UserDefaults.standard.menuAnisetteURL)?.host ?? "备用线路"
        return "备用线路（\(host)）"
    }

    /// 用户取消 / 账号需要修复：静默结束，不弹失败、不重试。
    static func isSilent(_ error: Error) -> Bool
    {
        let underlying = (error as? DiagnosticError)?.underlying ?? error
        guard let portalError = underlying as? DeveloperPortalError else { return false }
        switch portalError
        {
        case .userCancelled, .accountRepairRequired:
            return true
        default:
            return false
        }
    }

    private static func diagnosticText(_ error: Error) -> String
    {
        if let diagnostic = error as? DiagnosticError
        {
            return "\(diagnostic.stage.rawValue) \(diagnostic.routeName) \(diagnostic.underlying) \(diagnostic.underlying.localizedDescription)".lowercased()
        }
        let nsError = error as NSError
        return "\(error) \(nsError.domain) \(nsError.code) \(nsError.localizedDescription)".lowercased()
    }

    /// 值得自动换线路重试的失败。#115 的 bug：这里原来对
    /// DeveloperPortalError 一律返回 false，而 -45063 / 503 正是被
    /// 包成这种错误（或被 SignInOperation 包成 OperationError），
    /// 所以换线路重试从来没执行过。密码错误、双重验证取消、
    /// 账号修复不重试，避免锁号。
    static func isRetryable(_ error: Error) -> Bool
    {
        if let portalError = (error as? DiagnosticError)?.underlying as? DeveloperPortalError
            ?? error as? DeveloperPortalError
        {
            switch portalError
            {
            case .incorrectCredentials, .userCancelled, .accountRepairRequired,
                 .appSpecificPasswordRequired, .incorrectVerificationCode,
                 .requiresTwoFactorAuthentication, .tooManyAttempts:
                return false
            case .invalidAnisetteData, .authenticationHandshakeFailed:
                return true
            default:
                break
            }
        }
        let text = diagnosticText(error)
        // -20970：苹果在验证步拒绝（多为线路身份/风控），#117 真机
        // 输密码后报此码却没换线路，因为不在名单里。必须重试换线路。
        let codes = ["45063", "45061", "22410", "22441", "80045", "80046", "29004", "20970"]
        if codes.contains(where: { text.contains($0) }) { return true }
        if text.contains("anisette") || text.contains("no servers")
            || text.contains("allservers") || text.contains("not provisioned")
            || text.contains("pending adi") || text.contains("adi.pb")
        {
            return true
        }
        if text.contains("503") || text.contains("401") { return true }
        let nsError = ((error as? DiagnosticError)?.underlying ?? error) as NSError
        if nsError.domain == NSURLErrorDomain { return true }
        if text.contains("timed out") || text.contains("timeout") { return true }
        return false
    }

    /// 说人话 + 诊断：哪一步、哪条线路、错误码原文都给出来，
    /// 用户截图就能定位，不再只有一句「请稍后再试」。
    static func humanMessage(_ error: Error, attempts: Int) -> String
    {
        let text = diagnosticText(error)
        let detail = diagnosticDetail(error)
        if text.contains("-20101") || text.contains("incorrectcredentials")
            || text.contains("incorrect apple id") || text.contains("密码不正确")
        {
            return "账号或密码不对，请核对后重试。输错多次账号会被锁，别连着试。\n\(detail)"
        }
        if text.contains("toomanyattempts") || text.contains("too many")
        {
            return "苹果限制了登录次数，先等一段时间再试，别连着点。\n\(detail)"
        }
        let nsError = ((error as? DiagnosticError)?.underlying ?? error) as NSError
        if nsError.domain == NSURLErrorDomain || text.contains("timed out")
        {
            return "网络连不上或太慢，登录没完成。检查网络和代理后重试。\n\(detail)"
        }
        return "苹果那边没通过这次登录验证，已自动换了 \(max(attempts - 1, 0)) 条线路重试还是不行。先等几分钟，换个网络（开关代理或换 Wi-Fi）再试；账号密码一般没问题，别反复输错。\n\(detail)"
    }

    static func diagnosticDetail(_ error: Error) -> String
    {
        if let diagnostic = error as? DiagnosticError
        {
            let nsError = diagnostic.underlying as NSError
            return "诊断：第\(diagnostic.stage.rawValue)步，\(diagnostic.routeName)，错误 \(nsError.domain) \(nsError.code)：\(diagnostic.underlying.localizedDescription)"
        }
        let nsError = error as NSError
        return "诊断：\(currentRouteName)，错误 \(nsError.domain) \(nsError.code)：\(error.localizedDescription)"
    }

    /// 上游 SideStore 官方修复顺序（#1745/#1838）：关本机验证 →
    /// 选一条远程线路并关自动轮换 → 拉该线路客户端配置存覆盖 →
    /// 重置 adi.pb（保留配置）→ 重新登录。每轮换一条远程线路，
    /// 最后一轮才试本机验证。
    @discardableResult
    static func prepareNextRoute(round: Int) async -> String
    {
        var servers = await AnisetteServersManager.shared.getActiveServerURLs()
        if servers.isEmpty
        {
            let source = UserDefaults.standard.menuAnisetteList
            _ = try? await AnisetteServersManager.shared.syncWithRemote(sourceURLString: source, forceRemote: true)
            servers = await AnisetteServersManager.shared.getActiveServerURLs()
        }

        // 官方服务器列表全部可用 HTTPS 线路都进轮换，同步列表没带上的
        // 用内置地址补齐；优先 Windows/mac ADI 线路。
        let builtinServers = [
            "https://win.ani.sidestore.io",
            "https://mac-ani.jkcoxson.com",
            "https://ani.jkcoxson.com",
            "https://new.ani.sidestore.io",
            "https://ani.iloader.app",
            "https://ani.sidestore.io",
            "https://ani.sidestore.app",
            "https://ani.sidestore.zip",
            "https://ani.sidestore.xyz",
            "https://ani2.stikstore.app",
            "https://ani3.stikstore.app",
            "https://ani.npeg.us",
            "https://anisette.wedotstud.io",
            "https://ani.xu30.top"
        ]
        let preferredHosts = builtinServers.compactMap { URL(string: $0)?.host }
        var ordered = builtinServers.map { builtin in
            servers.first { URL(string: $0)?.host == URL(string: builtin)?.host } ?? builtin
        }
        ordered += servers.filter { server in
            server.hasPrefix("https://")
                && !preferredHosts.contains(URL(string: server)?.host ?? "")
        }

        if ordered.isEmpty || round > ordered.count
        {
            AnisetteConfigManager.shared.anisetteAdiBlob = nil
            AnisetteDataManager.shared.clearCache()
            UserDefaults.standard.useOnDeviceAnisette = true
            debugLog("[XixLoginRoute] round \(round): on-device route (servers: \(ordered.count))")
            return "本机验证"
        }

        let next = ordered[min(round - 1, ordered.count - 1)]
        UserDefaults.standard.useOnDeviceAnisette = false
        // 关自动轮换：登录全程固定这一条，失败才换下一条，
        // 避免取数据和验证用了不同线路的身份。
        UserDefaults.standard.disableAnisetteRotation = true
        UserDefaults.standard.menuAnisetteURL = next
        await fetchClientConfigOverrides(serverURLString: next)
        // 重置 adi.pb 必须在存覆盖之后，否则把刚拉的配置也清掉。
        AnisetteConfigManager.shared.anisetteAdiBlob = nil
        AnisetteDataManager.shared.clearCache()
        debugLog("[XixLoginRoute] round \(round): remote route \(next)")
        return "备用线路（\(URL(string: next)?.host ?? next)）"
    }

    /// 拉线路的客户端配置（client_info 等）存为覆盖值，与上游
    /// 「Fetch → Save as Overrides」同一步。拉不到不阻塞登录。
    private static func fetchClientConfigOverrides(serverURLString: String) async
    {
        // 无序列号的身份绝大多数被苹果筛掉（-29004）：先把兜底序列号
        // 写进配置，取验证数据和登录请求用同一个值。
        let existing = await AnisetteConfigManager.shared.loadConfig()
        if existing.customSerialNumber?.isEmpty != false || existing.customSerialNumber == "0"
        {
            var fixed = existing
            fixed.customSerialNumber = "C02000000000"
            await AnisetteConfigManager.shared.saveConfig(fixed)
        }
        guard let base = URL(string: serverURLString) else { return }
        let url = base.appendingPathComponent("v3").appendingPathComponent("client_info")
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        func value(_ keys: [String]) -> String?
        {
            for key in keys
            {
                if let text = json[key] as? String, !text.isEmpty { return text }
            }
            return nil
        }
        guard let clientInfo = value(["client_info", "clientInfo", "X-Mme-Client-Info", "X-MMe-Client-Info"])
        else { return }
        let current = await AnisetteConfigManager.shared.loadConfig()
        var config = current
        config.clientInfo = AnisetteDataManager.edgeSafeClientInfo(clientInfo)
        if let userAgent = value(["user_agent", "userAgent", "User-Agent"])
        {
            config.userAgent = userAgent
        }
        await AnisetteConfigManager.shared.saveConfig(config)
        debugLog("[XixLoginRoute] saved client config overrides from \(base.host ?? serverURLString)")
    }

    /// 登录前预检：默认走远程线路，不用本机验证（本机验证
    /// 第一步取数据常 401）。已存的本机验证设置也先切远程，
    /// 本机只在多轮远程都失败后作最后一轮。服务器列表为空先同步。
    static func preflight() async
    {
        // 第一轮就走完整的线路准备（选 Windows 线路、拉 client_info、
        // 补序列号、清失效 adi.pb），不要用上次残留的菜单地址和旧覆盖硬登。
        await prepareNextRoute(round: 1)
    }
}
