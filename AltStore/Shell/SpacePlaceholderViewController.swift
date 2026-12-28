//
//  SpacePlaceholderViewController.swift
//  Xix 一期新增：「空间」页骨架（客应用容器为二期功能）
//
//  目标位置：AltStore/Shell/SpacePlaceholderViewController.swift
//  四页结构：源 / 应用 / 空间 / 我的。
//  一期空间页只做骨架：说明文案 + 导入入口禁用态，二期接 LiveContainer 式客应用。
//  原创界面，不抄 Seal 素材/文案。
//  状态：骨架代码，未编译、未真机验证。
//

#if os(iOS)
import UIKit

final class SpacePlaceholderViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "空间"
        view.backgroundColor = ShellTheme.background

        let titleLabel = UILabel()
        titleLabel.text = "客应用空间"
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.textAlignment = .center

        let detailLabel = UILabel()
        detailLabel.text = "把 IPA 作为客应用导入，在容器里直接运行。\n该功能将在后续版本开放。"
        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        detailLabel.textAlignment = .center

        let importButton = UIButton(type: .system)
        importButton.setTitle("导入客应用（即将开放）", for: .normal)
        importButton.isEnabled = false

        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel, importButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
    }
}
#endif
