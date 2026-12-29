//
//  PairingFileManager.swift
//  SideStore
//
//  Created by Magesh K on 17/06/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers
import MinimuxerCommon

public struct PairingFileMetadata: Sendable {
    public let exists: Bool
    public let size: Int64
    public let creationDate: Date?
    public let modificationDate: Date?
}

final class PairingFileManager: NSObject {
    static let shared = PairingFileManager()

    static var supportedContentTypes: [UTType] {
        var types = AppConstants.Pairing.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        types.append(contentsOf: [.propertyList, .xml])
        return types
    }

    var activeProtocol: PairingProtocol {
        let runtime = minimuxerPairingProtocol()
        if runtime != .unknown { return runtime }
        // minimuxer 还没启动时运行时协议是 unknown，但配对文件已经
        // 在磁盘上：按真实文件推导，不能显示「未知」。
        if let preferred = preferredProtocol, hasPairingFile(for: preferred) {
            return preferred
        }
        if let persisted = persistedActiveProtocol, hasPairingFile(for: persisted) {
            return persisted
        }
        if hasPairingFile(for: .rppairing) { return .rppairing }
        if hasPairingFile(for: .lockdown) { return .lockdown }
        return .unknown
    }

    /// 优先方式没单独设置时，默认就是当前正在用的方式。
    var effectivePreferredProtocol: PairingProtocol? {
        if let preferred = preferredProtocol, hasPairingFile(for: preferred) {
            return preferred
        }
        let active = activeProtocol
        return active == .unknown ? nil : active
    }

    /// 电脑配对文件里直接带 UDID；无线配对文件不带，要运行时取。
    func lockdownUDID() -> String? {
        guard let content = fetchPairingFile(for: .lockdown),
              let parsed = try? parse(content: content, preferred: .lockdown),
              let lockdown = parsed as? LockdownPairingFile,
              !lockdown.udid.isEmpty else { return nil }
        return lockdown.udid
    }

    var persistedActiveProtocol: PairingProtocol? {
        get { UserDefaults.standard.activePairingProtocol }
        set { UserDefaults.standard.activePairingProtocol = newValue }
    }

    var preferredProtocol: PairingProtocol? {
        get { UserDefaults.standard.preferredPairingProtocol }
        set { UserDefaults.standard.preferredPairingProtocol = newValue }
    }

    nonisolated func pairingFileURL(for mode: PairingProtocol) -> URL {
        let fileName = mode == .rppairing ? AppConstants.Pairing.remotePairingFileName : AppConstants.Pairing.lockdownPairingFileName
        return FileManager.default.documentsDirectory.appendingPathComponent(fileName)
    }

    /// Pairing files written under a legacy (non-canonical) name.
    ///
    /// Wireless pairing writes the file under a device-derived name
    /// (`<name>_<model>_rp.plist`, or `rp_pairing_file.plist` when the
    /// device has no name), while everything else reads the fixed
    /// `PairingFile_RemoteRP.plist` name — so a wirelessly-paired file was
    /// invisible to the management view and to boot. The legacy Lockdown
    /// name is `ALTPairingFile.mobiledevicepairing`. Needs proper testing
    /// on device.
    nonisolated func legacyPairingFileURLs(for mode: PairingProtocol) -> [URL] {
        let fm = FileManager.default
        let docs = fm.documentsDirectory
        switch mode {
        case .rppairing:
            let canonical = pairingFileURL(for: mode).lastPathComponent
            let names = (try? fm.contentsOfDirectory(atPath: docs.path)) ?? []
            return names
                .filter { $0 != canonical && ($0.hasSuffix(MinimuxerConstants.rpPairingFileSuffix) || $0 == MinimuxerConstants.defaultRPPairingFileName) }
                .map { docs.appendingPathComponent($0) }
        case .lockdown:
            let legacy = docs.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName)
            return fm.fileExists(atPath: legacy.path) ? [legacy] : []
        case .unknown:
            return []
        }
    }

    /// The most recently modified legacy pairing file for `mode`, if any.
    nonisolated func legacyPairingFileURL(for mode: PairingProtocol) -> URL? {
        let fm = FileManager.default
        return legacyPairingFileURLs(for: mode).max { lhs, rhs in
            let lhsDate = (try? fm.attributesOfItem(atPath: lhs.path)[.modificationDate] as? Date) ?? .distantPast
            let rhsDate = (try? fm.attributesOfItem(atPath: rhs.path)[.modificationDate] as? Date) ?? .distantPast
            return lhsDate < rhsDate
        }
    }

    /// The canonical URL for `mode`, migrating a legacy-named file into
    /// place first. If the copy fails, the legacy URL itself is returned so
    /// the file stays usable.
    nonisolated func effectivePairingFileURL(for mode: PairingProtocol) -> URL {
        let canonical = pairingFileURL(for: mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: canonical.path) { return canonical }
        guard let legacy = legacyPairingFileURL(for: mode) else { return canonical }
        do {
            try fm.copyItem(at: legacy, to: canonical)
            debugLog("[PairingFile] Migrated legacy \(mode.rawValue) pairing file to canonical name: \(legacy.lastPathComponent)")
        } catch {
            debugLog("[PairingFile] Failed to migrate legacy pairing file \(legacy.path): \(error)")
            return legacy
        }
        return canonical
    }

    nonisolated func hasPairingFile(for mode: PairingProtocol) -> Bool {
        return FileManager.default.fileExists(atPath: effectivePairingFileURL(for: mode).path)
    }

    nonisolated func hasPairingFile() -> Bool {
        guard !UserDefaults.standard.isPairingReset else { return false }
        if let target = preferredProtocol, hasPairingFile(for: target) {
            return true
        }
        if let mode = persistedActiveProtocol, hasPairingFile(for: mode) {
            return true
        }
        // Fallback: a pairing file exists on disk but no protocol preference
        // was ever recorded (e.g. written by wireless pairing before the
        // import step existed). Report it instead of "not paired".
        return hasPairingFile(for: .rppairing) || hasPairingFile(for: .lockdown)
    }

    nonisolated func metadata(for mode: PairingProtocol) -> PairingFileMetadata {
        let fileURL = effectivePairingFileURL(for: mode)
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            return PairingFileMetadata(exists: false, size: 0, creationDate: nil, modificationDate: nil)
        }
        let attrs = (try? fm.attributesOfItem(atPath: path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let creation = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date)
        let mod = attrs[.modificationDate] as? Date
        return PairingFileMetadata(exists: true, size: size, creationDate: creation, modificationDate: mod)
    }

    nonisolated func fetchPairingFile(for mode: PairingProtocol) -> String? {
        let fileURL = effectivePairingFileURL(for: mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path),
           let contents = try? String(contentsOf: fileURL), !contents.isEmpty 
        {
            return contents
        }
        return nil
    }

    nonisolated func fetchPairingFile(preferred: PairingProtocol? = nil) -> String? {
        guard !UserDefaults.standard.isPairingReset else { return nil }
        let targetPreferred = preferred ?? preferredProtocol
        if let targetPreferred, let contents = fetchPairingFile(for: targetPreferred) {
            return contents
        }
        if let persisted = persistedActiveProtocol, let contents = fetchPairingFile(for: persisted) {
            return contents
        }
        // Fallback: return any on-disk pairing file so boot can start
        // minimuxer even when no protocol preference was recorded.
        return fetchPairingFile(for: .rppairing) ?? fetchPairingFile(for: .lockdown)
    }
    
    @discardableResult
    nonisolated func parse(content: String, preferred: PairingProtocol? = nil) throws -> any PairingFile {
        try PairingFileParser.parse(content: content, preferred: preferred)
    }

    @discardableResult
    func savePairingFile(contents: String, preferred: PairingProtocol? = nil) throws -> any PairingFile {
        let parsed = try parse(content: contents, preferred: preferred)
        let destinationURL = pairingFileURL(for: parsed.mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try? fm.removeItem(at: destinationURL)
        }
        try contents.write(to: destinationURL, atomically: true, encoding: .utf8)
        debugLog("[PairingFile] Saved \(parsed.mode.rawValue) pairing file to: \(destinationURL.path)")
        UserDefaults.standard.isPairingReset = false
        return parsed
    }

    func inspectPairingFile(from url: URL) throws -> (content: String, file: any PairingFile) {
        let isSecured = url.startAccessingSecurityScopedResource()
        defer {
            if isSecured {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try Data(contentsOf: url)
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let parsed = try parse(content: content, preferred: nil)
        return (content, parsed)
    }

    func importPairingFile(from url: URL, preferred: PairingProtocol? = nil) throws {
        let (content, _) = try inspectPairingFile(from: url)
        let parsed = try savePairingFile(contents: content, preferred: preferred)
        persistedActiveProtocol = parsed.mode
    }

    /// 统一取设备号：钥匙串缓存 → 电脑配对文件 → 已保存设备 ID →
    /// 运行时向设备取（15 秒超时）。已配对但运行时取不到时报真实
    /// 原因，不再误报「先配对」（#115 设备页/水晶球/激活同源问题）。
    func resolveUDID() async throws -> String {
        if let cached = Keychain.shared.deviceUDID, !cached.isEmpty {
            return cached
        }
        if let lockdown = lockdownUDID() {
            Keychain.shared.deviceUDID = lockdown
            return lockdown
        }
        if let saved = XixDeviceIDStore.deviceID, !saved.isEmpty {
            return saved
        }
        let paired = hasPairingFile(for: .rppairing) || hasPairingFile(for: .lockdown)
        // 诊断链：每一步结果都记下来，失败时整段显示，定位卡在哪。
        var steps: [String] = []
        steps.append("钥匙串缓存：无")
        steps.append("电脑配对文件：\(hasPairingFile(for: .lockdown) ? "有（不带设备号或解析不到）" : "无")")
        steps.append("无线配对文件：\(hasPairingFile(for: .rppairing) ? "有" : "无")")
        steps.append("已保存设备 ID：无")
        var lastError: Error?
        for attempt in 1...3 {
            do {
                let udid = try await withThrowingTaskGroup(of: String.self) { group in
                    group.addTask { try await safeFetchUDID() }
                    group.addTask {
                        try await Task.sleep(nanoseconds: 15_000_000_000)
                        throw OperationError.unknownUDID(reason: "读取设备号超时（15 秒）")
                    }
                    guard let first = try await group.next() else {
                        throw OperationError.unknownUDID(reason: "读取设备号失败")
                    }
                    group.cancelAll()
                    return first
                }
                Keychain.shared.deviceUDID = udid
                XixDeviceIDStore.deviceID = udid
                return udid
            } catch {
                lastError = error
                let ns = error as NSError
                steps.append("运行时读取第 \(attempt) 次：失败（\(ns.domain) \(ns.code)）\(error.localizedDescription)")
                if attempt < 3 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
        let detail = steps.joined(separator: "\n")
        if paired {
            throw OperationError.unknownUDID(
                reason: "已配对，但设备号没读出来。\n\(detail)\n去「我的 → 设备」点无线配对重新连接后再试。")
        }
        throw OperationError.unknownUDID(
            reason: "先配对设备。配对在「我的 → 设备」里。\n\(detail)")
    }

    func deletePairingFile(for mode: PairingProtocol) {
        let fileURL = pairingFileURL(for: mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            try? fm.removeItem(at: fileURL)
            debugLog("[PairingFile] Deleted \(mode.rawValue) pairing file: \(fileURL.path)")
        }
        // Remove legacy-named files too, or the next existence check would
        // migrate one back into place and resurrect the deleted state.
        for legacy in legacyPairingFileURLs(for: mode) {
            try? fm.removeItem(at: legacy)
        }
        if mode == persistedActiveProtocol {
            persistedActiveProtocol = nil
        }
    }

    func resetAllPairingFiles() {
        let fm = FileManager.default
        let files = [
            AppConstants.Pairing.lockdownPairingFileName,
            AppConstants.Pairing.remotePairingFileName,
            AppConstants.Pairing.legacyPairingFileName
        ]
        for name in files {
            let path = fm.documentsDirectory.appendingPathComponent(name)
            if fm.fileExists(atPath: path.path) {
                try? fm.removeItem(at: path)
            }
        }
        for legacy in legacyPairingFileURLs(for: .rppairing) + legacyPairingFileURLs(for: .lockdown) {
            try? fm.removeItem(at: legacy)
        }
        UserDefaults.standard.isPairingReset = true
        persistedActiveProtocol = nil
        debugLog("[PairingFile] Reset all pairing files.")
    }
}
