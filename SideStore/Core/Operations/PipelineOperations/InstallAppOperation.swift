//
//  InstallAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 6/19/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UserNotifications
import UIKit
import Foundation
import CoreData
import SideSign

final class InstallAppOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    let storeApp: StoreApp?
    
    init(context: InstallAppOperationContext, app: any AppProtocol) throws {
        self.storeApp = app as? StoreApp
        try super.init(context: context)
        self.progress.totalUnitCount = 100
    }
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[InstallAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[InstallAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        defer {
            self.removeRefreshedIPA()
        }
        
        guard
            let certificate = context.targetSigningCertificate,
            let resignedAppBundle = context.resignedAppBundle,
            let provisioningProfiles = context.provisioningProfiles
        else {
            throw OperationError.invalidParameters(
                "InstallAppOperation.execute: self.context.targetSigningCertificate or self.context.resignedAppBundle or self.context.provisioningProfiles is nil"
            )
        }

        #if !targetEnvironment(simulator)
        guard resignedAppBundle.provisioningProfile != nil else {
            throw OperationError.missingProvisioningProfile(reason: "Resigned app bundle '\(resignedAppBundle.bundleIdentifier)' is missing its embedded provisioning profile.")
        }
        #endif

        @Managed var appVersion = context.appVersion
        let storeBuildVersion = $appVersion.buildVersion
        
        let backgroundContext = self.context.dbBackgroundContext
        
        self.setProgress(10)
        let authTeam = try await context.xixSigningTeam() // Xix: 付费模式用描述文件团队
        do {
            let installedApp = try await installApp(
                in: backgroundContext,
                certificate: certificate,
                resignedAppBundle: resignedAppBundle,
                provisioningProfiles: provisioningProfiles,
                storeBuildVersion: storeBuildVersion,
                authTeam: authTeam
            )
            self.context.installedApp = installedApp
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            return installedApp
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            throw error
        }
    }
    
    private func removeRefreshedIPA() {
        guard let fileURL = self.context.installedApp?.refreshedIPAURL else { return }
        
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                try FileManager.default.removeItem(at: fileURL)
                debugLog("[InstallAppOperation] Removed refreshed IPA")
            } catch {
                debugLog("[InstallAppOperation] Failed to remove refreshed .ipa: \(error)")
            }
        }
    }
    
    private func installApp(in backgroundContext: NSManagedObjectContext,
                            certificate: ALTCertificate,
                            resignedAppBundle: ALTApplication,
                            provisioningProfiles: [String: ALTProvisioningProfile],
                            storeBuildVersion: String?,
                            authTeam: ALTTeam) async throws -> InstalledApp
    {
        // 付费 OTA 自动检测基线：打开系统安装确认前，桌面上该包名
        // 是否已有应用、占位应用叫什么。装完后靠基线对比真检测，
        // 不再弹「桌面装好了吗」让用户选。
        let paidBaseline: XixInstallDetector.Snapshot? = self.context.isXixPaidSigning
            ? XixInstallDetector.snapshot(resignedBundleIdentifier: resignedAppBundle.bundleIdentifier)
            : nil
        // 付费 OTA：上传地址打包时已并行预取（见 CreateIpaOperation）；
        // 没预取到才在这里发起，并与下面写记录并行跑。
        let otaSignTask: Task<OTAUploadInfo, Error>? = self.context.isXixPaidSigning
            ? (self.context.xixOTASignTask
               ?? Task { try await Self.fetchOTAUploadInfo(ipaURL: self.context.ipaURL, resignedAppBundle: resignedAppBundle) })
            : nil
        let (installedApp, isDifferentSideStore, bundleID, isSelfReinstall, isSideBackup) = try await backgroundContext.perform {
            let utis = resignedAppBundle.infoPlist[Bundle.Info.exportedUTIs] as? [[String: Any]]
            let isSideBackup = utis?.first?["UTTypeDescription"] as? String == "Xix Backup App"
            
            if isSideBackup {
                let installedApp = try self.context.installedApp.flatMap { app in
                    backgroundContext.object(with: app.objectID) as? InstalledApp
                } ?? self.fetchOrCreateApp(
                    in: backgroundContext,
                    certificate: certificate,
                    resignedAppBundle: resignedAppBundle,
                    storeBuildVersion: storeBuildVersion,
                    authTeam: authTeam
                )
                return (installedApp, false, self.context.targetBundleIdentifier, false, true)
            }

            /* App */
            let installedApp = try self.fetchOrCreateApp(
                in: backgroundContext,
                certificate: certificate,
                resignedAppBundle: resignedAppBundle,
                storeBuildVersion: storeBuildVersion,
                authTeam: authTeam
            )
            
            let isDifferentSideStore = Self.isDifferentSideStoreContainer(installedApp, resignedAppBundle)
            if isDifferentSideStore {
                self.debugLog("""
                [WARN] Skipped inserting/updating into InstalledApp table for SideStore:
                    - Resigned Bundle ID: '\(resignedAppBundle.bundleIdentifier)'
                    - Active Container Bundle ID: '\(installedApp.resignedBundleIdentifier)'
                    Reason: A different bundle ID installs SideStore as a new app container which initializes its own database upon launch.
                            Hence we do not perist current change to prevent corruption of current sidestore's database entry.
                    
                """)
            } else {
                /* App Extensions */
                let installedExtensions = try self.fetchOrCreateExtensions(
                    for: resignedAppBundle,
                    installedApp: installedApp,
                    in: backgroundContext
                )
                installedApp.appExtensions = installedExtensions
                self.context.beginInstallationHandler?(installedApp)
                self.updateActiveAppsStatus(
                    for: installedApp,
                    provisioningProfiles: provisioningProfiles,
                    in: backgroundContext
                )
            }
            
            // This preserves our data in a serilized format that will be restored at boot onyl if installtion actually completed indicated by embedded provision uuid being different.
            let isSelfReinstall = !isDifferentSideStore &&
                                   installedApp.storeApp?.bundleIdentifier.range(of: Bundle.Info.appbundleIdentifier) != nil
            if isSelfReinstall {
                if let _ = provisioningProfiles[self.context.targetBundleIdentifier],
                   let appGroup = Bundle.main.altstoreAppGroup,
                   let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) 
                {
                    let jsonURL = containerURL.appendingPathComponent("StagedSelfReinstall.json")
                    
                    // Update refreshedDate inside the transient model context
                    installedApp.refreshedDate = Date()
                    
                    // Serialize the entire InstalledApp entity with all its composition relations
                    if let stagedData = installedApp.serialize(format: .json),
                       var dict = (try? JSONSerialization.jsonObject(with: stagedData, options: [])) as? [String: Any] {
                        dict["lastBundlePath"] = Bundle.main.bundlePath
                        
                        if let finalData = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
                            try? finalData.write(to: jsonURL)
                            self.debugLog("[InstallAppOperation] Wrote recursively serialized staged self-reinstall metadata to JSON: \(jsonURL.path)")
                        }
                    }
                }
            }
            
            return (installedApp, isDifferentSideStore, self.context.targetBundleIdentifier, isSelfReinstall, false)
        }
        
        self.setProgress(30)
        
        // Self-reinstall background suspension
        if isSelfReinstall {
            self.handleSelfReinstallation(for: installedApp)
        }
        
        // Phase 2: App installation
        // Xix 付费证书绝不配对：HTTPS OTA 云端安装；Apple ID 签名走配对 AFC。
        if self.context.isXixPaidSigning {
            try await installViaHTTPSOTA(resignedAppBundle: resignedAppBundle, signTask: otaSignTask)
        } else if UserDefaults.standard.preferResignedIPA {
            try await installIPA(bundleID)
        } else {
            try await installAppBundle(bundleID, appName: resignedAppBundle.fileURL.lastPathComponent)
        }
        
        self.setProgress(90)
        
        // Phase 3: Post-install CoreData write — update refreshedDate
        if !isDifferentSideStore && !isSelfReinstall && !isSideBackup {
            let isPaidSigning = self.context.isXixPaidSigning
            let pendingInstall: XixPendingPaidInstall? = await backgroundContext.perform {
                guard isPaidSigning else {
                    installedApp.refreshedDate = Date()
                    return nil
                }
                // 关键：itms-services 只是打开系统安装确认，系统不回报
                // 用户点了安装还是取消、下载是否完成。旧逻辑在这里立刻
                // 激活新记录并停用同固定 ID 的旧记录；用户取消/安装失败
                // 时桌面还是旧应用、已安装页却变成新应用（Coda/wloc
                // 两次串包正是这样）。现在只挂起待确认，AppsViewController 自动检测
                // 桌面真装好后才切换记录，不弹框让用户选。
                let sameResignedPredicate = NSPredicate(
                    format: "%K == %@ AND %K == YES",
                    #keyPath(InstalledApp.resignedBundleIdentifier),
                    installedApp.resignedBundleIdentifier,
                    #keyPath(InstalledApp.isActive)
                )
                let otherActive = InstalledApp.all(satisfying: sameResignedPredicate, in: backgroundContext)
                    .contains {
                        $0.bundleIdentifier != installedApp.bundleIdentifier
                            && $0.bundleIdentifier != StoreApp.altstoreAppID
                    }
                if installedApp.isActive && !otherActive {
                    // 同一个应用续签/重装，记录本来就与桌面一致，
                    // 取消系统安装也还是这个应用，不用再确认。
                    installedApp.refreshedDate = Date()
                    return nil
                }
                return XixPendingPaidInstall(
                    originalBundleIdentifier: installedApp.bundleIdentifier,
                    resignedBundleIdentifier: installedApp.resignedBundleIdentifier,
                    appName: installedApp.name,
                    createdAt: Date(),
                    baselineInstalled: paidBaseline?.isInstalled,
                    baselineOccupantName: paidBaseline?.occupantName
                )
            }
            if let pendingInstall {
                XixPaidSigning.enqueuePendingPaidInstall(pendingInstall)
            } else if isPaidSigning {
                XixPaidSigning.removePendingPaidInstall(
                    originalBundleIdentifier: self.context.bundleIdentifier
                )
            }
        }
        
        self.setProgress(100)
        return installedApp
    }
    
    /// Xix 付费证书 HTTPS OTA：签名后 IPA 分片上传 Supabase 私有桶
    /// （每片 32MB，绕开免费版单文件 50MB 上限，总上限 500MB），
    /// 再打开 itms-services manifest，系统 HTTPS 下载（后端流式拼回整包）。
    /// 全程不配对、不走回环。
    struct OTAUploadInfo: Sendable {
        let size: Int64
        let uploadURLStrings: [String]
        let manifestURLString: String
        let chunkSize: Int
        let isChunked: Bool
    }

    /// 单文件直传上限：云端单文件限 50MB，留余量取 48MB。
    /// 不超过就走单文件：系统直接从存储下载整包，不经云函数
    /// 流式拼分片（多一跳、逐片串行拉，是下载慢的大头）。
    static let otaSingleFileLimit: Int64 = 48 * 1024 * 1024

    /// 打包前预取上传地址：用应用目录大小估算（压缩后只会更小），
    /// 估算在单文件上限内才预取，与打包并行；大包等打包后按
    /// 精确大小分片。预取失败不挡打包，InstallApp 会重新拿。
    static func prefetchOTAUploadInfo(resignedAppBundle: ALTApplication,
                                      estimatedSize: Int64) -> Task<OTAUploadInfo, Error>? {
        guard estimatedSize > 0, estimatedSize <= 44 * 1024 * 1024 else { return nil }
        return Task {
            try await fetchOTAUploadInfo(bundleIdentifier: resignedAppBundle.bundleIdentifier,
                                         appName: resignedAppBundle.name,
                                         version: resignedAppBundle.infoPlist["CFBundleShortVersionString"] as? String ?? "1.0",
                                         size: estimatedSize)
        }
    }

    /// 向云端拿上传地址。可与打包/写记录并行，省串行网络往返。
    static func fetchOTAUploadInfo(ipaURL: URL?, resignedAppBundle: ALTApplication) async throws -> OTAUploadInfo {
        guard let ipaURL, FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw OperationError.invalidParameters("签名包没生成，重新签名再试")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: ipaURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return try await fetchOTAUploadInfo(bundleIdentifier: resignedAppBundle.bundleIdentifier,
                                            appName: resignedAppBundle.name,
                                            version: resignedAppBundle.infoPlist["CFBundleShortVersionString"] as? String ?? "1.0",
                                            size: size)
    }

    private static func fetchOTAUploadInfo(bundleIdentifier: String, appName: String,
                                           version: String, size: Int64) async throws -> OTAUploadInfo {
        if size > 500 * 1024 * 1024 {
            throw OperationError.invalidParameters("应用超过 500MB，云端安装传不了（当前 \(size / 1024 / 1024)MB）")
        }
        let chunked = size > otaSingleFileLimit
        let signURL = URL(string: "https://rbenfaykuxukjcojbves.supabase.co/functions/v1/aix-bind?action=ota-sign")!
        var signRequest = URLRequest(url: signURL)
        signRequest.httpMethod = "POST"
        signRequest.timeoutInterval = 30
        signRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        signRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "bundle_id": bundleIdentifier,
            "app_name": appName,
            "version": version,
            "file_size": size,
            "chunked": chunked,
        ])
        let (signData, signResponse) = try await Self.otaSession.data(for: signRequest)
        let signJSON = (try? JSONSerialization.jsonObject(with: signData)) as? [String: Any]
        let uploadURLStrings = (signJSON?["upload_urls"] as? [String])
            ?? (signJSON?["upload_url"] as? String).map { [$0] }
        guard (signResponse as? HTTPURLResponse)?.statusCode == 200,
              let uploadURLStrings, !uploadURLStrings.isEmpty,
              let manifestURLString = signJSON?["manifest_url"] as? String else {
            let message = signJSON?["message"] as? String ?? "云端安装还没开通或暂时不可用，稍后再试"
            throw OperationError.invalidParameters(message)
        }
        let chunkSize = (signJSON?["chunk_size"] as? NSNumber)?.intValue ?? 32 * 1024 * 1024
        return OTAUploadInfo(size: size, uploadURLStrings: uploadURLStrings,
                             manifestURLString: manifestURLString, chunkSize: chunkSize,
                             isChunked: chunked)
    }

    /// 上传专用会话：多连接、不等网络恢复才发、连接复用（拿地址和上传共用）。
    private static let otaSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 1800
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private func installViaHTTPSOTA(resignedAppBundle: ALTApplication,
                                    signTask: Task<OTAUploadInfo, Error>?) async throws {
        guard let ipaURL = self.context.ipaURL,
              FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw OperationError.invalidParameters("签名包没生成，重新签名再试")
        }
        let actualSize = (try? FileManager.default.attributesOfItem(atPath: ipaURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        var info: OTAUploadInfo
        if let signTask {
            info = try await signTask.value
        } else {
            info = try await Self.fetchOTAUploadInfo(ipaURL: ipaURL, resignedAppBundle: resignedAppBundle)
        }
        // 预取用的是估算大小：实际包若超单文件上限，重新按精确大小拿分片地址。
        // 分片地址的片数按精确大小算，估算的不能用。
        if !info.isChunked && actualSize > Self.otaSingleFileLimit {
            info = try await Self.fetchOTAUploadInfo(ipaURL: ipaURL, resignedAppBundle: resignedAppBundle)
        }
        let size = actualSize
        let uploadURLStrings = info.uploadURLStrings
        let manifestURLString = info.manifestURLString
        let chunkSize = info.chunkSize
        self.setProgress(50)
        // 上传进度按字节连续推进，不等整片传完才跳一格（看着像卡住）。
        let progressTracker = OTAUploadProgressTracker(totalBytes: size) { [weak self] fraction in
            self?.setProgress(50 + Int64(30 * fraction))
        }
        if !info.isChunked {
            guard let uploadURL = URL(string: uploadURLStrings[0]) else {
                throw OperationError.invalidParameters("云端上传地址不对，稍后再试")
            }
            var uploadRequest = URLRequest(url: uploadURL)
            uploadRequest.httpMethod = "PUT"
            uploadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let delegate = OTAUploadProgressDelegate { sent, _ in
                progressTracker.update(index: 0, sentBytes: sent)
            }
            let (_, uploadResponse) = try await Self.otaSession.upload(for: uploadRequest, fromFile: ipaURL, delegate: delegate)
            guard let status = (uploadResponse as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                throw OperationError.invalidParameters("安装包上传云端失败，检查网络后重试")
            }
        } else {
            // 分片并行上传：4 片同时传，进度 50→80 按已传字节推进
            var urls: [URL] = []
            for urlString in uploadURLStrings {
                guard let uploadURL = URL(string: urlString) else {
                    throw OperationError.invalidParameters("云端上传地址不对，稍后再试")
                }
                urls.append(uploadURL)
            }
            let session = Self.otaSession
            var uploaded: Int64 = 0
            let maxConcurrent = 4
            try await withThrowingTaskGroup(of: Int64.self) { group in
                var nextIndex = 0
                while nextIndex < min(maxConcurrent, urls.count) {
                    let index = nextIndex
                    nextIndex += 1
                    group.addTask {
                        try await Self.uploadChunk(session: session, ipaURL: ipaURL, index: index, chunkSize: chunkSize, uploadURL: urls[index], progressTracker: progressTracker)
                    }
                }
                while let done = try await group.next() {
                    uploaded += done
                    if nextIndex < urls.count {
                        let index = nextIndex
                        nextIndex += 1
                        group.addTask {
                            try await Self.uploadChunk(session: session, ipaURL: ipaURL, index: index, chunkSize: chunkSize, uploadURL: urls[index], progressTracker: progressTracker)
                        }
                    }
                }
            }
            guard uploaded == size else {
                throw OperationError.invalidParameters("安装包上传不完整，检查网络后重试")
            }
        }
        self.setProgress(80)
        guard let encodedManifest = manifestURLString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let itmsURL = URL(string: "itms-services://?action=download-manifest&url=\(encodedManifest)") else {
            throw OperationError.invalidParameters("安装链接生成失败，重新签名再试")
        }
        let opened = await MainActor.run { UIApplication.shared.open(itmsURL) }
        debugLog("[InstallAppOperation] HTTPS OTA manifest opened: \(opened)")
    }

    /// 上传单个分片：按偏移读文件 PUT，失败自动重试一次。返回本片字节数。
    private static func uploadChunk(session: URLSession, ipaURL: URL, index: Int, chunkSize: Int, uploadURL: URL,
                                    progressTracker: OTAUploadProgressTracker) async throws -> Int64 {
        let handle = try FileHandle(forReadingFrom: ipaURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(index) * UInt64(chunkSize))
        guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
            throw OperationError.invalidParameters("安装包读取失败，重新签名再试")
        }
        var lastError: Error?
        for _ in 0..<2 {
            do {
                var uploadRequest = URLRequest(url: uploadURL)
                uploadRequest.httpMethod = "PUT"
                uploadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                let delegate = OTAUploadProgressDelegate { sent, _ in
                    progressTracker.update(index: index, sentBytes: sent)
                }
                let (_, uploadResponse) = try await session.upload(for: uploadRequest, from: chunk, delegate: delegate)
                guard let status = (uploadResponse as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                    throw OperationError.invalidParameters("安装包上传云端失败，检查网络后重试")
                }
                progressTracker.update(index: index, sentBytes: Int64(chunk.count))
                return Int64(chunk.count)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OperationError.invalidParameters("安装包上传云端失败，检查网络后重试")
    }

    private static func isDifferentSideStoreContainer(_ installedApp: InstalledApp, _ resignedAppBundle: ALTApplication) -> Bool {
        return ((installedApp.bundleIdentifier == StoreApp.altstoreAppID) || resignedAppBundle.isAltStoreApp) &&
                (resignedAppBundle.bundleIdentifier != installedApp.resignedBundleIdentifier)
    }

    private func fetchOrCreateApp(in backgroundContext: NSManagedObjectContext,
                                  certificate: ALTCertificate,
                                  resignedAppBundle: ALTApplication,
                                  storeBuildVersion: String?,
                                  authTeam: ALTTeam) throws -> InstalledApp
    {
        guard let appBundleFingerprint = self.context.appBundleFingerprint else {
            throw OperationError.invalidParameters("InstallAppOperation: context.appBundleFingerprint is nil. CacheAppOperation must guarantee a fingerprint reference.")
        }
        
        let target = self.context.targetBundleIdentifier
        // 候选必须包含按原包名查到的记录：换签名方式（ID 签↔付费签）
        // 时 custom/resigned 包名都会变，只按那两个查会漏掉旧记录、
        // 再建一条重复的。
        let predicate = NSPredicate(
            format: "(%K == %@) OR (%K == %@) OR (%K == %@)",
            #keyPath(InstalledApp.bundleIdentifier), self.context.bundleIdentifier,
            #keyPath(InstalledApp.customBundleIdentifier), target,
            #keyPath(InstalledApp.resignedBundleIdentifier), resignedAppBundle.bundleIdentifier
        )
        let customCertSerial = self.context.overrideSigningCertificate?.serialNumber
        // 付费固定 ID 描述文件会把不同应用改成同一个包名，custom/resigned
        // 包名撞上不代表是同一个应用。只能按原包名匹配已有记录：
        // 绝不复用别的应用（包括 Xix 自身）的记录，否则新应用会把旧应用
        // 的记录覆盖串掉（名字图标变了、桌面上还是旧应用）。没有原包名
        // 匹配就新建一条，各应用记录各归各。
        let candidates = InstalledApp.all(satisfying: predicate, in: backgroundContext)
        let originalBundleID = self.context.bundleIdentifier
        let matchedApp = candidates.first { $0.bundleIdentifier == originalBundleID }
        let installedApp: InstalledApp
        if let matchedApp {
            installedApp = matchedApp
        } else {
            installedApp = try InstalledApp(
                resignedAppBundle: resignedAppBundle,
                originalBundleIdentifier: originalBundleID,
                certificateSerialNumber: customCertSerial,
                storeBuildVersion: storeBuildVersion,
                context: backgroundContext
            )
            // 新记录先不激活（模型默认值是激活）：付费 OTA 真正打开
            // 系统安装确认后 Phase 3 才激活，失败不留幽灵记录；
            // ID 签走配对安装，updateActiveAppsStatus 会按名额激活。
            installedApp.isActive = false
        }
        if !Self.isDifferentSideStoreContainer(installedApp, resignedAppBundle) {
            installedApp.update(
                resignedAppBundle: resignedAppBundle,
                certificateSerialNumber: customCertSerial,
                storeBuildVersion: storeBuildVersion
            )
            installedApp.certificateStatus = self.context.targetCertStatus ?? installedApp.certificateStatus
            installedApp.customBundleIdentifier = context.customBundleIdentifier
            installedApp.useMainProfile = context.useMainProfile
            installedApp.appBundleFingerprint = appBundleFingerprint
            let teamPredicate = NSPredicate(format: "%K == %@", #keyPath(Team.identifier), authTeam.identifier)
            if let team = Team.first(satisfying: teamPredicate, in: backgroundContext) {
                installedApp.team = team
            }
            if let storeApp {
                let storeAppInContext = backgroundContext.object(with: storeApp.objectID) as? StoreApp
                installedApp.storeApp = storeAppInContext
                
                if let contextTrack = self.context.releaseTrack {
                    // 1. If we downloaded a version with a known release track, overwrite the track record
                    installedApp.releaseTrack = contextTrack
                } else if installedApp.releaseTrack == nil {
                    // 2. Backward compatibility: if track was empty, initialize it with the store's active track
                    if let trackEntity = storeAppInContext?.latestSupportedVersion?.releaseTrack {
                        installedApp.releaseTrack = trackEntity
                    }
                }
            }
            // update alternate icon
            switch context.alternateIconMode {
                case .set(let alternateIconURL):
                    guard FileManager.default.fileExists(atPath: alternateIconURL.path) else { break }
                    installedApp.hasAlternateIcon = true
                    guard alternateIconURL != installedApp.alternateIconURL else { break }
                    do {
                        try FileManager.default.copyItem(
                            at: alternateIconURL,
                            to: installedApp.alternateIconURL,
                            shouldReplace: true
                        )
                        self.debugLog("[InstallAppOperation] Copied alternate icon at: \(alternateIconURL) to: \(installedApp.alternateIconURL)")
                    } catch {
                        self.debugLog("[InstallAppOperation] Failed to copy alternate icon: \(error)")
                    }
                case .remove:
                    try? FileManager.default.removeItem(at: installedApp.alternateIconURL)
                    installedApp.hasAlternateIcon = false
                case .preserve:
                    break
            }

            if let overrideProfile = self.context.overrideProvisioningProfile {
                ProfileManager.shared.assignProfile(uuid: overrideProfile.uuid, for: installedApp.bundleIdentifier)
                self.debugLog("[InstallAppOperation] Assigned profile '\(overrideProfile.name)' to installed app '\(installedApp.bundleIdentifier)'")
            }
        }

        return installedApp
    }

    private func fetchOrCreateExtensions(for resignedAppBundle: ALTApplication,
                                         installedApp: InstalledApp,
                                         in backgroundContext: NSManagedObjectContext) throws -> Set<InstalledExtension>
    {
        guard let targetAppBundle = self.context.targetAppBundle else {
            throw OperationError.invalidParameters("InstallAppOperation: targetAppBundle is missing in context.")
        }

        let originalExtensionsByFilename = Dictionary(
            targetAppBundle.appExtensions.map { ($0.fileURL.lastPathComponent, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var installedExtensions = Set<InstalledExtension>()
        
        for resignedAppExtensionBundle in resignedAppBundle.appExtensions {
            let filename = resignedAppExtensionBundle.fileURL.lastPathComponent
            guard let originalExtension = originalExtensionsByFilename[filename] else {
                throw OperationError.invalidParameters("InstallAppOperation: extension '\(filename)' not found in targetAppBundle.")
            }
            
            let targetParentBundleID = context.targetBundleIdentifier
            let resignedParentBundleID = resignedAppBundle.bundleIdentifier
            
            let originalAppExBundleID = originalExtension.bundleIdentifier
            let resignedBundleID = resignedAppExtensionBundle.bundleIdentifier
            var customAppExBundleID: String? = nil
            if context.customBundleIdentifier != nil {
                customAppExBundleID = resignedBundleID.replacingOccurrences(of: resignedParentBundleID, with: targetParentBundleID)
            }
            
            self.debugLog("""
            [InstallAppOperation] Extension Bundle Mapping:
              • targetParentBundleID   : \(targetParentBundleID)
              • resignedParentBundleID : \(resignedParentBundleID)
              • originalAppExBundleID  : \(originalAppExBundleID)
              • customAppExBundleID    : \(customAppExBundleID ?? "nil")
              • resignedAppExBundleID  : \(resignedBundleID)
            """)
            
            let installedExtension = try installedApp.appExtensions
                                            .first(where: { $0.resignedBundleIdentifier == resignedBundleID })
                                        ?? InstalledExtension(
                                            resignedAppExtensionBundle: resignedAppExtensionBundle,
                                            originalBundleIdentifier: originalAppExBundleID,
                                            context: backgroundContext
                                        )
            installedExtension.customBundleIdentifier = customAppExBundleID
            installedExtension.update(resignedAppExtensionBundle: resignedAppExtensionBundle)
            installedExtensions.insert(installedExtension)
        }

        return installedExtensions
    }

    private func updateActiveAppsStatus(for installedApp: InstalledApp,
                                        provisioningProfiles: [String: ALTProvisioningProfile],
                                        in backgroundContext: NSManagedObjectContext
    ){
        // 付费证书不占免费 3 名额，但这里是安装前：不能提前激活，
        // 否则上传失败/用户取消系统安装确认也会留下一条「已安装」
        // 幽灵记录。激活放到 OTA 上传完成、打开系统确认之后的
        // Phase 3（见 installApp），并在那里停用同包名的旧记录。
        if self.context.isXixPaidSigning {
            return
        }
        if let sideloadedAppsLimit = UserDefaults.standard.activeAppsLimit,
               provisioningProfiles.contains(where: { $1.isFreeProvisioningProfile == true })
        {
            // When installing these new profiles, AltServer will remove all non-active profiles to ensure we remain under limit.
            let fetchRequest = InstalledApp.activeAppsFetchRequest()
            fetchRequest.includesPendingChanges = false
            
            // Only free-cert-signed apps count against the free limit
            var activeApps = InstalledApp.fetch(fetchRequest, in: backgroundContext)
                                         .filter { ($0.team?.type ?? .unknown) == .free }
            
            if !activeApps.contains(installedApp) {
                let activeAppsCount = activeApps.map { $0.requiredActiveSlots }.reduce(0, +)
                
                let availableActiveApps = max(sideloadedAppsLimit - activeAppsCount, 0)
                if installedApp.requiredActiveSlots <= availableActiveApps {
                    // This app has not been explicitly activated, but there are enough slots available,
                    // so implicitly activate it.
                    installedApp.isActive = true
                    activeApps.append(installedApp)
                } else {
                    installedApp.isActive = false
                }
            }
        } else {
            installedApp.isActive = true
        }
    }
        
    private func suspendToHomeScreen() async {
        let handler = self.context.handler.installAppHandler
        await handler.suspendToHomeScreen()
    }

    private func handleSelfReinstallation(for installedApp: InstalledApp) {
        // Stop keepalive background services unconditionally so the process can suspend cleanly
        BackgroundServiceManager.stop()

        // Reinstalling ourself will hang until we leave the app, so we need to exit it without force closing
        Task.detached {
            let bgTaskID = await MainActor.run {
                UIApplication.shared.beginBackgroundTask(withName: "SelfReinstall", expirationHandler: nil)
            }
            defer {
                if bgTaskID != .invalid {
                    Task { @MainActor in UIApplication.shared.endBackgroundTask(bgTaskID) }
                }
            }

            try? await Task.sleep(nanoseconds: AppConstants.Installation.selfInstallSuspendDelayNs)

            let handler = self.context.handler.installAppHandler
            guard await handler.isAppInForeground() else {
                self.debugLog("[InstallAppOperation] We are not in the foreground, let's not do anything")
                return
            }
            
            let delaySeconds = AppConstants.Installation.selfInstallSuspendDelayNs / 1_000_000_000
            self.debugLog("[InstallAppOperation] We are still installing after \(delaySeconds) seconds")
            
            await self.suspendToHomeScreen()

            // #if !os(tvOS)
            // let settings = await UNUserNotificationCenter.current().notificationSettings()
            // switch settings.authorizationStatus {
            //     case .authorized, .ephemeral, .provisional:
            //         self.verboseLog("[InstallAppOperation] Notifications are enabled")
            //
            //         let content = UNMutableNotificationContent()
            //         content.title = "Refreshing..."
            //         content.body = "Xix will automatically move to the homescreen to finish refreshing!"
            //         let notification = UNNotificationRequest(identifier: Bundle.Info.appbundleIdentifier + ".FinishRefreshNotification", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false))
            //         try? await UNUserNotificationCenter.current().add(notification)
            //         
            //         await self.suspendToHomeScreen()
            //
            //     default:
            //         self.verboseLog("[InstallAppOperation] Notifications are not enabled")
            //
            //         await withTaskGroup(of: Void.self) { group in
            //             group.addTask { await handler.requestBackgroundSuspension() }
            //             group.addTask { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            //             _ = await group.next()
            //             group.cancelAll()
            //         }
            //         await self.suspendToHomeScreen()
            //     }
            // #else
            // NotificationCenter.default.post(name: NSNotification.Name("TVTopShelfItemsDidChangeNotification"), object: nil)
            // await handler.requestBackgroundSuspension()
            // await self.suspendToHomeScreen()
            // #endif
        }
    }
    

}

/// 汇总各分片已传字节，进度连续推进（不等整片传完）。
final class OTAUploadProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var sentByIndex: [Int: Int64] = [:]
    private let totalBytes: Int64
    private let onFraction: (Double) -> Void

    init(totalBytes: Int64, onFraction: @escaping (Double) -> Void) {
        self.totalBytes = totalBytes
        self.onFraction = onFraction
    }

    func update(index: Int, sentBytes: Int64) {
        lock.lock()
        sentByIndex[index] = max(sentByIndex[index] ?? 0, sentBytes)
        let sent = sentByIndex.values.reduce(0, +)
        lock.unlock()
        guard totalBytes > 0 else { return }
        onFraction(min(1, Double(sent) / Double(totalBytes)))
    }
}

/// URLSession 上传字节回调。
final class OTAUploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: (Int64, Int64) -> Void

    init(onProgress: @escaping (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        onProgress(totalBytesSent, totalBytesExpectedToSend)
    }
}
