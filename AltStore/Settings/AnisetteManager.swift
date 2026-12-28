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
    /// 值得自动换线路重试的失败：苹果拒绝验证（-45063）、取验证数据
    /// 失败、服务器列表为空、网络超时/不可达。密码错误、双重验证
    /// 取消、账号需要修复不在此列，重试只会雪上加霜。
    static func isRetryable(_ error: Error) -> Bool
    {
        if error is DeveloperPortalError { return false }
        let nsError = error as NSError
        let text = "\(error) \(nsError.localizedDescription)".lowercased()
        if nsError.code == -45063 || text.contains("45063") { return true }
        if text.contains("anisette") || text.contains("no servers") || text.contains("allservers") { return true }
        if nsError.domain == NSURLErrorDomain { return true }
        if text.contains("timed out") || text.contains("timeout") || text.contains("503") { return true }
        return false
    }

    /// 说人话的失败提示，不出现 Anisette / adi.pb 等术语。
    static func humanMessage(_ error: Error, attempts: Int) -> String
    {
        let nsError = error as NSError
        let text = "\(error) \(nsError.localizedDescription)".lowercased()
        if nsError.code == -45063 || text.contains("45063") || text.contains("anisette")
        {
            return "苹果那边没通过这次登录验证，已自动换了 \(max(attempts - 1, 0)) 条线路重试还是不行。先等几分钟，换个网络（比如开关一下代理或换 Wi-Fi）再试；账号密码一般没问题，别反复输错。"
        }
        if nsError.domain == NSURLErrorDomain || text.contains("timed out")
        {
            return "网络连不上或太慢，登录没完成。检查网络和代理后重试。"
        }
        if text.contains("-20101") || text.contains("incorrect") || text.contains("password")
        {
            return "账号或密码不对，请核对后重试。输错多次账号会被锁，别连着试。"
        }
        return "登录失败，请稍后再试。还不行就换个网络再试。"
    }

    /// 为下一轮重试准备一条新线路，返回给用户看的线路名。
    /// round 从 1 开始：远程服务器轮换为主，每 3 轮试一次本机验证；
    /// 服务器列表为空时先同步，同步不到就退回本机验证。
    @discardableResult
    static func prepareNextRoute(round: Int) async -> String
    {
        // 失效的验证数据不清，换哪条线路都会被苹果拒。
        AnisetteConfigManager.shared.anisetteAdiBlob = nil
        AnisetteDataManager.shared.clearCache()

        var servers = await AnisetteServersManager.shared.getActiveServerURLs()
        if servers.isEmpty
        {
            // 新装/清数据后列表为空：先同步一次再谈换服务器。
            let source = UserDefaults.standard.menuAnisetteList
            _ = try? await AnisetteServersManager.shared.syncWithRemote(sourceURLString: source, forceRemote: true)
            servers = await AnisetteServersManager.shared.getActiveServerURLs()
        }

        if servers.isEmpty || round % 3 == 0
        {
            UserDefaults.standard.useOnDeviceAnisette = true
            debugLog("[XixLoginRoute] round \(round): on-device route (servers: \(servers.count))")
            return "本机验证"
        }

        UserDefaults.standard.useOnDeviceAnisette = false
        UserDefaults.standard.disableAnisetteRotation = false
        let current = UserDefaults.standard.menuAnisetteURL
        let currentIndex = servers.firstIndex(of: current) ?? 0
        let next = servers[(currentIndex + round) % servers.count]
        UserDefaults.standard.menuAnisetteURL = next
        debugLog("[XixLoginRoute] round \(round): remote route \(next)")
        return "备用线路 \(round)"
    }

    /// 登录前预检：远程模式但服务器列表为空时先同步，避免一登录就
    /// 报无服务器。同步失败不阻塞，交给失败重试切本机验证。
    static func preflight() async
    {
        guard !UserDefaults.standard.useOnDeviceAnisette else { return }
        let servers = await AnisetteServersManager.shared.getActiveServerURLs()
        guard servers.isEmpty else { return }
        let source = UserDefaults.standard.menuAnisetteList
        _ = try? await AnisetteServersManager.shared.syncWithRemote(sourceURLString: source, forceRemote: true)
    }
}
