//
//  ProfileManagementView.swift
//  SideStore
//
//  Created by Magesh K on 14/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import SideSign
import UniformTypeIdentifiers

struct PendingProfileImport: Identifiable {
    let id = UUID()
    let profile: ALTProvisioningProfile
    let analysis: ProfileManager.CertificateAnalysisResult
}

struct ProfileManagementView: View {
    weak var presentingViewController: UIViewController?

    @StateObject private var viewModel = ProfileManagementViewModel()
    @StateObject private var certificatesViewModel = CertificatesViewModel()
    @StateObject private var devServicesViewModel = DeveloperServicesViewModel()

    @State private var searchText = ""
    @State private var showFileImporter = false
    @State private var profileToDelete: ALTProvisioningProfile? = nil
    @State private var showDeleteConfirmation = false
    @State private var showPortalDeleteConfirmation = false
    @State private var profileToShareURL: URL? = nil
    @State private var pendingImport: PendingProfileImport? = nil
    @State private var profileToEditOnPortal: ALTListedProvisioningProfile? = nil
    @State private var showAddOptions = false
    @State private var navigateToPortalProfiles = false

    /// 明确声明类型，只写 [.data] 时描述文件/zip 在选择器里会置灰。
    private var allowedImportTypes: [UTType] {
        var types: [UTType] = [.zip, .data, .item, .plainText]
        types += ["org.openssai.mobileprovision", "org.openssai.p12"]
            .compactMap { UTType($0) }
        return types
    }

    private var filteredProfiles: [ALTProvisioningProfile] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.profiles
        }
        return viewModel.profiles.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText) ||
            $0.teamName.localizedCaseInsensitiveContains(searchText) ||
            $0.uuid.uuidString.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        ZStack {
            List {
                Section(header: Text("总览")) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("总数")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("\(viewModel.profiles.count)")
                                .font(.title2)
                                .fontWeight(.bold)
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("可签名")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("\(viewModel.readyCount)")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundColor(.green)
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("开发者账号")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("\(viewModel.portalCount)")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundColor(.blue)
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("缺证书")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("\(viewModel.profiles.count - viewModel.readyCount)")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundColor(viewModel.profiles.count - viewModel.readyCount > 0 ? .orange : .secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(
                    header: Text("描述文件（\(filteredProfiles.count)）"),
                    footer: Text("描述文件决定应用权限、可用设备和到期时间。付费证书的描述文件要和配对的 p12 一起导入才能签名。")
                ) {
                    if filteredProfiles.isEmpty {
                        if viewModel.isLoading {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        } else {
                            Text(searchText.isEmpty ? "还没有描述文件。点右上角 + 导入，或下拉刷新。" : "没有找到符合的描述文件。")
                                .foregroundColor(.secondary)
                                .font(.subheadline)
                        }
                    } else {
                        ForEach(filteredProfiles, id: \.uuid) { profile in
                            NavigationLink(destination: ProvisioningProfileDetailView(profile: profile, profileURL: ProfileManager.shared.profileURL(for: profile.uuid), certificatesViewModel: certificatesViewModel)) {
                                ProfileManagementRowView(profile: profile, isRemote: viewModel.isRemoteProfile(profile), formatDate: formatDate)
                            }
                            #if !os(tvOS)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                SwiftUI.Button(role: .destructive) {
                                    promptDelete(profile)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                if viewModel.canEditProfileOnPortal(profile) {
                                    SwiftUI.Button {
                                        if let listed = viewModel.listedProfile(for: profile.uuid) {
                                            profileToEditOnPortal = listed
                                        }
                                    } label: {
                                        Label("编辑", systemImage: "pencil")
                                    }
                                    .tint(.blue)
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                SwiftUI.Button {
                                    shareProfile(profile)
                                } label: {
                                    Label("分享", systemImage: "square.and.arrow.up")
                                }
                                .tint(.blue)
                            }
                            #endif
                            .contextMenu {
                                if viewModel.canEditProfileOnPortal(profile) {
                                    SwiftUI.Button {
                                        if let listed = viewModel.listedProfile(for: profile.uuid) {
                                            profileToEditOnPortal = listed
                                        }
                                    } label: {
                                        Label("在开发者网站编辑", systemImage: "pencil")
                                    }
                                }
                                SwiftUI.Button {
                                    shareProfile(profile)
                                } label: {
                                    Label("分享描述文件", systemImage: "square.and.arrow.up")
                                }
                                SwiftUI.Button(role: .destructive) {
                                    promptDelete(profile)
                                } label: {
                                    Label("删除描述文件", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            #if !os(tvOS)
            .listStyle(InsetGroupedListStyle())
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索描述文件")
            #else
            .listStyle(GroupedListStyle())
            #endif

            if let message = viewModel.toastMessage {
                VStack {
                    Spacer()
                    Text(message)
                        .font(.footnote)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(.systemGray6))
                        .foregroundColor(.primary)
                        .cornerRadius(20)
                        .shadow(radius: 6)
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.easeInOut, value: viewModel.toastMessage)
            }
        }
        .navigationTitle("描述文件")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    showAddOptions = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("导入描述文件")
            }
        }
        .onAppear {
            viewModel.loadProfiles(isPullToRefresh: false)
        }
        .refreshable {
            viewModel.loadProfiles(isPullToRefresh: true)
        }
        #if !os(tvOS)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: allowedImportTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                // 立刻同步复制：security-scoped 地址延迟后失效，
                // 正是 #115 描述文件/zip 选了没反应的根因之一。
                let copied = urls.map { CertificatesViewModel.copyToTemporary($0) ?? $0 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    for url in copied { handleFileSelected(at: url) }
                }
            case .failure:
                viewModel.showToast("没选上文件，请重新选择")
            }
        }
        .sheet(isPresented: Binding<Bool>(
            get: { profileToShareURL != nil },
            set: { if !$0 { profileToShareURL = nil } }
        )) {
            if let url = profileToShareURL {
                ActivityViewController(activityItems: [url])
            }
        }
        #endif
        .sheet(item: $profileToEditOnPortal) { listed in
            NavigationView {
                ProfilePortalDetailView(profile: listed, viewModel: devServicesViewModel, presentingViewController: presentingViewController)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SwiftUI.Button("完成") {
                                profileToEditOnPortal = nil
                                viewModel.loadProfiles(isPullToRefresh: true)
                            }
                        }
                    }
            }
        }
        .alert(item: $pendingImport) { pending in
            switch pending.analysis {
            case .signable(let certName, _):
                return Alert(
                    title: Text("关联签名证书？"),
                    message: Text("找到配对的签名证书「\(certName)」，关联后就能用它签名。"),
                    primaryButton: .default(Text("关联并保存")) {
                        commitImport(pending.profile)
                    },
                    secondaryButton: .cancel()
                )
            case .publicOnly(let certName, _):
                return Alert(
                    title: Text("还差配对证书"),
                    message: Text("找到配对的签名证书「\(certName)」，关联后就能用它签名。"),
                    primaryButton: .destructive(Text("照样导入")) {
                        commitImport(pending.profile)
                    },
                    secondaryButton: .cancel()
                )
            case .noMatch(let count):
                return Alert(
                    title: Text("没有配对的签名证书"),
                    message: Text("这个描述文件里有 \(count) 张开发者证书，但本机还没有配对的 p12。导入后暂时签不了名，补上 p12 即可。"),
                    primaryButton: .destructive(Text("照样导入")) {
                        commitImport(pending.profile)
                    },
                    secondaryButton: .cancel()
                )
            }
        }
        .alert(isPresented: $showDeleteConfirmation) {
            Alert(
                title: Text("删除本机描述文件？"),
                message: Text("确定删除本机的「\(profileToDelete?.name ?? "这个描述文件")」吗？用它的应用会恢复默认。"),
                primaryButton: .destructive(Text("删除")) {
                    if let target = profileToDelete {
                        Task {
                            await viewModel.deleteProfile(target, alsoDeleteFromPortal: false)
                        }
                    }
                },
                secondaryButton: .cancel()
            )
        }
        .alert("Delete Portal Profile?", isPresented: $showPortalDeleteConfirmation) {
            SwiftUI.Button("网站和本机都删", role: .destructive) {
                if let target = profileToDelete {
                    Task {
                        await viewModel.deleteProfile(target, alsoDeleteFromPortal: true)
                    }
                }
            }
            SwiftUI.Button("只删本机") {
                if let target = profileToDelete {
                    Task {
                        await viewModel.deleteProfile(target, alsoDeleteFromPortal: false)
                    }
                }
            }
            SwiftUI.Button("取消", role: .cancel) {}
        } message: {
            Text("'\((profileToDelete?.name ?? "This profile"))' exists on the Apple Developer Portal. Do you want to delete it from Apple's servers as well, or only delete the local cache?")
        }
        .alert("出错了", isPresented: $viewModel.showErrorAlert) {
            SwiftUI.Button("知道了", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "出了点问题，请重试。")
        }
        .confirmationDialog("导入描述文件", isPresented: $showAddOptions, titleVisibility: .visible) {
            SwiftUI.Button("从文件导入") {
                importProfileAction()
            }
            SwiftUI.Button("在开发者网站创建") {
                Task {
                    await devServicesViewModel.loadAll(presentingViewController: presentingViewController)
                }
                navigateToPortalProfiles = true
            }
            SwiftUI.Button("取消", role: .cancel) {}
        }
        .onChange(of: navigateToPortalProfiles) { isActive in
            if !isActive {
                viewModel.loadProfiles(isPullToRefresh: true)
            }
        }
        .background(
            NavigationLink(
                destination: ProfilesListView(viewModel: devServicesViewModel, presentingViewController: presentingViewController),
                isActive: $navigateToPortalProfiles
            ) {
                EmptyView()
            }
            .hidden()
        )
    }

    private func handleFileSelected(at url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            let expanded = CertificatesViewModel.expandCertificateZipDetailed(url)
            if let error = expanded.error {
                viewModel.showToast("zip \(error)")
                return
            }
            let files = expanded.files
            let profileFiles = files.filter { $0.pathExtension.lowercased() == "mobileprovision" }
            let certFiles = files.filter {
                ["p12", "pfx", "pkcs12", "txt"].contains($0.pathExtension.lowercased())
            }
            if profileFiles.isEmpty && certFiles.isEmpty {
                viewModel.showToast("zip 里没有描述文件或证书")
                return
            }
            // zip 里的 p12 + 密码 txt 交给证书导入一起处理。
            if !certFiles.isEmpty {
                certificatesViewModel.startBulkImport(urls: certFiles)
            }
            var imported = 0
            for file in profileFiles {
                if importProfileFile(at: file) { imported += 1 }
            }
            if imported > 0 {
                viewModel.loadProfiles(isPullToRefresh: false)
                viewModel.showToast("已导入 \(imported) 个描述文件")
            }
            return
        }
        if ["p12", "pfx", "pkcs12"].contains(ext) {
            certificatesViewModel.startBulkImport(urls: [url])
            viewModel.showToast("证书导入中，输完密码即可")
            return
        }
        // 单个描述文件：直接导入，成功/失败都给中文提示。
        if importProfileFile(at: url) {
            viewModel.loadProfiles(isPullToRefresh: false)
        }
    }

    @discardableResult
    private func importProfileFile(at url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let profile = try ALTProvisioningProfile(data: data)
            _ = try ProfileManager.shared.importProfile(data: profile.data)
            let ready = ProfileManager.shared.isProfileReadyToSign(profile)
            viewModel.showToast(ready
                ? "描述文件已导入：\(profile.name)，可以签名了"
                : "描述文件已导入：\(profile.name)，还差配对的 p12 证书")
            return true
        } catch {
            viewModel.showToast("描述文件导入失败：\(error.localizedDescription)")
            return false
        }
    }

    private func commitImport(_ profile: ALTProvisioningProfile) {
        do {
            _ = try ProfileManager.shared.importProfile(data: profile.data)
            viewModel.loadProfiles(isPullToRefresh: false)
            viewModel.showToast("已导入 \(profile.name)")
        } catch {
            viewModel.showToast("描述文件导入失败，请确认文件没损坏")
        }
    }

    private func promptDelete(_ profile: ALTProvisioningProfile) {
        profileToDelete = profile
        if viewModel.isRemoteProfile(profile) {
            showPortalDeleteConfirmation = true
        } else {
            showDeleteConfirmation = true
        }
    }

    private func importProfileAction() {
        #if !os(tvOS)
        showFileImporter = true
        #else
        guard let topVC = presentingViewController ?? UIApplication.shared.topViewController() else { return }
        TVWebFileTransferManager.shared.startImport(
            acceptedExtensions: ["mobileprovision", "zip", "p12"],
            title: "导入描述文件",
            presentingVC: topVC
        ) { fileURL in
            guard let fileURL = fileURL else { return }
            handleFileSelected(at: fileURL)
        }
        #endif
    }

    private func shareProfile(_ profile: ALTProvisioningProfile) {
        let fileURL = ProfileManager.shared.profileURL(for: profile.uuid)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        #if !os(tvOS)
        profileToShareURL = fileURL
        #else
        guard let topVC = presentingViewController ?? UIApplication.shared.topViewController() else { return }
        TVWebFileTransferManager.shared.startExport(
            fileURL: fileURL,
            title: "Export Provisioning Profile",
            presentingVC: topVC,
            completion: nil
        )
        #endif
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

private struct ProfileManagementRowView: View {
    let profile: ALTProvisioningProfile
    let isRemote: Bool
    let formatDate: (Date) -> String

    private var isExpired: Bool {
        profile.expirationDate < Date()
    }

    private var matchingCert: ALTCertificate? {
        ProfileManager.shared.getMatchingCertificate(for: profile)
    }

    private var assignedApps: [String] {
        ProfileManager.shared.getAppsUsingProfile(uuid: profile.uuid)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(profile.name)
                    .font(.headline)
                Spacer()
                if isRemote {
                    HStack(spacing: 3) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 8))
                        Text("开发者账号")
                            .fontWeight(.medium)
                    }
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.15))
                    .foregroundColor(.blue)
                    .cornerRadius(6)
                } else {
                    HStack(spacing: 3) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 8))
                        Text("本机")
                            .fontWeight(.medium)
                    }
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15))
                    .foregroundColor(.secondary)
                    .cornerRadius(6)
                }

                if isExpired {
                    Text("已过期")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.15))
                        .foregroundColor(.red)
                        .cornerRadius(6)
                } else if matchingCert != nil {
                    Text("可签名")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.15))
                        .foregroundColor(.green)
                        .cornerRadius(6)
                } else {
                    Text("缺证书")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15))
                        .foregroundColor(.orange)
                        .cornerRadius(6)
                }
                Text("到期：\(formatDate(profile.expirationDate))")
                    .font(.caption)
                    .foregroundColor(isExpired ? .red : .secondary)
            }

            HStack {
                Text(profile.bundleIdentifier)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                Text(profile.teamName)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            if let cert = matchingCert {
                HStack(spacing: 4) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                    Text("签名证书：\(cert.name)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            if !assignedApps.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "app.badge.checkmark")
                        .font(.system(size: 9))
                        .foregroundColor(.blue)
                    Text("已用于：\(assignedApps.joined(separator: "、"))")
                        .font(.system(size: 10))
                        .foregroundColor(.blue)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
