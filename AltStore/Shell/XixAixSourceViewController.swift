//
//  XixAixSourceViewController.swift
//  Xix 新增需求一：「我的 → Aix 软件源」卡密激活页
//
//  目标位置：AltStore/Shell/XixAixSourceViewController.swift
//  入口规划：源页顶部固定「Aix 软件源」入口卡 + 我的页一行，
//  两处都进本页；源页 storyboard 接线见增量补丁说明。
//  卡密输入框为安全输入，不自动填充、不记录历史；
//  激活成功后清空输入框，界面只显示卡密尾号。
//  状态：骨架，未编译、未真机验证。原创界面，全简体中文。
//

#if os(iOS)
import UIKit

final class XixAixSourceViewController: UIViewController
{
    /// 添加源接线点：底座源引擎程序化接口核实后替换占位实现。
    var sourceAdder: XixSourceAdding = XixSourceAdder()

    private let statusLabel = UILabel()
    private let cardField = UITextField()
    private let deviceField = UITextField()
    private let activateButton = UIButton(type: .system)
    private let deactivateButton = UIButton(type: .system)
    private let hintLabel = UILabel()
    private var isWorking = false

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "Aix 软件源"
        view.backgroundColor = ShellTheme.background

        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.textAlignment = .center

        cardField.placeholder = "输入源卡卡密（AIXS- 开头）"
        cardField.borderStyle = .roundedRect
        cardField.isSecureTextEntry = true
        cardField.autocapitalizationType = .allCharacters
        cardField.autocorrectionType = .no
        cardField.textContentType = .none
        cardField.returnKeyType = .done
        cardField.keyboardType = .asciiCapable
        cardField.delegate = self

        deviceField.placeholder = "本机设备 ID（UDID，只填一次）"
        deviceField.borderStyle = .roundedRect
        deviceField.autocapitalizationType = .allCharacters
        deviceField.autocorrectionType = .no
        deviceField.keyboardType = .asciiCapable
        deviceField.returnKeyType = .done
        deviceField.delegate = self
        deviceField.text = XixDeviceIDStore.deviceID

        activateButton.setTitle("激活并添加源", for: .normal)
        activateButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        activateButton.addTarget(self, action: #selector(activateTapped), for: .touchUpInside)

        deactivateButton.setTitle("解除本机绑定", for: .normal)
        deactivateButton.setTitleColor(.systemRed, for: .normal)
        deactivateButton.addTarget(self, action: #selector(deactivateTapped), for: .touchUpInside)

        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.text = "输入购买的源卡卡密后，Xix 会把 Aix 软件源添加到源页，"
            + "之后在源页浏览、安装应用即可。卡密与本机绑定，"
            + "换机或重装后可能需要重新绑定。"
            + "内置源为专属使用，不提供分享或复制源网址。"

        let stack = UIStackView(arrangedSubviews: [
            statusLabel, deviceField, cardField, activateButton, deactivateButton, hintLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 32),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
        ])

        refreshState()
    }

    private func refreshState()
    {
        let endpointReady = XixAixSourceConfig.activationEndpoint != nil
        let activated = XixAixSourceStore.isActivated

        statusLabel.text = activated ? XixAixSourceStore.displayText : "尚未激活"
        deviceField.isHidden = activated
        cardField.isHidden = activated
        activateButton.isHidden = activated
        deactivateButton.isHidden = !activated

        if !endpointReady && !activated
        {
            // 验证端点未提供前如实禁用，不假装能激活。
            activateButton.isEnabled = false
            activateButton.setTitle("激活尚未开通", for: .normal)
            cardField.isEnabled = false
        }
        else
        {
            activateButton.isEnabled = !isWorking
            activateButton.setTitle("激活并添加源", for: .normal)
            cardField.isEnabled = !isWorking
        }
        deactivateButton.isEnabled = !isWorking
    }

    @objc private func activateTapped()
    {
        guard !isWorking, let rawCode = cardField.text, !rawCode.isEmpty else { return }
        guard let deviceID = XixDeviceIDStore.normalized(deviceField.text ?? "") else
        {
            showMessage(title: "设备 ID 不对",
                        message: "请填写本机设备 ID（UDID），可在配对信息或 Aix 网页获取设备 ID 处拿到。")
            return
        }
        XixDeviceIDStore.deviceID = deviceID
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isWorking = true
        refreshState()

        Task { @MainActor in
            defer
            {
                self.isWorking = false
                self.refreshState()
            }
            do
            {
                try await XixAixSourceActivator.activate(
                    cardCode: rawCode, sourceAdder: self.sourceAdder)
                self.cardField.text = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.showMessage(title: "激活成功",
                            message: "Aix 软件源已添加到源页，去源页浏览安装吧。")
            }
            catch
            {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                // 失败不清空已激活状态；错误文案不含卡密本身。
                self.showMessage(title: "激活失败",
                            message: (error as? LocalizedError)?.errorDescription
                                ?? "激活失败，请稍后重试。")
            }
        }
    }

    @objc private func deactivateTapped()
    {
        guard !isWorking else { return }
        let alert = UIAlertController(
            title: "解除本机绑定？",
            message: "将从源页移除 Aix 软件源并清除本机激活信息。"
                + "服务端绑定可能仍在，换机激活如提示已绑定，请联系卖家解绑。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "解除绑定", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.isWorking = true
            self.refreshState()
            Task { @MainActor in
                defer
                {
                    self.isWorking = false
                    self.refreshState()
                }
                do
                {
                    try await XixAixSourceActivator.deactivate(sourceAdder: self.sourceAdder)
                }
                catch
                {
                    self.showMessage(title: "解除失败",
                                message: (error as? LocalizedError)?.errorDescription
                                    ?? "解除绑定失败，请稍后重试。")
                }
            }
        })
        present(alert, animated: true)
    }

    private func showMessage(title: String, message: String)
    {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

extension XixAixSourceViewController: UITextFieldDelegate
{
    func textFieldShouldReturn(_ textField: UITextField) -> Bool
    {
        textField.resignFirstResponder()
        activateTapped()
        return true
    }
}
#endif
