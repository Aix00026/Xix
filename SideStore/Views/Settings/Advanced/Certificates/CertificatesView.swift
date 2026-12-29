//
//  CertificatesView.swift
//  SideStore
//
//  Created by Magesh K on 2026-06-29.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign
import UniformTypeIdentifiers

struct CertificatesView: View {
    weak var presentingViewController: UIViewController?
    
    @StateObject private var viewModel = CertificatesViewModel()
    
    /// 明确声明可导入类型。只写 [.data] 时，p12 / 描述文件这类系统
    /// 没注册扩展名的文件在文件选择器里会被置灰点不了。
    private var allowedImportTypes: [UTType] {
        // 必须用 Info.plist 里声明的正式标识符；只按扩展名动态生成
        // 的类型与系统登记的类型对不上，文件在选择器里会置灰。
        var types: [UTType] = [.zip, .data, .item, .plainText]
        types += ["org.openssai.p12", "org.openssai.mobileprovision"]
            .compactMap { UTType($0) }
        types += ["cer", "crt", "der", "pem"]
            .compactMap { UTType(filenameExtension: $0, conformingTo: .data) }
        return types
    }
    private var allowedKeyImportTypes: [UTType] {
        ["key", "pem", "der"].compactMap { UTType(filenameExtension: $0) }
    }
    
    @State private var showCreateSheet            = false
    @State private var showFileImporter           = false
    @State private var showRevokeConfirmation     = false
    @State private var showDeactivateConfirmation = false
    @State private var showDeleteConfirmation     = false
    @State private var showExportPasswordPrompt   = false
    @State private var showClearKeyConfirmation   = false
    @State private var hasInitialLoaded           = false
    @State private var hasCopiedActiveSerial      = false
    
    @State private var exportPasswordInput   = ""
    @State private var fileImportMode: FileImportMode       = .certificate
    @State private var keyTextImportItem: KeyTextImportItem? = nil
    @State private var privateKeyTextInput   = ""
    
    @State private var deleteLocalOnRevoke: Bool = true
    @State private var pickerCoordinator: CertPickerCoordinator? = nil
    
    @State private var certificateToRevoke:      ALTX509Certificate? = nil
    @State private var certificateToDelete:      ALTX509Certificate? = nil
    @State private var certificateToExport:      ALTX509Certificate? = nil
    @State private var certificateToAddKeyFor:   ALTX509Certificate? = nil
    @State private var certificateToClearKeyFor: ALTX509Certificate? = nil
    
    var body: some View {
        ZStack {
            List {
                Section {
                    SwiftUI.Button {
                        importCertificatesAction()
                    } label: {
                        Label("导入证书（zip / p12 / 描述文件）", systemImage: "square.and.arrow.down.fill")
                            .font(.headline)
                    }
                }
                ActiveCertSectionView(
                    viewModel: viewModel,
                    hasCopiedActiveSerial: $hasCopiedActiveSerial,
                    onDeactivate: { showDeactivateConfirmation = true }
                )
                CertificatesListView(
                    viewModel: viewModel,
                    onRowTap:     { pushDetailView(for: $0) },
                    onRevoke:     { presentRevokeAlert(for: $0) },
                    onExportP12:  { cert in
                        certificateToExport = cert
                        exportPasswordInput = ""
                        showExportPasswordPrompt = true
                    },
                    onClearKey:   { cert in
                        certificateToClearKeyFor = cert
                        showClearKeyConfirmation = true
                    },
                    onAddKeyBin:  { cert in
                        importPrivateKeyAction(for: cert)
                    },
                    onAddKeyText: { cert in
                        keyTextImportItem = KeyTextImportItem(id: cert.serialNumber, cert: cert)
                    },
                    onDelete: { certificateToDelete = $0; showDeleteConfirmation = true }
                )
            }
            .listStyle(.insetGrouped)
            .listRowBackground(Color.shellCard)
            .shellListBackground()
            .refreshable {
                await withCheckedContinuation { continuation in
                    viewModel.loadCertificates(presentingViewController: presentingViewController, isPullToRefresh: true) {
                        continuation.resume()
                    }
                }
            }
            .navigationTitle("证书")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    SwiftUI.Button {
                        viewModel.isGlobalHideActive.toggle()
                    } label: {
                        Image(systemName: viewModel.isGlobalHideActive ? "eye.slash" : "eye")
                    }
                    .accessibilityLabel("显示或隐藏敏感信息")
                    
                    SwiftUI.Button {
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("新建证书")
                    .disabled(viewModel.team == nil)

                    SwiftUI.Button {
                        importCertificatesAction()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入证书")
                }
            }
            .onAppear {
                guard !hasInitialLoaded else { return }
                hasInitialLoaded = true
                viewModel.loadCertificates(presentingViewController: nil)
            }
            
            if viewModel.isLoading { LoadingOverlay() }
        }
        .alert("出错了", isPresented: $viewModel.showErrorAlert) {
            SwiftUI.Button("知道了", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "未知错误。")
        }
        .sheet(isPresented: $showCreateSheet) {
            CreateCertificateSheetView(
                viewModel: viewModel,
                presentingViewController: presentingViewController,
                isPresented: $showCreateSheet
            )
        }
        .alert("停用证书", isPresented: $showDeactivateConfirmation) {
            SwiftUI.Button("停用", role: .destructive) { viewModel.deactivateActiveCertificate() }
            SwiftUI.Button("取消", role: .cancel) {}
        } message: {
            Text("确定在本机停用当前签名证书吗？")
        }
        .alert("删除证书", isPresented: $showDeleteConfirmation) {
            SwiftUI.Button("删除", role: .destructive) {
                if let cert = certificateToDelete { viewModel.deleteCertificate(cert) }
            }
            SwiftUI.Button("取消", role: .cancel) {}
        } message: {
            Text("确定删除本机这张证书吗？只删本机记录，不影响苹果服务器上的证书。")
        }
        .alert("输入证书密码", isPresented: $viewModel.showPasswordPromptForImport) {
            SecureField("密码", text: $viewModel.importPasswordInput)
            SwiftUI.Button("导入") { viewModel.submitImportPassword() }
            SwiftUI.Button("取消", role: .cancel) { viewModel.cancelImport() }
        } message: {
            Text(viewModel.importPasswordError ?? "输入密码解密证书文件。\n\n文件：\(viewModel.currentImportFilename)")
        }
        .alert("完成", isPresented: $viewModel.showAlert) {
            SwiftUI.Button("知道了", role: .cancel) { viewModel.alertMessage = nil }
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
        .alert("导入结果", isPresented: $viewModel.showImportSummary) {
            if viewModel.importFailedCount > 0 {
                SwiftUI.Button("查看失败") {
                    DispatchQueue.main.async {
                        viewModel.showFailuresAlert = true
                    }
                }
                SwiftUI.Button("知道了", role: .cancel) {}
            } else {
                SwiftUI.Button("知道了", role: .cancel) {}
            }
        } message: {
            Text(viewModel.importSummaryMessage)
        }
        .sheet(isPresented: $viewModel.showFailuresAlert) {
            NavigationView {
                List {
                    ForEach(viewModel.failedImportsList, id: \.self) { failure in
                        Text(failure)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.red)
                    }
                }
                .listRowBackground(Color.shellCard)
                .shellListBackground()
                .navigationTitle("导入失败")
                #if !os(tvOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        SwiftUI.Button("完成") {
                            viewModel.showFailuresAlert = false
                        }
                    }
                }
            }
        }
        .alert("导出证书密码", isPresented: $showExportPasswordPrompt) {
            SecureField("密码", text: $exportPasswordInput)
            SwiftUI.Button("导出") {
                if let cert = certificateToExport, let signable = viewModel.getSignableCertificate(for: cert.serialNumber) {
                    CertificateExporter.shareP12(signable, password: exportPasswordInput, onShare: { viewModel.shareURL = $0 }) { viewModel.errorMessage = $0 }
                }
            }
            SwiftUI.Button("取消", role: .cancel) {}
        } message: {
            Text("给导出的 p12 证书文件设一个密码。")
        }
        .alert("清除私钥", isPresented: $showClearKeyConfirmation) {
            if let cert = certificateToClearKeyFor {
                SwiftUI.Button("清除", role: .destructive) {
                    viewModel.clearPrivateKey(for: cert)
                    certificateToClearKeyFor = nil
                }
            }
            SwiftUI.Button("取消", role: .cancel) { certificateToClearKeyFor = nil }
        } message: {
            if let cert = certificateToClearKeyFor {
                Text("This will clear the locally stored private key of this certificate.\n\nName: \(cert.name)\nS/N: \(cert.serialNumber)")
            }
        }
        .sheet(item: $keyTextImportItem) { item in
            PrivateKeyTextInputView(
                text: $privateKeyTextInput,
                cert: item.cert,
                viewModel: viewModel,
                allowedKeyImportTypes: allowedKeyImportTypes,
                onCancel: {
                    keyTextImportItem = nil
                    privateKeyTextInput = ""
                }
            )
        }
        .sheet(isPresented: Binding<Bool>(
            get: { viewModel.shareURL != nil },
            set: { if !$0 { viewModel.shareURL = nil } }
        )) {
            if let url = viewModel.shareURL {
                ActivityViewController(activityItems: [url])
            }
        }
    }
    
    private func pushDetailView(for cert: ALTX509Certificate) {
        let metadata = DeveloperPortalMetadata(
            identifier: cert.identifier,
            machineName: cert.machineName,
            machineIdentifier: cert.machineIdentifier,
            requesterEmail: cert.requesterEmail,
            requesterFirstName: cert.requesterFirstName,
            requesterLastName: cert.requesterLastName,
            displayName: cert.displayName,
            certificateType: cert.certificateType,
            certificateTypeName: cert.certificateTypeName,
            certificateTypeId: cert.certificateTypeId,
            platform: cert.platform,
            platformName: cert.platformName,
            isManaged: cert.isManaged,
            status: cert.status,
            ownerName: cert.ownerName,
            ownerId: cert.ownerId,
            autoRotationEnabled: cert.autoRotationEnabled,
            requestedDate: cert.requestedDate,
            serialNumDecimal: cert.serialNumDecimal
        )
        let detailVC: UIViewController
        #if os(iOS)
        detailVC = ShellHostingController(rootView: CertificateDetailView(certificate: cert, portalMetadata: metadata, viewModel: viewModel))
        // The shell nav bar (opaque, no shadow line); the old default
        // background appearance made this screen's bar look system-default.
        let appearance = ShellTabBarController.makeNavigationBarAppearance()
        detailVC.navigationItem.scrollEdgeAppearance = appearance
        detailVC.navigationItem.standardAppearance = appearance
        #else
        detailVC = UIHostingController(rootView: CertificateDetailView(certificate: cert, portalMetadata: metadata, viewModel: viewModel))
        #endif
        presentingViewController?.navigationController?.pushViewController(detailVC, animated: true)
    }
    
    private func presentRevokeAlert(for cert: ALTX509Certificate) {
        let contentVC = RevokeAlertViewController()
        
        let alertController = UIAlertController(
            title: NSLocalizedString("Revoke Certificate", comment: ""),
            message: NSLocalizedString("Are you sure you want to revoke this certificate? This will permanently delete the certificate on Apple's servers.", comment: ""),
            preferredStyle: .alert
        )
        
        alertController.setValue(contentVC, forKey: "contentViewController")
        
        let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil)
        let revokeAction = UIAlertAction(title: NSLocalizedString("Revoke", comment: ""), style: .destructive) { _ in
            let keepLocal = contentVC.isKeepLocalChecked
            viewModel.revokeCertificate(cert, keepLocal: keepLocal, presentingViewController: presentingViewController)
        }
        
        alertController.addAction(cancelAction)
        alertController.addAction(revokeAction)
        
        presentingViewController?.present(alertController, animated: true)
    }
    
    private func importPrivateKeyAction(for cert: ALTX509Certificate) {
        certificateToAddKeyFor = cert
        fileImportMode = .privateKey
        #if !os(tvOS)
        let coordinator = CertPickerCoordinator { urls in
            guard let url = urls.first else { return }
            do {
                viewModel.importPrivateKey(data: try Data(contentsOf: url), for: cert)
            } catch {
                viewModel.presentImportAlert(title: "导入诊断", message: "私钥文件读不了：\(CertificatesViewModel.errorText(error))")
            }
        } onCancel: {}
        pickerCoordinator = coordinator
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowedKeyImportTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = coordinator
        (presentingViewController ?? UIApplication.shared.topViewController())?.present(picker, animated: true)
        #else
        guard let topVC = presentingViewController ?? UIApplication.shared.topViewController() else { return }
        TVWebFileTransferManager.shared.startImport(
            acceptedExtensions: ["der", "key", "pem", "p12"],
            title: "Import Private Key (.der/.pem)",
            presentingVC: topVC
        ) { fileURL in
            guard let fileURL = fileURL else { return }
            do {
                let data = try Data(contentsOf: fileURL)
                viewModel.importPrivateKey(data: data, for: cert)
            } catch {
                viewModel.errorMessage = "私钥文件读不了，请重新选择。"
            }
            certificateToAddKeyFor = nil
        }
        #endif
    }
    
    private func importCertificatesAction() {
        fileImportMode = .certificate
        #if !os(tvOS)
        // 原生选择器 asCopy：系统直接把文件复制进沙盒，不再有
        // security-scoped 授权失效；回调必记诊断，绝不静默。
        // SwiftUI .fileImporter + 多个 .alert 在 #116 互相吞弹窗，
        // 选完文件密码框和结果框都不出现，故全走 UIKit。
        viewModel.importLog = []
        viewModel.logImport("已点导入证书，打开文件选择器")
        let coordinator = CertPickerCoordinator { urls in
            viewModel.logImport("收到 \(urls.count) 个文件：\(urls.map { "\($0.lastPathComponent)[\($0.pathExtension.isEmpty ? "无扩展名" : $0.pathExtension)]" }.joined(separator: "、"))")
            if urls.isEmpty {
                viewModel.presentImportAlert(title: "导入诊断", message: viewModel.importLog.joined(separator: "\n") + "\n没收到文件，已取消或选择失败。")
                return
            }
            viewModel.startBulkImport(urls: urls, alreadyCopied: true)
        } onCancel: {
            viewModel.logImport("用户取消选择文件")
        }
        pickerCoordinator = coordinator
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowedImportTypes, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = coordinator
        guard let presenter = presentingViewController ?? UIApplication.shared.topViewController() else {
            viewModel.presentImportAlert(title: "导入诊断", message: "文件选择器打不开：找不到顶层页面。")
            return
        }
        presenter.present(picker, animated: true)
        #else
        guard let topVC = presentingViewController ?? UIApplication.shared.topViewController() else { return }
        TVWebFileTransferManager.shared.startImport(
            acceptedExtensions: ["zip", "p12", "pfx", "mobileprovision", "der", "pem", "cer", "crt", "txt"],
            title: "导入证书",
            presentingVC: topVC
        ) { fileURL in
            guard let fileURL = fileURL else { return }
            viewModel.startBulkImport(urls: [fileURL])
        }
        #endif
    }
}

private struct LoadingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.2).ignoresSafeArea()
            ProgressView()
                .padding(20)
                #if !os(tvOS)
                .background(Color.shellCard)
                #else
                .background(Color.white.opacity(0.1))
                #endif
                .cornerRadius(10)
        }
    }
}

private struct CreateCertificateSheetView: View {
    @ObservedObject var viewModel: CertificatesViewModel
    var presentingViewController: UIViewController?
    @Binding var isPresented: Bool

    @State private var machineName: String = "Xix - \(UIDevice.current.name)"
    @State private var selectedCertificateType: CertificateType = .development

    private var isPaidWarningVisible: Bool {
        selectedCertificateType.isPaidOnly && !viewModel.isPaidAccount
    }

    private var canCreate: Bool {
        !machineName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Certificate Information"),
                    footer: Text(isPaidWarningVisible
                        ? "This certificate type requires a paid Apple Developer account."
                        : "Select the certificate type and machine name. This registers the certificate on Apple's servers and saves the private key locally.")
                ) {
                    Picker("Certificate Type", selection: $selectedCertificateType) {
                        ForEach(viewModel.availableCertificateTypes, id: \.rawValue) { certType in
                            Text(certType.displayName).tag(certType)
                        }
                    }

                    TextField("Machine Name", text: $machineName)
                }
            }
            .listRowBackground(Color.shellCard)
            .shellListBackground()
            .navigationTitle("New Certificate")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button("Cancel") {
                        isPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SwiftUI.Button("Create") {
                        let name = machineName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        isPresented = false
                        viewModel.createCertificate(
                            machineName: name,
                            type: selectedCertificateType,
                            presentingViewController: presentingViewController
                        )
                    }
                    .disabled(!canCreate)
                }
            }
        }
    }
}


/// 原生文件选择器回调（asCopy 模式文件已复制进沙盒）。
final class CertPickerCoordinator: NSObject, UIDocumentPickerDelegate {
    private let onPick: ([URL]) -> Void
    private let onCancel: () -> Void
    init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        onPick(urls)
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        onCancel()
    }
}
