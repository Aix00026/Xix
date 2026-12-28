#if os(iOS)
//
//  XixPaidSigningViewController.swift
//  Xix 一期新增：「我的 → 付费证书」签名身份选择页
//
//  目标位置：AltStore/Shell/XixPaidSigningViewController.swift
//  （文件系统同步组，放入即纳入工程；例外集未逐项核实。）
//
//  串联已有页面，不重写导入逻辑：
//    - 导入 p12 → CertificatesView(presentingViewController:)
//    - 导入/管理 .mobileprovision → ProfileManagementView(presentingViewController:)
//  选择结果写入 XixPaidSigning（只存描述文件 UUID），应用页安装时可选，
//  PipelineRunner 据此注入付费签名身份。
//  红线：用户自备证书；本页不接触密码/私钥明文。
//  状态：未编译、未真机验证。原创界面，不抄 Seal 素材/文案。
//

import UIKit
import SwiftUI
import SideSign

final class XixPaidSigningViewController: UITableViewController
{
    private enum Section: Int, CaseIterable
    {
        case appleID
        case paid
        case manage

        var title: String
        {
            switch self
            {
            case .appleID: return "Apple ID"
            case .paid: return "付费证书"
            case .manage: return "导入与管理"
            }
        }
    }

    private enum ManageRow: Int, CaseIterable
    {
        case importCertificate
        case profiles
    }

    init()
    {
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "签名证书"
        view.backgroundColor = ShellTheme.background
        tableView.backgroundColor = ShellTheme.background
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        // 从导入页返回后刷新就绪状态与勾选。
        tableView.reloadData()
    }

    // MARK: - Data

    /// 第一行固定为 Apple ID，其后是全部已导入描述文件（就绪与否都列出，
    /// 不就绪的标注原因且不可选，避免选了签不了还不知道为什么）。
    private var profiles: [ALTProvisioningProfile]
    {
        XixPaidSigning.allProfiles()
    }

    private func isReady(_ profile: ALTProvisioningProfile) -> Bool
    {
        ProfileManager.shared.isProfileReadyToSign(profile)
    }

    private func statusText(for profile: ALTProvisioningProfile) -> String
    {
        if profile.expirationDate <= Date() { return "描述文件已过期" }
        if ProfileManager.shared.getMatchingCertificate(for: profile) == nil {
            return "缺少配对的 p12 私钥证书"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return "\(profile.teamName) · \(profile.bundleIdentifier) · 到期 \(formatter.string(from: profile.expirationDate))"
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int
    {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String?
    {
        Section(rawValue: section)?.title
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        switch Section(rawValue: section)
        {
        case .appleID: return 1
        case .paid: return max(profiles.count, 1)
        case .manage: return ManageRow.allCases.count
        case .none: return 0
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        cell.accessoryType = .none
        cell.selectionStyle = .default

        cell.tintColor = ShellTheme.accentColor
        switch Section(rawValue: indexPath.section)
        {
        case .appleID:
            content.text = "Apple ID 签名"
            content.secondaryText = "免费 ID 证书，7 天续签。点这里选用，账号在「我的 → Apple ID」管理"
            if !XixPaidSigning.isPaidModeSelected { cell.accessoryType = .checkmark }

        case .paid where profiles.isEmpty:
            content.text = "还没有付费证书"
            content.secondaryText = "在下面导入证书 zip 包，或 p12 + 描述文件"
            cell.selectionStyle = .none
            content.textProperties.color = .secondaryLabel

        case .paid:
            let profile = profiles[indexPath.row]
            content.text = profile.name
            content.secondaryText = statusText(for: profile)
            if isReady(profile)
            {
                if XixPaidSigning.isPaidModeSelected,
                   XixPaidSigning.selectedProfileUUID == profile.uuid
                {
                    cell.accessoryType = .checkmark
                }
            }
            else
            {
                cell.selectionStyle = .none
                content.textProperties.color = .secondaryLabel
            }

        case .manage:
            switch ManageRow(rawValue: indexPath.row)
            {
            case .importCertificate:
                content.text = "导入证书"
                content.secondaryText = "支持证书 zip 包（自动解包）、p12、描述文件，可多选"
            case .profiles:
                content.text = "描述文件"
                content.secondaryText = "\(XixPaidSigning.readyProfiles().count)/\(XixPaidSigning.allProfiles().count) 可签名，点这里查看和导入"
            case .none:
                break
            }
            cell.accessoryType = .disclosureIndicator

        case .none:
            break
        }

        cell.contentConfiguration = content
        return cell
    }

    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        switch Section(rawValue: indexPath.section)
        {
        case .appleID:
            XixPaidSigning.selectAppleID()
            tableView.reloadData()

        case .paid where profiles.isEmpty:
            break

        case .paid:
            let profile = profiles[indexPath.row]
            guard isReady(profile) else { return }
            XixPaidSigning.selectPaidProfile(profile)
            tableView.reloadData()

        case .manage:
            switch ManageRow(rawValue: indexPath.row)
            {
            case .importCertificate:
                pushSwiftUIView(CertificatesView(presentingViewController: self),
                                title: "导入证书")
            case .profiles:
                pushSwiftUIView(ProfileManagementView(presentingViewController: self),
                                title: "描述文件")
            case .none:
                break
            }

        case .none:
            break
        }
    }

    private func pushSwiftUIView<Content: View>(_ view: Content, title: String)
    {
        let hostingController = ShellHostingController(rootView: view)
        hostingController.title = title
        navigationController?.pushViewController(hostingController, animated: true)
    }
}
#endif
