#if os(iOS)
//
//  AboutViewController.swift
//  openSSS
//
//  About openSSS: icon, name, version, and links to the components &
//  licenses screen and the GitHub repository, with fork attribution.
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import UIKit

final class AboutViewController: UIViewController
{
    private enum Row: Int, CaseIterable
    {
        case licenses
    }

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.backgroundColor = ShellTheme.background
        tableView.separatorColor = ShellTheme.separator
        tableView.register(SettingRowCell.self, forCellReuseIdentifier: SettingRowCell.reuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.sectionHeaderTopPadding = 0
        tableView.translatesAutoresizingMaskIntoConstraints = false
        return tableView
    }()

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background
        title = "关于 Xix"

        tableView.tableHeaderView = makeHeaderView()
        tableView.tableFooterView = makeFooterView()

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        return shellPreferredStatusBarStyle
    }

    private var versionText: String
    {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        if build.isEmpty { return version }
        return "\(version) (\(build))"
    }

    private func makeHeaderView() -> UIView
    {
        let header = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 190))

        let iconImageView = UIImageView(image: UIImage(data: Data(base64Encoded: """
/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAQDAwQDAwQEBAQFBQQFBwsHBwYGBw4KCggLEA4RERAOEA8SFBoWEhMYEw8QFh8XGBsb
HR0dERYgIh8cIhocHRz/2wBDAQUFBQcGBw0HBw0cEhASHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc
HBwcHBwcHBz/wAARCAEAAQADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUF
BAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVW
V1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi
4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAEC
AxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVm
Z2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq
8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8/wCiinxRPNIscalnboBQA1VZ2CqCWPAA6mrn2SC3XN1MTJ/zxi5I+rdB+tNNwtvEYoOH
PDy9z7D0H86qUAXPtsaAiG0hUH+JwXb9eP0pV1e9jBEc5iBIP7tQnTp0FUqKALR1K8O3N3P8hyv7w/KeuR6Ur6rfyffvblvrKx/r
VSigCVrqduGmkP1Y1FRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAOSR4zlHZT6qcVYGp3o24vLgbc7f3jcfrVWigC5/at
3jDTeYPSRQ/8x7Cg3kMufOtIskfei+Q/l0/SqdFAFw2az7mtJPMA58tuH/Lv+H5VT6UoJUgg4I6EVfRo9QQpJ8t4PuP2l9m/2vQ/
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
""".replacingOccurrences(of: "\n", with: "")) ?? Data()))
        iconImageView.contentMode = .scaleAspectFill
        iconImageView.layer.cornerRadius = 18
        iconImageView.layer.masksToBounds = true
        iconImageView.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = UILabel()
        nameLabel.font = ShellTheme.headingFont
        nameLabel.textColor = ShellTheme.primaryText
        nameLabel.textAlignment = .center
        nameLabel.text = "Xix"
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let versionLabel = UILabel()
        versionLabel.font = UIFont.systemFont(ofSize: 15, weight: .regular)
        versionLabel.textColor = ShellTheme.secondaryText
        versionLabel.textAlignment = .center
        versionLabel.text = String(format: NSLocalizedString("Version %@", comment: ""), versionText)
        versionLabel.translatesAutoresizingMaskIntoConstraints = false

        header.addSubview(iconImageView)
        header.addSubview(nameLabel)
        header.addSubview(versionLabel)

        NSLayoutConstraint.activate([
            iconImageView.topAnchor.constraint(equalTo: header.topAnchor, constant: 24),
            iconImageView.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 76),
            iconImageView.heightAnchor.constraint(equalToConstant: 76),

            nameLabel.topAnchor.constraint(equalTo: iconImageView.bottomAnchor, constant: 12),
            nameLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor),

            versionLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            versionLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            versionLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor),
        ])

        return header
    }

    private func makeFooterView() -> UIView
    {
        let footer = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 120))

        let label = UILabel()
        label.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        label.textColor = ShellTheme.secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = "Xix 是免费开源软件（AGPLv3），用你自己的 Apple ID 或付费证书在手机上签名、续签应用。开源组件与许可见下方。"
        label.translatesAutoresizingMaskIntoConstraints = false

        footer.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: footer.topAnchor, constant: 16),
            label.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 32),
            label.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -32),
        ])

        return footer
    }
}

extension AboutViewController: UITableViewDataSource, UITableViewDelegate
{
    func numberOfSections(in tableView: UITableView) -> Int
    {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        return Row.allCases.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: SettingRowCell.reuseIdentifier, for: indexPath) as! SettingRowCell
        let position: ShellCardPosition = .single
        cell.configureCardBackground(position: position)

        switch Row(rawValue: indexPath.row)
        {
        case .licenses:
            cell.configure(
                iconSystemName: "doc.text", iconTint: ShellTheme.accentColor,
                title: NSLocalizedString("Components & Licenses", comment: ""))
        case .none:
            break
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Row(rawValue: indexPath.row)
        {
        case .licenses:
            navigationController?.pushViewController(ComponentLicensesViewController(), animated: true)
        case .none:
            break
        }
    }
}
#endif
