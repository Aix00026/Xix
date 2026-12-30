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
        XixPaidSigning.isReady(profile)
    }

    /// 真校验可用才绿点：描述文件未过期 + 配对证书存在
    /// + 私钥数据非空且钥匙串里真有私钥。任一不满足红点。
    private func isUsable(_ profile: ALTProvisioningProfile) -> Bool
    {
        guard profile.expirationDate > Date(),
              let cert = XixPaidSigning.userImportedCertificate(for: profile),
              !cert.privateKey.isEmpty
        else { return false }
        return ProfileManager.shared.hasPrivateKey(for: cert.serialNumber, certData: cert.data)
    }

    /// Apple ID 签名真可用才绿点：已登录（有活动账号）+ 免费证书
    /// 存在且未过期 + 私钥非空。未登录/无证书/过期一律红点。
    private func isAppleIDUsable() -> Bool
    {
        guard DatabaseManager.shared.activeAccount(in: DatabaseManager.shared.viewContext) != nil
        else { return false }
        if CertificateManager.shared.activeCertificate == nil
        {
            _ = try? CertificateManager.shared.loadActiveCertificate()
        }
        guard let cert = CertificateManager.shared.activeCertificate?.certificate,
              !cert.privateKey.isEmpty,
              let data = cert.data,
              let validUntil = parseCertificate(derData: data).validUntil
        else { return false }
        return validUntil > Date()
    }

    /// 卡片右下角状态字：可用绿字「有效」，不可用红字「无效」。
    private func addValidityLabel(to cell: UITableViewCell, usable: Bool)
    {
        cell.contentView.viewWithTag(9911)?.removeFromSuperview()
        let label = UILabel()
        label.tag = 9911
        label.text = usable ? "有效" : "无效"
        label.textColor = usable ? .systemGreen : .systemRed
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
        ])
    }

    /// 选中勾（右上角 accessory）；状态字在卡片右下角。
    private func statusAccessory(selected: Bool) -> UIView?
    {
        guard selected else { return nil }
        let check = UIImageView(image: UIImage(systemName: "checkmark"))
        check.tintColor = ShellTheme.accentColor
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(weight: .semibold)
        return check
    }

    private func statusText(for profile: ALTProvisioningProfile) -> String
    {
        if profile.expirationDate <= Date() { return "描述文件已过期" }
        if XixPaidSigning.userImportedCertificate(for: profile) == nil {
            return "缺少自己导入的配对 p12 私钥证书"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return "\(profile.teamName) · \(profile.bundleIdentifier)（\(XixPaidSigning.profileKindText(profile))）· 到期 \(formatter.string(from: profile.expirationDate))"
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
        cell.accessoryView = nil
        cell.selectionStyle = .default
        cell.contentView.viewWithTag(9911)?.removeFromSuperview()

        cell.tintColor = ShellTheme.accentColor
        switch Section(rawValue: indexPath.section)
        {
        case .appleID:
            content.text = "Apple ID 签名"
            content.secondaryText = "免费 ID 证书，7 天续签。点这里选用，账号在「我的 → Apple ID」管理"
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 64)
            cell.accessoryView = statusAccessory(selected: !XixPaidSigning.isPaidModeSelected)
            addValidityLabel(to: cell, usable: isAppleIDUsable())

        case .paid where profiles.isEmpty:
            content.text = "还没有付费证书"
            content.secondaryText = "没有内置证书，必须自己导入：在下面导入证书 zip 包，或 p12 + 描述文件"
            cell.selectionStyle = .none
            content.textProperties.color = .secondaryLabel
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 64)
            addValidityLabel(to: cell, usable: false)

        case .paid:
            let profile = profiles[indexPath.row]
            content.text = profile.name
            content.secondaryText = statusText(for: profile)
            let selected = XixPaidSigning.isPaidModeSelected
                && XixPaidSigning.selectedProfileUUID == profile.uuid
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 64)
            cell.accessoryView = statusAccessory(selected: selected)
            addValidityLabel(to: cell, usable: isUsable(profile))
            if !isReady(profile)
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
