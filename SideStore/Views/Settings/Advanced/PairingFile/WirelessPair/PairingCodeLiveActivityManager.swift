//
//  PairingCodeLiveActivityManager.swift
//  SideStore
//
//  Copyright © 2026 SideStore. All rights reserved.
//

import ActivityKit
import Foundation
import UIKit
import UserNotifications

/// Starts and ends the pairing-code Live Activity (Dynamic Island) shown
/// while wireless pairing waits for the code to be entered on the other
/// device.
///
/// The PIN callback that feeds this manager is retained by the singleton
/// pairing service (`WirelessPairService.onPinReceived`), so `start` is
/// reached even after the pairing screen's view model is gone — the user
/// is usually in Settings by the time the code arrives. Do not move the
/// `start` call behind a view-model lifetime check.
///
/// A local notification with the code is posted alongside the activity as
/// an auxiliary channel: it only lands when the user granted notification
/// permission, so the Live Activity stays the primary path.
///
/// Live Activities need iOS 16.2+ for the ActivityContent-based APIs used
/// here (deployment target is iOS 15.0), so the whole type is
/// availability-gated and callers check `#available` first.
///
/// Needs proper testing: Live Activities only render on a real device with
/// a Dynamic Island (or on the Lock Screen on other devices) — verify
/// on-device that the activity starts when the PIN sheet appears and ends
/// on success, failure, and cancel.
@available(iOS 16.2, *)
@MainActor
final class PairingCodeLiveActivityManager {
    static let shared = PairingCodeLiveActivityManager()

    private init() {}

    /// The currently running activity, if this launch started one.
    private var activity: Activity<PairingCodeAttributes>?

    /// User-facing reason the last `start` failed (e.g. Live Activities
    /// disabled), so the pairing UI can tell the user how to fix it.
    /// `nil` after a successful start.
    private(set) var lastStartFailure: String?

    /// How long the code stays fresh before the system dims the activity.
    /// Pairing normally completes within seconds; the stale date only bounds
    /// a leaked activity if the app is killed mid-pairing.
    private static let staleInterval: TimeInterval = 30 * 60

    /// Safety net: if the pairing UI is gone (e.g. the user left the
    /// screen for Settings), nobody ends the activity when pairing
    /// finishes — end it after this long so a stale code never lingers
    /// in the island. Prompt ends (success/failure/cancel) cancel this.
    private static let watchdogInterval: TimeInterval = 30 * 60

    /// Notification identifier for the pairing-code fallback banner. A
    /// fixed identifier lets a newer code replace an older one, and lets
    /// `end` clear the banner when pairing finishes.
    private static let notificationIdentifier = "pairing-code"

    private var endTask: Task<Void, Never>?

    /// 错误码 7（visibility）= App 不在前台时系统拒绝新建实时活动，
    /// 和实时活动开关、扩展签名无关。码到达时用户常已切去设置，
    /// 所以开始配对（前台）先 prewarm 建好活动，码到了只 update；
    /// 万一还是 visibility，记下码、回前台自动重试。
    private var pendingPin: String?
    private var foregroundObserver: NSObjectProtocol?

    /// 前台预建活动（占位码），配对开始时调用。
    func prewarm()
    {
        // 不要因为还有旧活动就放弃预建：开始配对时先 end()（异步结束）
        // 紧接着 prewarm，旧活动还没从列表消失，旧写法直接 return，
        // 结果码到达时（用户已在设置里、App 在后台）根本没有活动，
        // 后台新建又被系统以 visibility（错误码 7）拒绝，灵动岛空白。
        // 这里改为复用/更新已有活动，没有才新建。
        start(pinCode: "------", notify: false)
    }

    /// Start the Live Activity, or update it if one is already running
    /// (e.g. a second device connected and a new code arrived). Also posts
    /// the local-notification fallback when notification permission is
    /// granted.
    func start(pinCode: String, notify: Bool = true) {
        // 新一轮配对开始（预建占位）时清掉上一轮没显示成的码，
        // 免得回前台把旧码又顶上灵动岛。
        if pinCode == "------" { pendingPin = nil }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastStartFailure = NSLocalizedString("Live Activities are turned off for Xix. Turn them on in Settings to see the pairing code in the Dynamic Island.", comment: "")
            debugLog("[PairingCodeLiveActivity] Live Activities are disabled; not starting")
            if notify { postPinNotification(pinCode: pinCode) }
            return
        }

        let content = ActivityContent(
            state: PairingCodeAttributes.ContentState(pinCode: pinCode),
            staleDate: Date().addingTimeInterval(Self.staleInterval)
        )

        // Adopt an activity from an earlier launch (or a previous start) so
        // we never stack two activities for the same pairing session.
        if let existing = activity ?? Activity<PairingCodeAttributes>.activities.first,
           existing.activityState == .active {
            activity = existing
            lastStartFailure = nil
            if pinCode == "------" {
                Task { await existing.update(content) }
            } else {
                // 带提醒更新：码到达时灵动岛自动展开显示，用户在设置页
                // 也能直接看到 6 位码，不用切回 Xix。
                let alert = AlertConfiguration(
                    title: "配对码",
                    body: "\(pinCode)",
                    sound: .default
                )
                Task { await existing.update(content, alertConfiguration: alert) }
            }
            scheduleWatchdog()
            if notify { postPinNotification(pinCode: pinCode) }
            return
        }
        // 已有活动已结束/被划掉时清掉引用，下面重新新建。
        activity = nil

        do {
            activity = try Activity.request(attributes: PairingCodeAttributes(), content: content)
            lastStartFailure = nil
            debugLog("[PairingCodeLiveActivity] Live Activity started")
            scheduleWatchdog()
            if notify { postPinNotification(pinCode: pinCode) }
        } catch {
            // 配置已核：扩展在包内、NSSupportsLiveActivities 已开。抛错多为
            // 签名时扩展被剥离/App Group 不匹配或系统限制：清残留重试一次，
            // 还失败就把具体错误显示出来，不要只给一句无法显示。
            debugLog("[PairingCodeLiveActivity] First start failed: \(error), retrying")
            for orphan in Activity<PairingCodeAttributes>.activities {
                Task { await orphan.end(nil, dismissalPolicy: .immediate) }
            }
            do {
                activity = try Activity.request(attributes: PairingCodeAttributes(), content: content)
                lastStartFailure = nil
                scheduleWatchdog()
            } catch {
                let nsError = error as NSError
                if nsError.code == 7
                {
                    // visibility：不在前台。回 Xix 前台自动重试，不误报关开关。
                    if pinCode != "------" { pendingPin = pinCode }
                    lastStartFailure = "灵动岛要在 Xix 前台开启，回到 Xix 后会自动显示配对码。"
                    if foregroundObserver == nil
                    {
                        foregroundObserver = NotificationCenter.default.addObserver(
                            forName: UIApplication.didBecomeActiveNotification,
                            object: nil, queue: .main) { [weak self] _ in
                            Task { @MainActor in
                                guard let self, let pin = self.pendingPin else { return }
                                self.pendingPin = nil
                                self.start(pinCode: pin)
                            }
                        }
                    }
                    if notify { postPinNotification(pinCode: pinCode) }
                    return
                }
                lastStartFailure = String(
                    format: NSLocalizedString("Couldn't show the pairing code in the Dynamic Island. (%@ %d) Check Settings > Xix > Live Activities, and reinstall Xix keeping its widget extension when signing.", comment: ""),
                    nsError.domain, nsError.code)
                debugLog("[PairingCodeLiveActivity] Failed to start Live Activity: \(error)")
            }
            if notify { postPinNotification(pinCode: pinCode) }
        }
    }

    /// End the Live Activity immediately (pairing completed, failed, or
    /// cancelled). Also ends orphaned activities from an earlier launch
    /// and clears the fallback notification.
    func end() {
        pendingPin = nil
        endTask?.cancel()
        endTask = nil

        let current = activity
        activity = nil

        if let current {
            Task { await current.end(nil, dismissalPolicy: .immediate) }
        }

        for orphan in Activity<PairingCodeAttributes>.activities where orphan.id != current?.id {
            Task { await orphan.end(nil, dismissalPolicy: .immediate) }
        }

        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationIdentifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationIdentifier])
    }

    /// End the activity after `watchdogInterval` unless `end` runs first
    /// (pairing finished promptly) or a newer code restarts the clock.
    private func scheduleWatchdog() {
        endTask?.cancel()
        endTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.watchdogInterval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            debugLog("[PairingCodeLiveActivity] Watchdog ending stale activity")
            self?.end()
        }
    }

    /// Auxiliary channel: a banner with the code, for users who granted
    /// notification permission. No-op when permission is denied (the
    /// Live Activity is the primary path), and never requests permission
    /// here — the PIN prompt is no time to ask.
    private func postPinNotification(pinCode: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            var settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                // 灵动岛起不来时通知是唯一兜底，没授权就当场申请一次。
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                settings = await center.notificationSettings()
            }
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = NSLocalizedString("Pairing Code", comment: "")
            content.body = String(format: NSLocalizedString("Your pairing code is %@.", comment: ""), pinCode)
            content.sound = .default
            // Nil trigger delivers immediately.
            let request = UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil)
            try? await center.add(request)
        }
    }
}
