//
//  CreateIpaOperation.swift
//  SideStore
//
//  Created by Magesh K on 9/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

final class CreateIpaOperation: BasePipelineOperation<InstallAppOperationContext, URL?>, @unchecked Sendable {

    override func execute(parentProgress: Progress?) async throws -> URL? {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[CreateIpaOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[CreateIpaOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)

        // Xix 付费证书走 HTTPS OTA，必须打包 IPA 上传云端
        guard UserDefaults.standard.preferResignedIPA || UserDefaults.standard.isExportResignedAppEnabled || self.context.isXixPaidSigning else {
            debugLog("[CreateIpaOperation] Skipping: preferResignedIPA and isExportResignedAppEnabled are disabled")
            self.setProgress(100)
            return nil
        }

        guard let resignedAppBundle = self.context.resignedAppBundle else {
            throw OperationError.invalidParameters("CreateIpaOperation: context.resignedAppBundle is nil")
        }

        let appURL = resignedAppBundle.fileURL
        debugLog("[CreateIpaOperation] Packaging app bundle at \(appURL.path)...")
        self.setProgress(30)

        // 付费 OTA：打包的同时并行向云端拿上传地址（估算大小在
        // 单文件上限内才预取），打包完就能直接传，不再串行等往返。
        if self.context.isXixPaidSigning, self.context.xixOTASignTask == nil {
            let estimatedSize = Self.directorySize(at: appURL)
            self.context.xixOTASignTask = InstallAppOperation.prefetchOTAUploadInfo(
                resignedAppBundle: resignedAppBundle, estimatedSize: estimatedSize)
        }

        // 最快压缩：.none 会把 37MB 胀到 80MB 撞云端上限；.fastest 体积接近标准压缩但打包快得多
        let ipaURL = try FileManager.default.zipAppBundle(at: appURL, compressionLevel: .fastest)
        self.context.ipaURL = ipaURL
        self.setProgress(100)
        debugLog("[CreateIpaOperation] Packaged IPA created at \(ipaURL.path)")
        return ipaURL
    }

    /// 应用目录总大小（未压缩，压缩后只会更小），作 OTA 预取估算。
    private static func directorySize(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values?.isDirectory != true {
                total += Int64(values?.fileSize ?? 0)
            }
            // 已超预取上限就不用数完，省时间
            if total > 44 * 1024 * 1024 { break }
        }
        return total
    }
}
