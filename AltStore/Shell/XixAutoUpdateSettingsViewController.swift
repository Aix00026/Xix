//
//  XixAutoUpdateSettingsViewController.swift
//  Xix 新增需求二：「我的 → 自动更新」设置页
//
//  目标位置：AltStore/Shell/XixAutoUpdateSettingsViewController.swift
//  文案如实说明边界：打开 Xix 时自动检查更新；
//  iOS 不保证后台静默更新，可用快捷指令定时打开 Xix 触发。
//  状态：骨架，未编译、未真机验证。原创界面，全简体中文。
//

#if os(iOS)
import UIKit

final class XixAutoUpdateSettingsViewController: UITableViewController
{
    private enum Row: Int, CaseIterable
    {
        case enabled
        case wifiOnly
        case checkNow
        case shortcutGuide
    }

    /// 「立即检查」接线点：与打开 Xix 时同一套检查逻辑（force 跳过节流）。
    /// 接线前为 nil，点击如实提示尚未接通，不假装检查完成。
    var checkNowHandler: (() async -> [XixPendingUpdate])?

    init()
    {
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder)
    {
        fatalError("不支持从故事板初始化此页面")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "自动更新"
        view.backgroundColor = ShellTheme.background
        tableView.backgroundColor = ShellTheme.background
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        Row.allCases.count
    }

    override func tableView(_ tableView: UITableView,
                            titleForFooterInSection section: Int) -> String?
    {
        "打开自动更新后，每次打开 Xix 会自动检查源里的新版，"
            + "自动下载并用原来的签名方式（Apple ID / 付费证书）重签覆盖安装，应用数据保留。"
            + "关闭时只提示有新版，不自动安装。\n\n"
            + "说明：iOS 不允许应用在后台保证静默更新，Xix 被关闭或设备锁定时无法自动完成。"
            + "想定时更新，可在「快捷指令」里建自动化：定时打开 Xix，打开即自动检查更新。"
    }

    override func tableView(_ tableView: UITableView,
                            cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default

        switch Row(rawValue: indexPath.row)
        {
        case .enabled:
            content.text = "自动更新"
            content.secondaryText = "打开 Xix 时自动检查并安装源新版"
            let toggle = UISwitch()
            toggle.isOn = XixAutoUpdateSettings.isEnabled
            toggle.addTarget(self, action: #selector(enabledChanged(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none

        case .wifiOnly:
            content.text = "只在 Wi-Fi 下下载"
            content.secondaryText = "避免用流量下载大包"
            let toggle = UISwitch()
            toggle.isOn = XixAutoUpdateSettings.wifiOnly
            toggle.isEnabled = XixAutoUpdateSettings.isEnabled
            toggle.addTarget(self, action: #selector(wifiOnlyChanged(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none

        case .checkNow:
            content.text = "立即检查更新"
            if let last = XixAutoUpdateSettings.lastCheckAt
            {
                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .short
                content.secondaryText = "上次检查：\(formatter.string(from: last))"
            }
            else
            {
                content.secondaryText = "尚未检查过"
            }

        case .shortcutGuide:
            content.text = "用快捷指令定时更新"
            content.secondaryText = "定时打开 Xix 即可触发自动检查"
            cell.accessoryType = .disclosureIndicator

        case .none:
            break
        }

        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Row(rawValue: indexPath.row)
        {
        case .checkNow:
            checkNow()
        case .shortcutGuide:
            showShortcutGuide()
        default:
            break
        }
    }

    @objc private func enabledChanged(_ toggle: UISwitch)
    {
        XixAutoUpdateSettings.isEnabled = toggle.isOn
        tableView.reloadData()
    }

    @objc private func wifiOnlyChanged(_ toggle: UISwitch)
    {
        XixAutoUpdateSettings.wifiOnly = toggle.isOn
    }

    private func checkNow()
    {
        guard let checkNowHandler else
        {
            showMessage(title: "尚未接通",
                        message: "更新检查尚未接通源引擎，后续版本开放。")
            return
        }
        Task { @MainActor in
            let pending = await checkNowHandler()
            self.tableView.reloadData()
            if pending.isEmpty
            {
                self.showMessage(title: "已是最新",
                            message: "源里没有可更新的应用，或新版已自动安装完成。")
            }
            else
            {
                let lines = pending.map { item in
                    var line = "\(item.installed.appName)："
                        + "\(item.installed.installedVersion) → \(item.update.latestVersion)"
                    if let reason = item.skipReason { line += "\n\(reason)" }
                    return line
                }
                self.showMessage(title: "有 \(pending.count) 个应用可更新",
                            message: lines.joined(separator: "\n"))
            }
        }
    }

    private func showShortcutGuide()
    {
        showMessage(
            title: "用快捷指令定时更新",
            message: "1. 打开「快捷指令 → 自动化 → +」，选「特定时间」。\n"
                + "2. 设好时间（如每天早上），选「立即运行」（需 iOS 版本支持）。\n"
                + "3. 动作选「打开 App → Xix」。\n"
                + "到点打开 Xix 后会自动检查源新版；自动更新开关打开时会自动下载重签安装。"
                + "设备锁定时自动化可能等解锁后才运行，这是 iOS 的限制。")
    }

    private func showMessage(title: String, message: String)
    {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}
#endif
