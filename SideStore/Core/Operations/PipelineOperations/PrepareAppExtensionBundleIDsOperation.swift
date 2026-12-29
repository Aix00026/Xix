//
//  PrepareAppExtensionBundleIDsOperation.swift
//  SideStore
//
//  Created by Magesh K on 01/08/26.
//  Copyright © 2026 AltStore. All rights reserved.
//

import Foundation

final class PrepareAppExtensionBundleIDsOperation: BasePipelineOperation<InstallAppOperationContext, Void>, @unchecked Sendable {
    override func execute(parentProgress: Progress?) async throws {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[PrepareAppExtensionBundleIDsOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[PrepareAppExtensionBundleIDsOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        if self.context.useMainProfile || self.context.isXixPaidSigning {
            if let appBundle = self.context.targetAppBundle, let _ = self.context.provisioningProfiles?[self.context.targetBundleIdentifier] ?? self.context.provisioningProfiles?[self.context.bundleIdentifier] ?? self.context.provisioningProfiles?.values.first {
                var appexBundleIds: [String: String] = [:]
                for appex in appBundle.appExtensions {
                    // 键必须是 Resign 查询用的更新后 ID，值同为更新后 ID；
                    // 旧代码以原扩展 ID 为键恒查不到，扩展被写成主包名。
                    let updated = XixPaidSigning.extensionBundleIdentifier(
                        originalExtensionBundleIdentifier: appex.bundleIdentifier,
                        originalAppBundleIdentifiers: [self.context.bundleIdentifier, appBundle.bundleIdentifier],
                        targetAppBundleIdentifier: self.context.targetBundleIdentifier)
                    appexBundleIds[updated] = updated
                }
                self.context.appexBundleIds = appexBundleIds
            }
        }
        self.setProgress(100)
    }
}
