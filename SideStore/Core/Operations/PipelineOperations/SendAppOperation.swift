//
//  SendAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 6/7/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import Network
import SideSign

final class SendAppOperation: BasePipelineOperation<InstallAppOperationContext, ALTApplication>, @unchecked Sendable {
    
    override func execute(parentProgress: Progress?) async throws -> ALTApplication {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[SendAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[SendAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)

        guard let resignedAppBundle = self.context.resignedAppBundle else {
            throw OperationError.invalidParameters("SendAppOperation.main: self.resignedAppBundle is nil")
        }

        // Xix 付费证书：安装走 InstallAppOperation 的 OTA 系统弹窗，
        // 这里绝不能先走 AFC 隧道写入——之前付费安装报 VPN/隧道错
        // 就是卡在这一步，OTA 根本没机会执行。
        if self.context.isXixPaidSigning || self.context.overrideProvisioningProfile != nil {
            debugLog("[SendAppOperation] Xix paid signing: skip AFC tunnel, OTA install next")
            self.setProgress(100)
            return resignedAppBundle
        }

        let bundleIdentifier = self.context.targetBundleIdentifier
        let appURL = resignedAppBundle.fileURL
        verboseLog("[SendAppOperation] AFC App Bundle `fileURL`: \(appURL.absoluteString)")

        do {
            await CellularRefreshManager.shared.turnOffDataIfNeeded()
            
            if UserDefaults.standard.preferResignedIPA, let ipaURL = self.context.ipaURL {
                debugLog("[SendAppOperation] Sending IPA at \(ipaURL.path) via AFC...")
                let rawBytes = try Data(contentsOf: ipaURL, options: .mappedIfSafe)
                try await sendIpaAfc(bundleIdentifier, rawBytes)
            } else {
                debugLog("[SendAppOperation] Sending App Bundle at \(appURL.path) via AFC...")
                try await sendAppBundleAfc(bundleIdentifier, at: appURL)
            }
            self.setProgress(100)
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()

            debugLog("[SendAppOperation] Failed to send app at \(self.context.ipaURL?.path ?? appURL.path): \(error)")
            let size = (try? FileManager.default.attributesOfItem(atPath: (self.context.ipaURL ?? appURL).path)[.size] as? NSNumber)?.int64Value ?? 0
            throw OperationError.invalidParameters("安装写入失败（AFC）：\(error.localizedDescription)。包名 \(bundleIdentifier)，大小 \(size / 1024 / 1024)MB。请确认已配对、回环隧道已开启、手机未锁屏，再重试；仍失败把这段截图发来。")
        }
        return resignedAppBundle
    }
}
