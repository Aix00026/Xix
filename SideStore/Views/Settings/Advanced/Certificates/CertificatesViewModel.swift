//
//  CertificatesViewModel.swift
//  SideStore
//
//  Created by Magesh K on 2026-06-29.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign
import UIKit

struct PendingImport {
    let url: URL
    let filename: String
}

enum PrivateKeyImportError: LocalizedError {
    case isCertificate
    case invalidKey
    case conversionFailed
    
    var errorDescription: String? {
        switch self {
        case .isCertificate:    return "所选文件是证书，不是私钥。"
        case .invalidKey:       return "内容不是有效的私钥。"
        case .conversionFailed: return "私钥转换失败。"
        }
    }
}

class CertificatesViewModel: ObservableObject {
    @Published var certificates: [ALTX509Certificate] = []
    @Published var isLoading = false
    @Published var errorMessage: String? = nil {
        didSet { showErrorAlert = errorMessage != nil }
    }
    @Published var showErrorAlert = false
    @Published var activeSerialNumber: String? = nil
    @Published var alertMessage: String? = nil
    @Published var showAlert = false
    @Published var remoteSerials: Set<String> = []
    @Published var hasFetchedRemote: Bool = false
    @Published var shareURL: URL? = nil
    
    @Published var currentSort: SortOption   = .creationDate
    @Published var isAscending: Bool         = false
    @Published var currentGroup: GroupOption = .none
    
    @Published var isGlobalHideActive = false {
        didSet { revealedSerials.removeAll() }
    }
    @Published var isSectionHideActive = false {
        didSet { revealedSerials.removeAll() }
    }
    @Published var revealedSerials: Set<String> = []
    
    @Published var pendingImports: [PendingImport] = []
    @Published var currentImportIndex = 0
    @Published var showImportProgressSheet = false
    
    @Published var importSuccessCount = 0
    @Published var importFailedCount = 0
    @Published var failedImportsList: [String] = []
    
    @Published var importPasswordInput: String = ""
    @Published var importPasswordError: String?
    @Published var showPasswordPromptForImport: Bool = false
    @Published var showImportSummary: Bool = false
    @Published var showFailuresAlert: Bool = false
    
    var importSummaryMessage: String {
        "证书导入完成。\n成功：\(importSuccessCount)\n失败：\(importFailedCount)"
    }
    
    var failuresAlertMessage: String {
        failedImportsList.joined(separator: "\n")
    }
    
    var currentImportFilename: String {
        guard currentImportIndex < pendingImports.count else { return "" }
        return pendingImports[currentImportIndex].filename
    }
    
    /// 导入全程诊断日志：收到几个文件、每个类型、卡在哪一步、
    /// 错误原文。绝不静默失败，最后用原生弹窗整段给用户看。
    var importLog: [String] = []
    func logImport(_ line: String) { importLog.append(line) }
    static func errorText(_ error: Error) -> String
    {
        let ns = error as NSError
        return "\(error.localizedDescription)（\(ns.domain) \(ns.code)）"
    }
    /// 原生弹窗：SwiftUI 同一视图挂多个 .alert 会互相吞掉，
    /// #116 密码框/结果框都不出现就是这个原因，导入全走 UIKit。
    func presentImportAlert(title: String, message: String)
    {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let top = UIApplication.shared.topViewController() else { return }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .cancel))
            top.present(alert, animated: true)
        }
    }
    func presentPasswordPrompt(errorText: String? = nil)
    {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let top = UIApplication.shared.topViewController() else {
                self.logImport("密码框弹出失败：找不到顶层页面")
                self.presentImportAlert(title: "导入诊断", message: self.importLog.joined(separator: "\n"))
                return
            }
            let alert = UIAlertController(
                title: "输入证书密码",
                message: errorText ?? "输入密码解密证书文件。\n文件：\(self.currentImportFilename)",
                preferredStyle: .alert)
            alert.addTextField { field in
                field.isSecureTextEntry = true
                field.placeholder = "密码"
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                self.cancelImport()
            })
            alert.addAction(UIAlertAction(title: "导入", style: .default) { _ in
                self.importPasswordInput = alert.textFields?.first?.text ?? ""
                self.submitImportPassword()
            })
            top.present(alert, animated: true)
            self.logImport("已弹出密码框：\(self.currentImportFilename)")
        }
    }

    var lastUsedPassword = ""
    var importedSerialsThisBatch = [String: (hasPrivateKey: Bool, filename: String)]()
    var session: ALTAppleAPISession?
    var team: ALTTeam?
    
    var isPaidAccount: Bool {
        guard let team = self.team else { return false }
        return team.type != .free && team.type != .unknown
    }

    var availableCertificateTypes: [CertificateType] {
        CertificateType.allCases
    }
    
    var isActiveCertThirdParty: Bool {
        guard let activeCert = activeLocalCert,
              let data = activeCert.data,
              let team = self.team else { return false }
        
        let details = parseCertificate(derData: data)
        let subjectContainsTeam = details.subject.contains(team.identifier)
        let issuerContainsTeam = details.issuer.contains(team.identifier)
        
        return !subjectContainsTeam && !issuerContainsTeam
    }
    
    private var activeLocalCert: ALTCertificate? {
        CertificateManager.shared.activeCertificate?.certificate
    }
    
    func fetchActiveSerialNumber() {
        self.activeSerialNumber = activeLocalCert?.serialNumber
    }
    
    func loadLocalCertificates() -> [ALTX509Certificate] {
        return CertificateManager.shared.getAllLocalX509Certificates()
    }
    
    @discardableResult
    func saveLocalCertificate(_ cert: ALTCertificate, originalP12Data: Data? = nil, originalPassword: String? = nil) -> Bool {
        var cert = cert
        if let existing = self.certificates.first(where: { $0.serialNumber == cert.serialNumber }) {
            if cert.machineName == nil { cert.machineName = existing.machineName }
            if cert.machineIdentifier == nil { cert.machineIdentifier = existing.machineIdentifier }
            if cert.certificateType == nil { cert.certificateType = existing.certificateType }
            if cert.certificateTypeName == nil { cert.certificateTypeName = existing.certificateTypeName }
            if cert.certificateTypeId == nil { cert.certificateTypeId = existing.certificateTypeId }
            if cert.requesterEmail == nil { cert.requesterEmail = existing.requesterEmail }
            if cert.requesterFirstName == nil { cert.requesterFirstName = existing.requesterFirstName }
            if cert.requesterLastName == nil { cert.requesterLastName = existing.requesterLastName }
            if cert.displayName == nil { cert.displayName = existing.displayName }
            if cert.ownerName == nil { cert.ownerName = existing.ownerName }
            if cert.ownerId == nil { cert.ownerId = existing.ownerId }
            if cert.platform == nil { cert.platform = existing.platform }
            if cert.platformName == nil { cert.platformName = existing.platformName }
            if cert.isManaged == nil { cert.isManaged = existing.isManaged }
            if cert.status == nil { cert.status = existing.status }
            if cert.autoRotationEnabled == nil { cert.autoRotationEnabled = existing.autoRotationEnabled }
            if cert.requestedDate == nil { cert.requestedDate = existing.requestedDate }
            if cert.serialNumDecimal == nil { cert.serialNumDecimal = existing.serialNumDecimal }
            if cert.sourceEndpoint == nil { cert.sourceEndpoint = existing.sourceEndpoint }
        }
        return CertificateManager.shared.saveCertificate(cert, originalP12Data: originalP12Data, originalPassword: originalPassword)
    }
    
    func deleteLocalCertificate(serialNumber: String) {
        CertificateManager.shared.deleteCertificate(serialNumber: serialNumber)
    }
    
    func loadCertificates(presentingViewController: UIViewController?, isPullToRefresh: Bool = false, completion: (() -> Void)? = nil) {
        if !isPullToRefresh { self.isLoading = true }
        self.hasFetchedRemote = false
        self.errorMessage = nil
        self.fetchActiveSerialNumber()
        
        let localCerts = self.loadLocalCertificates()
        let activeCert = self.activeLocalCert?.x509
        
        // 内置/活动证书不进列表，只显示用户自己导入的本地证书
        self.certificates = localCerts
        
        Task { @MainActor in
            defer { self.isLoading = false; completion?() }
            guard AuthManager.shared.isAuthenticated else {
                if isPullToRefresh { self.errorMessage = OperationError.notAuthenticated.localizedDescription }
                return
            }
            do {
                self.session = try await AuthManager.shared.getAuthenticatedSession()
                self.team    = try? await AuthManager.shared.getAuthenticatedTeam()
                
                let remoteCerts = try await DeveloperPortalProxy.shared.fetchCertificates()
                var merged = [ALTX509Certificate]()
                var matchedRemoteSerials = Set<String>()
                
                for remoteCert in remoteCerts {
                    if let signable = CertificateManager.shared.getSignableCertificate(for: remoteCert.serialNumber) {
                        self.saveLocalCertificate(signable)
                    } else {
                        CertificateManager.shared.saveX509Certificate(remoteCert)
                    }
                    merged.append(remoteCert)
                    matchedRemoteSerials.insert(remoteCert.serialNumber)
                }
                for localCert in localCerts where !matchedRemoteSerials.contains(localCert.serialNumber) {
                    merged.append(localCert)
                }
                self.certificates  = merged
                self.remoteSerials = matchedRemoteSerials
                self.hasFetchedRemote = true
            } catch {
                if isPullToRefresh && !(error is CancellationError) {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
    
    func startBulkImport(urls: [URL], alreadyCopied: Bool = false) {
        if importLog.isEmpty || urls.count != pendingImports.count {
            // 新一批导入重新记日志（回调已先记收到文件时保留）。
            if !importLog.contains(where: { $0.hasPrefix("收到") }) { importLog = [] }
        }
        logImport("开始处理 \(urls.count) 个文件：\(urls.map { "\($0.lastPathComponent)[\($0.pathExtension.isEmpty ? "无扩展名" : $0.pathExtension)]" }.joined(separator: "、"))")
        // Xix: 支持 zip 证书包，自动解出 p12 + 描述文件 + 密码文件。
        // 先把选中的文件复制到本机临时目录再处理：文件选择器给的是
        // security-scoped 地址，弹密码框等异步步骤之后再读原地址
        // 经常读不到（点打开没反应/导入失败的常见原因）。
        var expanded: [URL] = []
        var expandErrors: [String] = []
        for url in urls {
            // zip 也先复制再解压：直接解 security-scoped 原地址，
            // 选择器消失后授权失效，解压必失败且以前不报原因。
            let copiedURL = alreadyCopied ? url : Self.copyToTemporary(url)
            if copiedURL == nil { logImport("\(url.lastPathComponent)：复制到临时目录失败，改读原地址") }
            let local = copiedURL ?? url
            if local.pathExtension.lowercased() == "zip" {
                let result = Self.expandCertificateZipDetailed(local)
                if let error = result.error {
                    expandErrors.append("\(url.lastPathComponent)：\(error)")
                    logImport("\(url.lastPathComponent)：zip 解压失败，\(error)")
                } else {
                    logImport("\(url.lastPathComponent)：zip 解出 \(result.files.count) 个文件：\(result.files.map(\.lastPathComponent).joined(separator: "、"))")
                    expanded.append(contentsOf: result.files)
                }
            } else {
                expanded.append(local)
            }
        }
        // 证书有密码时弹窗让用户自己输入，不自动读密码文件、不免手输。
        for url in expanded where ["txt", ""].contains(url.pathExtension.lowercased()) {
            let name = url.lastPathComponent.lowercased()
            if name.contains("密码") || name.contains("password") || name.contains("pass") {
                logImport("\(url.lastPathComponent)：密码文件不自动读取，导入时请自己输入密码")
            }
        }
        // 无扩展名 / .provisionprofile 也可能是描述文件（证书包里常见），
        // 先收进来，处理时按内容解析，解析不了再报失败，别直接丢掉
        // 通配那张只剩固定那张。
        let importable = expanded.filter {
            ["p12", "pfx", "pkcs12", "der", "cer", "crt", "pem", "mobileprovision", "provisionprofile", ""].contains($0.pathExtension.lowercased())
        }
        if importable.isEmpty {
            logImport("没有可导入文件，展开后共 \(expanded.count) 个：\(expanded.map(\.lastPathComponent).joined(separator: "、"))")
            presentImportAlert(title: "导入诊断", message: importLog.joined(separator: "\n"))
            return
        }
        logImport("可导入 \(importable.count) 个：\(importable.map(\.lastPathComponent).joined(separator: "、"))")
        self.pendingImports     = importable.map { PendingImport(url: $0, filename: $0.lastPathComponent) }
        self.currentImportIndex = 0
        self.importSuccessCount = 0
        self.importFailedCount  = 0
        self.failedImportsList  = []
        self.importedSerialsThisBatch = [:]
        processNextImport()
    }
    
    func processNextImport() {
        guard currentImportIndex < pendingImports.count else {
            self.pendingImports = []
            self.loadCertificates(presentingViewController: nil)
            showImportSummaryAlert()
            return
        }
        
        let pending = pendingImports[currentImportIndex]
        _ = pending.url.startAccessingSecurityScopedResource()
        defer { pending.url.stopAccessingSecurityScopedResource() }
        
        let certData: Data
        do {
            certData = try Data(contentsOf: pending.url)
            logImport("\(pending.filename)：读取成功，\(certData.count) 字节，类型 \(pending.url.pathExtension)")
        } catch {
            logImport("\(pending.filename)：文件读取失败，\(Self.errorText(error))")
            failedImportsList.append("\(pending.filename)：文件读不了（\(Self.errorText(error))）")
            importFailedCount += 1
            currentImportIndex += 1
            processNextImport()
            return
        }

        if ["mobileprovision", "provisionprofile", ""].contains(pending.url.pathExtension.lowercased()),
           (try? ALTProvisioningProfile(data: certData)) != nil {
            do {
                _ = try ProfileManager.shared.importProfile(data: certData)
                importSuccessCount += 1
                logImport("\(pending.filename)：描述文件导入成功")
            } catch {
                logImport("\(pending.filename)：描述文件导入失败，\(Self.errorText(error))")
                failedImportsList.append("\(pending.filename)：描述文件导入失败（\(Self.errorText(error))）")
                importFailedCount += 1
            }
            currentImportIndex += 1
            processNextImport()
            return
        }

        let isP12 = certData.isPKCS12
            || ["p12", "pfx", "pkcs12"].contains(pending.url.pathExtension.lowercased())
        if !isP12, let rawCert = ALTX509Certificate(data: certData) {
            if isDuplicate(cert: rawCert, importedSerials: importedSerialsThisBatch) {
                failedImportsList.append("\(pending.filename)：这张证书已经导入过了")
                importFailedCount += 1
            } else {
                CertificateManager.shared.saveX509Certificate(rawCert)
                recordSuccessfulImport(serial: rawCert.serialNumber, hasPrivateKey: false, filename: pending.filename)
            }
            currentImportIndex += 1
            processNextImport()
            return
        }
        
        if isP12 {
            do {
                let altCert = try ALTCertificate(p12Data: certData)
                if isDuplicate(cert: altCert, importedSerials: importedSerialsThisBatch) {
                    failedImportsList.append("\(pending.filename)：这张证书已经导入过了")
                    importFailedCount += 1
                } else {
                    if saveLocalCertificate(altCert, originalP12Data: certData, originalPassword: "") {
                        recordSuccessfulImport(serial: altCert.serialNumber, hasPrivateKey: true, filename: pending.filename)
                    } else {
                        failedImportsList.append("\(pending.filename)：保存到钥匙串失败")
                        importFailedCount += 1
                    }
                }
                currentImportIndex += 1
                processNextImport()
                return
            } catch ALTCertificateError.decryptionFailed {
                logImport("\(pending.filename)：p12 需要密码，准备弹密码框")
                importPasswordInput = ""
                presentPasswordPrompt()
                return
            } catch {
                logImport("\(pending.filename)：p12 解析失败，\(Self.errorText(error))")
                failedImportsList.append("\(pending.filename)：导入失败（\(Self.errorText(error))）")
                importFailedCount += 1
                currentImportIndex += 1
                processNextImport()
                return
            }
        }
        
        logImport("\(pending.filename)：不支持的类型，跳过")
        failedImportsList.append("\(pending.filename)：不支持这个文件，请选 p12、描述文件或证书 zip 包")
        importFailedCount += 1
        currentImportIndex += 1
        processNextImport()
    }
    
    func submitImportPassword() {
        guard currentImportIndex < pendingImports.count else { return }
        let pending  = pendingImports[currentImportIndex]
        
        _ = pending.url.startAccessingSecurityScopedResource()
        defer { pending.url.stopAccessingSecurityScopedResource() }

        guard let certData = try? Data(contentsOf: pending.url) else {
            failedImportsList.append("\(pending.filename)：文件读不了")
            importFailedCount += 1
            showPasswordPromptForImport = false
            currentImportIndex += 1
            processNextImport()
            return
        }
        
        do {
            let altCert = try ALTCertificate(p12Data: certData, password: importPasswordInput)
            if isDuplicate(cert: altCert, importedSerials: importedSerialsThisBatch) {
                failedImportsList.append("\(pending.filename)：这张证书已经导入过了")
                importFailedCount += 1
            } else {
                if saveLocalCertificate(altCert, originalP12Data: certData, originalPassword: importPasswordInput) {
                    recordSuccessfulImport(serial: altCert.serialNumber, hasPrivateKey: true, filename: pending.filename)
                } else {
                    failedImportsList.append("\(pending.filename)：保存到钥匙串失败")
                    importFailedCount += 1
                }
            }
            self.showPasswordPromptForImport = false
            currentImportIndex += 1
            processNextImport()
        } catch ALTCertificateError.decryptionFailed {
            logImport("\(pending.filename)：密码不正确，重新弹密码框")
            presentPasswordPrompt(errorText: "密码不正确，改一下再点导入。\n文件：\(pending.filename)")
        } catch {
            logImport("\(pending.filename)：密码导入失败，\(Self.errorText(error))")
            failedImportsList.append("\(pending.filename)：导入失败（\(Self.errorText(error))）")
            importFailedCount += 1
            currentImportIndex += 1
            processNextImport()
        }
    }
    
    func cancelImport() {
        self.showPasswordPromptForImport = false
        guard currentImportIndex < pendingImports.count else { return }
        let pending = pendingImports[currentImportIndex]
        failedImportsList.append("\(pending.filename)：没输密码，已跳过")
        importFailedCount += 1
        currentImportIndex += 1
        processNextImport()
    }
    
    private func showImportSummaryAlert() {
        // 学 Feather/Ksign 的证书配对：导入后自动选中能用的那张。
        // 证书包常有多张描述文件（通配 + 固定），优先自动切到通配：
        // 通配给每个应用派生唯一包名、多个共存不顶包、扩展保留；
        // 固定 ID 只能留一个应用还要剥扩展。当前已选通配就不动；
        // 没选或选的是固定、且有就绪通配时切过去，界面显示与实际
        // 签名用的那张一致，不让用户靠猜。
        let ready = XixPaidSigning.readyProfiles()
        let wildcards = ready.filter { XixPaidSigning.isWildcardProfile($0) }
        if let best = wildcards.sorted(by: {
            if $0.bundleIdentifier.count != $1.bundleIdentifier.count {
                return $0.bundleIdentifier.count > $1.bundleIdentifier.count
            }
            return $0.expirationDate > $1.expirationDate
        }).first {
            let current = XixPaidSigning.selectedProfileUUID
                .flatMap { ProfileManager.shared.getProfile(uuid: $0) }
            if current == nil || !XixPaidSigning.isWildcardProfile(current!) {
                XixPaidSigning.selectPaidProfile(best)
                logImport("已自动选中通配描述文件 \(best.bundleIdentifier)：随便签多个应用共存不顶包，扩展保留")
            }
        } else if !ready.isEmpty {
            logImport("提醒：导入的描述文件都是固定 ID，桌面同时只能留一个付费应用，签下一个顶上一个；有通配（带 .*）那张请一并导入")
        }
        logImport("导入结束：成功 \(importSuccessCount)，失败 \(importFailedCount)")
        presentImportAlert(title: "导入结果", message: importLog.joined(separator: "\n"))
    }

    /// 把 security-scoped 的选中文件复制到临时目录，返回副本地址。
    static func copyToTemporary(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("xix-import-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let copy = dest.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// 从密码 txt 里认出密码：支持「密码：xxx」「password: xxx」、
    /// 多行说明里带密码的行、整文件只有密码一行。
    static func parsePasswordText(_ text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for line in lines {
            let lower = line.lowercased()
            if lower.contains("密码") || lower.contains("password") || lower.contains("pass") {
                if let separator = line.firstIndex(where: { $0 == "：" || $0 == ":" || $0 == "=" }) {
                    let value = line[line.index(after: separator)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { return value }
                }
            }
        }
        // 没有标签时，取第一行不含空格的短文本当密码。
        if let first = lines.first, !first.contains(" "), first.count <= 64 {
            return first
        }
        return nil
    }

    /// 解压证书 zip 到临时目录，递归收集证书/描述文件/密码文件。
    /// 校验条目路径防 zip-slip，限制数量。
    static func expandCertificateZipDetailed(_ url: URL, depth: Int = 0) -> (files: [URL], error: String?) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("xix-cert-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try FileManager.default.unzipArchive(at: url, to: dest)
        } catch {
            return ([], "解压失败：\(error.localizedDescription)")
        }
        var results: [URL] = []
        let destPath = dest.standardizedFileURL.path
        if let enumerator = FileManager.default.enumerator(at: dest, includingPropertiesForKeys: nil) {
            for case let file as URL in enumerator {
                guard file.standardizedFileURL.path.hasPrefix(destPath) else { continue }
                if file.lastPathComponent.hasPrefix(".") { continue }
                results.append(file)
                if results.count >= 50 { break }
            }
        }
        // 证书包常有 zip 套 zip：内层 zip 再解一层，里面的描述文件
        // （尤其通配那张）不能漏。只递归一层、总数仍封顶 50。
        var expandedResults: [URL] = []
        for file in results {
            if depth < 2, file.pathExtension.lowercased() == "zip" {
                let inner = expandCertificateZipDetailed(file, depth: depth + 1)
                if inner.error == nil, !inner.files.isEmpty {
                    expandedResults.append(contentsOf: inner.files)
                    continue
                }
            }
            expandedResults.append(file)
            if expandedResults.count >= 50 { break }
        }
        return (Array(expandedResults.prefix(50)), nil)
    }

    static func expandCertificateZip(_ url: URL) -> [URL] {
        expandCertificateZipDetailed(url).files
    }
    
    func createCertificate(machineName: String, type: CertificateType = .development, presentingViewController: UIViewController?) {
        self.isLoading = true; self.errorMessage = nil
        Task { @MainActor in
            defer { self.isLoading = false }
            do {
                self.session = try await AuthManager.shared.getAuthenticatedSession()
                self.team    = try? await AuthManager.shared.getAuthenticatedTeam()
                
                let newCert = try await DeveloperPortalProxy.shared.createCertificate(machineName: machineName, type: type)
                self.saveLocalCertificate(newCert)
                self.alertMessage = "\(type.displayName) created successfully."
                self.showAlert    = true
                self.loadCertificates(presentingViewController: presentingViewController)
            } catch {
                if !(error is CancellationError) { self.errorMessage = error.localizedDescription }
            }
        }
    }
    
    func revokeCertificate(_ certificate: ALTX509Certificate, keepLocal: Bool = false, presentingViewController: UIViewController? = nil) {
        guard self.remoteSerials.contains(certificate.serialNumber) else {
            self.errorMessage = "This certificate is already revoked on Apple's servers."
            return
        }
        
        self.isLoading = true; self.errorMessage = nil
        Task { @MainActor in
            defer { self.isLoading = false }
            do {
                self.session = try await AuthManager.shared.getAuthenticatedSession()
                self.team    = try? await AuthManager.shared.getAuthenticatedTeam()
                
                let success = try await DeveloperPortalProxy.shared.revokeCertificate(certificate)
                if success {
                    self.remoteSerials.remove(certificate.serialNumber)
                    if !keepLocal {
                        self.deleteLocalCertificate(serialNumber: certificate.serialNumber)
                        self.certificates.removeAll { $0.serialNumber == certificate.serialNumber }
                        if self.activeSerialNumber == certificate.serialNumber {
                            CertificateManager.shared.clearActiveCertificate()
                            self.activeSerialNumber = nil
                        }
                        self.alertMessage = "Certificate revoked successfully."
                    } else {
                        self.alertMessage = "Certificate revoked on Apple's servers. Local copy preserved."
                    }
                    self.showAlert    = true
                    self.loadCertificates(presentingViewController: presentingViewController)
                } else {
                    self.errorMessage = "Failed to revoke certificate."
                }
            } catch {
                if !(error is CancellationError) { self.errorMessage = error.localizedDescription }
            }
        }
    }
    
    func deleteCertificate(_ certificate: ALTX509Certificate) {
        deleteLocalCertificate(serialNumber: certificate.serialNumber)
        self.certificates.removeAll { $0.serialNumber == certificate.serialNumber }
        if self.activeSerialNumber == certificate.serialNumber {
            CertificateManager.shared.clearActiveCertificate()
            self.activeSerialNumber = nil
        }
        self.alertMessage = "Certificate deleted locally."
        self.showAlert    = true
    }
    
    func makeCertificateActive(_ certificate: ALTX509Certificate) {
        guard let signable = self.getSignableCertificate(for: certificate.serialNumber) else {
            self.errorMessage = "Cannot activate certificate: private key missing."
            return
        }
        do {
            try CertificateManager.shared.setActiveCertificate(signable)
            self.fetchActiveSerialNumber()
            self.alertMessage = "Active signing certificate replaced successfully."
            self.showAlert    = true
        } catch {
            self.errorMessage = "Failed to activate certificate: \(error.localizedDescription)"
        }
    }

    func deactivateActiveCertificate() {
        CertificateManager.shared.clearActiveCertificate()
        self.activeSerialNumber = nil
        self.alertMessage = "Local certificate deactivated."
        self.showAlert    = true
    }
    
    func isCertificateLocallyCached(_ certificate: ALTX509Certificate) -> Bool {
        return CertificateManager.shared.isCertificateLocallyCached(serialNumber: certificate.serialNumber)
    }


    func getSigningCertificate(for installedApp: InstalledAppProtocol) -> ALTX509Certificate? {
        CertificateManager.shared.getSigningCertificate(for: installedApp)
    }
    
    func getLocalX509Certificate(serialNumber: String) -> ALTX509Certificate? {
        CertificateManager.shared.getLocalX509Certificate(serialNumber: serialNumber)
    }

    func getSignableCertificate(for serialNumber: String) -> ALTCertificate? {
        CertificateManager.shared.getSignableCertificate(for: serialNumber)
    }

    func loadAllSignableLocalCertificates() -> [ALTCertificate] {
        CertificateManager.shared.getAllLocalCertificates()
    }

    func hasPrivateKey(for cert: ALTX509Certificate) -> Bool {
        CertificateManager.shared.getSignableCertificate(for: cert.serialNumber) != nil
    }
    
    func sortCertificates(_ certs: [ALTX509Certificate]) -> [ALTX509Certificate] {
        switch currentSort {
        case .creationDate: return certs.sorted { isAscending ? $0.creationDate < $1.creationDate : $0.creationDate > $1.creationDate }
        case .expiryDate:   return certs.sorted { isAscending ? $0.expiryDate < $1.expiryDate : $0.expiryDate > $1.expiryDate }
        case .name:
            return certs.sorted {
                let cmp = ($0.machineName ?? $0.name).localizedCaseInsensitiveCompare($1.machineName ?? $1.name)
                return isAscending ? cmp == .orderedAscending : cmp == .orderedDescending
            }
        case .keys:
            return certs.sorted {
                let v0 = self.hasPrivateKey(for: $0) ? 1 : 0
                let v1 = self.hasPrivateKey(for: $1) ? 1 : 0
                return isAscending ? v0 < v1 : v0 > v1
            }
        case .type:
            return certs.sorted {
                let t0 = $0.certificateType ?? getBriefInfo(for: $0.data)?.type ?? $0.name
                let t1 = $1.certificateType ?? getBriefInfo(for: $1.data)?.type ?? $1.name
                let cmp = t0.localizedCaseInsensitiveCompare(t1)
                return isAscending ? cmp == .orderedAscending : cmp == .orderedDescending
            }
        }
    }
    
    var groupedCertificatesList: [GroupedCertificates] {
        let sorted = sortCertificates(certificates)
        switch currentGroup {
        case .none:
            return [GroupedCertificates(name: "Certificates", certificates: sorted)]
        case .keys:
            let withKeys    = sorted.filter { self.hasPrivateKey(for: $0) }
            let withoutKeys = sorted.filter { !self.hasPrivateKey(for: $0) }
            var groups = [GroupedCertificates]()
            if !withKeys.isEmpty    { groups.append(GroupedCertificates(name: "Public + Private Keys", certificates: withKeys)) }
            if !withoutKeys.isEmpty { groups.append(GroupedCertificates(name: "Public Keys Only",      certificates: withoutKeys)) }
            return groups
        case .name:
            let grouped = Dictionary(grouping: sorted) { cert -> String in
                return cert.machineName.flatMap { $0.first.map { String($0).uppercased() } }
                    ?? cert.name.first.map { String($0).uppercased() }
                    ?? "#"
            }
            return grouped.keys.sorted().map { GroupedCertificates(name: $0, certificates: grouped[$0] ?? []) }
        case .type:
            let grouped = Dictionary(grouping: sorted) { cert -> String in
                cert.certificateType ?? getBriefInfo(for: cert.data)?.type ?? "Other"
            }
            return grouped.keys.sorted().map { GroupedCertificates(name: $0, certificates: grouped[$0] ?? []) }
        case .creationDate:
            let grouped = Dictionary(grouping: sorted) { cert -> String in
                let year = Calendar.current.component(.year, from: cert.creationDate)
                return year > 1970 ? "Created in \(year)" : "Created (Unknown Date)"
            }
            return grouped.keys.sorted(by: >).map { GroupedCertificates(name: $0, certificates: grouped[$0] ?? []) }
        case .expiryDate:
            let grouped = Dictionary(grouping: sorted) { cert -> String in
                let year = Calendar.current.component(.year, from: cert.expiryDate)
                return year > 1970 ? "Expires in \(year)" : "Expires (Unknown Date)"
            }
            return grouped.keys.sorted(by: <).map { GroupedCertificates(name: $0, certificates: grouped[$0] ?? []) }
        }
    }
    
    func maskPartially(_ string: String) -> String {
        guard string.count > 8 else { return "••••••••" }
        return "\(string.prefix(4))••••••••\(string.suffix(4))"
    }
    
    func displayActiveSerial(_ activeSerial: String) -> String {
        if isActiveSerialMasked(activeSerial) {
            if isGlobalHideActive { return "••••••••••••••••" }
            return maskPartially(activeSerial)
        }
        return activeSerial
    }
    
    func isSerialMasked(for cert: ALTX509Certificate) -> Bool {
        let isRevealed      = revealedSerials.contains(cert.serialNumber)
        let isSectionHidden = isSectionHideActive
        if isGlobalHideActive || isSectionHidden {
            return !isRevealed
        } else {
            return isRevealed
        }
    }
    
    func isActiveSerialMasked(_ activeSerial: String) -> Bool {
        let isRevealed = revealedSerials.contains("active_" + activeSerial)
        if isGlobalHideActive || isSectionHideActive {
            return !isRevealed
        } else {
            return isRevealed
        }
    }
    
    func displaySerial(for cert: ALTX509Certificate) -> String {
        if isSerialMasked(for: cert) {
            if isGlobalHideActive { return "••••••••••••••••" }
            return maskPartially(cert.serialNumber)
        }
        return cert.serialNumber
    }
    
    func displayIdentifier(for cert: ALTX509Certificate) -> String? {
        guard let ident = cert.identifier else { return nil }
        if isSerialMasked(for: cert) { return "••••••••••" }
        return ident
    }
    
    func displayRequester(for cert: ALTX509Certificate) -> String? {
        guard let req = cert.requesterEmail, !req.isEmpty else { return nil }
        if isSerialMasked(for: cert) { return "••••••••••" }
        return req
    }
    
    func displayCreatedBy(for cert: ALTX509Certificate) -> String? {
        guard let name = cert.requesterFirstName, !name.isEmpty else { return nil }
        if isSerialMasked(for: cert) { return "••••••••••" }
        return name
    }
    
    func displayCertificateTypeName(for cert: ALTX509Certificate) -> String? {
        guard let typeName = cert.certificateTypeName, !typeName.isEmpty else { return nil }
        if isSerialMasked(for: cert) { return "••••••••••" }
        return typeName
    }
    
    func displayBriefType(for brief: CertificateBriefInfo, cert: ALTX509Certificate) -> String {
        if isSerialMasked(for: cert) { return "••••••••••" }
        if let type = cert.certificateType { return type }
        return brief.type
    }
    
    func displayBriefValidity(for brief: CertificateBriefInfo, cert: ALTX509Certificate) -> String {
        if isSerialMasked(for: cert) { return "••••••••••" }
        return "\(brief.validFrom) - \(brief.validUntil)"
    }
    
    private func derToPEM(derData: Data) -> Data? {
        let base64    = derData.base64EncodedString(options: [.lineLength64Characters])
        let pemString = "-----BEGIN PRIVATE KEY-----\n\(base64)\n-----END PRIVATE KEY-----"
        return pemString.data(using: .utf8)
    }
    
    func validateAndFormatPrivateKey(data: Data) throws -> Data {
        if let _ = SecCertificateCreateWithData(nil, data as CFData) { throw PrivateKeyImportError.isCertificate }
        var error: Unmanaged<CFError>?
        let rsaAttr: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        if let _ = SecKeyCreateWithData(data as CFData, rsaAttr as CFDictionary, &error) {
            guard let pem = derToPEM(derData: data) else { throw PrivateKeyImportError.conversionFailed }
            return pem
        }
        let ecAttr: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeEC, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        if let _ = SecKeyCreateWithData(data as CFData, ecAttr as CFDictionary, nil) {
            guard let pem = derToPEM(derData: data) else { throw PrivateKeyImportError.conversionFailed }
            return pem
        }
        if let pemString = String(data: data, encoding: .utf8) {
            let clean = pemString.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasBegin = clean.contains("-----BEGIN PRIVATE KEY-----")    || clean.contains("-----BEGIN RSA PRIVATE KEY-----")
                        || clean.contains("-----BEGIN EC PRIVATE KEY-----") || clean.contains("-----BEGIN DSA PRIVATE KEY-----")
            let hasEnd   = clean.contains("-----END PRIVATE KEY-----")      || clean.contains("-----END RSA PRIVATE KEY-----")
                        || clean.contains("-----END EC PRIVATE KEY-----")   || clean.contains("-----END DSA PRIVATE KEY-----")
            if hasBegin && hasEnd { return data }
        }
        throw PrivateKeyImportError.invalidKey
    }
    
    func importPrivateKey(data: Data, for cert: ALTX509Certificate) {
        do {
            let key = try validateAndFormatPrivateKey(data: data)
            let signable = ALTCertificate(x509: cert, privateKey: key)
            saveLocalCertificate(signable)
            self.loadCertificates(presentingViewController: nil)
            self.alertMessage = "Successfully added private key to certificate \(cert.name)."
            self.showAlert    = true
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }
    
    func clearPrivateKey(for cert: ALTX509Certificate) {
        CertificateManager.shared.saveX509Certificate(cert, replacingPrivateKey: true)
        self.loadCertificates(presentingViewController: nil)
        self.alertMessage = "Successfully removed private key from certificate \(cert.name)."
        self.showAlert    = true
    }
    
    private func recordSuccessfulImport(serial: String, hasPrivateKey: Bool, filename: String) {
        if let previous = importedSerialsThisBatch[serial] {
            importSuccessCount -= 1
            importFailedCount += 1
            failedImportsList.append("\(previous.filename): Duplicate certificate (already imported).")
        }
        importedSerialsThisBatch[serial] = (hasPrivateKey, filename)
        importSuccessCount += 1
    }
    
    private func isDuplicate(cert: ALTCertificate, importedSerials: [String: (hasPrivateKey: Bool, filename: String)]) -> Bool {
        if importedSerials[cert.serialNumber] != nil {
            return true
        }
        if self.certificates.contains(where: { $0.serialNumber == cert.serialNumber }) {
            return true
        }
        return false
    }

    private func isDuplicate(cert: ALTX509Certificate, importedSerials: [String: (hasPrivateKey: Bool, filename: String)]) -> Bool {
        if let imported = importedSerials[cert.serialNumber], imported.hasPrivateKey {
            return true
        }
        if self.certificates.contains(where: { $0.serialNumber == cert.serialNumber }) {
            return true
        }
        return false
    }
}
