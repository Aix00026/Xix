//
//  PairingFileManagementView.swift
//  SideStore
//
//  Created by Magesh K on 19/09/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers
import MinimuxerCommon

private extension Color {
    // Shell cards and dividers (Color.shellCard / .shellSeparator live in
    // AltStore/Shell/ShellSwiftUI.swift); the old names stay so the view
    // body below is untouched.
    static let settingsRowBackground = Color.shellCard
    static let settingsDivider = Color.shellSeparator
}

struct PairingFileManagementView: View {
    @StateObject private var viewModel = PairingFileManagementViewModel()
    /// Bumped on appear so the rows below re-read the real pairing files
    /// on disk instead of showing whatever was true when first built.
    @State private var refreshTick = 0
    @State private var deviceUDID: String? = nil
    @State private var udidFetchFailed = false
    @State private var udidErrorText: String? = nil

    /// 无线配对 = Remote Pairing 配对文件真实存在；电脑配对 = Lockdown
    /// 配对文件真实存在。没配过就是未配对，不写死。
    private var wirelessPaired: Bool {
        _ = refreshTick
        return PairingFileManager.shared.hasPairingFile(for: .rppairing)
    }
    private var computerPaired: Bool {
        _ = refreshTick
        return PairingFileManager.shared.hasPairingFile(for: .lockdown)
    }

    @ViewBuilder
    private func pairingStatusText(paired: Bool) -> some View {
        Text(paired ? "已配对" : "未配对")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(paired ? .green : Color.shellSecondaryText)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                activeProtocolSection
                pairingMethodsSection
                statusCardSection
                managementSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color.shellBackground.ignoresSafeArea())
        .navigationTitle("设备")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    viewModel.toggleGlobalHide()
                } label: {
                    Image(systemName: viewModel.isGlobalHideActive ? "eye.slash" : "eye")
                }
                .accessibilityLabel("显示或隐藏敏感信息")
            }
        }
        .onAppear {
            viewModel.refresh()
            refreshTick += 1
            loadDeviceUDID()
        }
        #if !os(tvOS)
        .fileImporter(
            isPresented: $viewModel.showFileImporter,
            allowedContentTypes: viewModel.allowedPairingTypes
        ) { result in
            viewModel.handleImportResult(result)
        }
        #endif
        .alert(item: $viewModel.activeAlert) { alert in
            switch alert {
            case .deleteConfirmation(let proto):
                return Alert(
                    title: Text("删除配对文件？"),
                    message: Text(proto == .rppairing ? "确定删除无线配对文件吗？删了要重新配对。" : "确定删除电脑配对文件吗？删了要重新导入。"),
                    primaryButton: .destructive(Text("删除")) {
                        viewModel.deletePairingFile(for: proto)
                    },
                    secondaryButton: .cancel()
                )
            case .resetConfirmation:
                return Alert(
                    title: Text("重置配对？"),
                    message: Text("会删掉无线配对和电脑配对的全部凭据，之后要重新配对并重启 Xix。"),
                    primaryButton: .destructive(Text("删除并重置")) {
                        viewModel.resetAllPairingFiles()
                    },
                    secondaryButton: .cancel()
                )
            case .resetCompleted:
                return Alert(
                    title: Text("已重置配对"),
                    message: Text("配对文件已全部删除，请重启 Xix 后重新配对。"),
                    dismissButton: .default(Text("知道了"))
                )
            case .importError(let msg):
                return Alert(
                    title: Text("导入失败"),
                    message: Text(msg),
                    dismissButton: .default(Text("知道了"))
                )
            }
        }
    }

    private var activeProtocolSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("当前配对方式")
                .font(.shellSectionTitle)
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                HStack {
                    Text("正在使用")
                        .font(.system(size: 16))
                        .foregroundColor(Color.shellPrimaryText)

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(ledColor(for: viewModel.activeProtocol))
                            .frame(width: 7, height: 7)
                            .shadow(color: ledColor(for: viewModel.activeProtocol).opacity(0.8), radius: 3)

                        Text(activeProtocolTagText(for: viewModel.activeProtocol))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.shellPrimaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.shellCardHighlighted))
                }
                .padding(.horizontal, 16)
                .frame(height: 50)

                Divider()
                    .background(Color.settingsDivider)
                    .padding(.horizontal, 16)

                HStack {
                    Text("优先使用")
                        .font(.system(size: 16))
                        .foregroundColor(Color.shellPrimaryText)

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(effectivePreferred != nil ? ledColor(for: effectivePreferred!) : Color.gray)
                            .frame(width: 7, height: 7)
                            .shadow(color: (effectivePreferred != nil ? ledColor(for: effectivePreferred!) : Color.gray).opacity(0.8), radius: 3)

                        Text(effectivePreferred != nil ? activeProtocolTagText(for: effectivePreferred!) : "无")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.shellPrimaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.shellCardHighlighted))
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .contextMenu {
                    if effectivePreferred != nil {
                        SwiftUI.Button(role: .destructive) {
                            viewModel.clearPreferred()
                        } label: {
                            Label("取消优先", systemImage: "star.slash")
                        }
                    }
                }
            }
            .background(Color.settingsRowBackground)
            .cornerRadius(ShellSwiftUI.cardCornerRadius)
        }
    }

    private var effectivePreferred: PairingProtocol? {
        _ = refreshTick
        return PairingFileManager.shared.effectivePreferredProtocol
    }

    /// 已配对就把设备号取出来显示：先钥匙串缓存，再电脑配对文件，
    /// 最后运行时向设备取（无线配对文件本身不带 UDID，#115 只读
    /// 钥匙串缓存所以一直写「配对后显示」）。
    private func loadDeviceUDID() {
        // 未配对不显示；缓存只认真 UDID 形态，旧版误存的证书号清掉
        guard wirelessPaired || computerPaired else {
            deviceUDID = nil
            return
        }
        if let cached = PairingFileManager.normalizedUDID(Keychain.shared.deviceUDID) {
            deviceUDID = cached
            return
        }
        if Keychain.shared.deviceUDID != nil {
            Keychain.shared.deviceUDID = nil
        }
        if let lockdown = PairingFileManager.shared.lockdownUDID() {
            deviceUDID = lockdown
            Keychain.shared.deviceUDID = lockdown
            return
        }
        Task { @MainActor in
            do {
                deviceUDID = try await PairingFileManager.shared.resolveUDID()
                udidFetchFailed = false
                udidErrorText = nil
            } catch {
                udidFetchFailed = true
                udidErrorText = error.localizedDescription
                debugLog("[Pairing] fetch UDID for display failed: \(error)")
            }
        }
    }

    private var pairingFilesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PAIRING FILES")
                .font(.shellSectionTitle)
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)

            VStack(spacing: 12) {
                ForEach(viewModel.supportedProtocols.filter { $0 != .rppairing }, id: \.rawValue) { proto in
                    pairingFileCard(for: proto)
                }
            }
        }
    }

    private func pairingFileCard(for proto: PairingProtocol) -> some View {
        let fileURL = PairingFileManager.shared.effectivePairingFileURL(for: proto)
        let metadata = PairingFileManager.shared.metadata(for: proto)
        let isInstalled = metadata.exists
        let content = isInstalled ? PairingFileManager.shared.fetchPairingFile(for: proto) : nil

        let parsed = content != nil ? (try? PairingFileManager.shared.parse(content: content!, preferred: proto)) : nil
        let remoteRP = parsed as? RPPairingFile
        let lockdown = parsed as? LockdownPairingFile
        let isValid = parsed != nil

        let fileSize = metadata.size
        let creationDate = metadata.creationDate
        let modDate = metadata.modificationDate

        return VStack(alignment: .leading, spacing: 0) {
            if isInstalled {
                NavigationLink(destination: PairingFileDetailView(mode: proto)) {
                    installedCardHeader(for: proto, isValid: isValid)
                }
                .contextMenu {
                    if isValid {
                        if UserDefaults.standard.isMinimuxerBackendHotswapEnabled && proto != viewModel.activeProtocol {
                            SwiftUI.Button {
                                Task {
                                    await viewModel.activate(proto: proto)
                                }
                            } label: {
                                Label("Activate", systemImage: "bolt.fill")
                            }
                        }

                        if proto != effectivePreferred {
                            SwiftUI.Button {
                                viewModel.setPreferred(proto: proto)
                            } label: {
                                Label("Set as Preferred", systemImage: "star.fill")
                            }
                        } else {
                            SwiftUI.Button {
                                viewModel.clearPreferred()
                            } label: {
                                Label("Remove as Preferred", systemImage: "star.slash")
                            }
                        }

                        if proto == viewModel.activeProtocol {
                            SwiftUI.Button { } label: {
                                Label("Currently Active", systemImage: "checkmark.circle.fill")
                            }
                            .disabled(true)
                        }
                    }

                    SwiftUI.Button {
                        viewModel.promptImport(for: proto)
                    } label: {
                        Label("Import / Replace File", systemImage: "square.and.arrow.down")
                    }

                    SwiftUI.Button(role: .destructive) {
                        viewModel.confirmDelete(for: proto)
                    } label: {
                        Label("Delete Pairing File", systemImage: "trash")
                    }
                }

                divider

                VStack(spacing: 0) {
                    infoRow(label: NSLocalizedString("File Name", comment: ""), value: fileURL.lastPathComponent, isMonospaced: true)
                    divider
                    if proto == viewModel.activeProtocol || proto == effectivePreferred {
                        protocolStatusRow(for: proto)
                        divider
                    }
                    if proto == .rppairing {
                        if let id = remoteRP?.identifier, !id.isEmpty {
                            identifierRow(label: NSLocalizedString("Identifier", comment: ""), value: id, fieldKey: "rp_identifier")
                            divider
                        }
                        infoRow(label: NSLocalizedString("Key Material", comment: ""), value: (remoteRP?.publicKey != nil && remoteRP?.privateKey != nil) ? NSLocalizedString("Public & Private Keys OK", comment: "") : NSLocalizedString("Incomplete Keys", comment: ""))
                        divider
                    } else {
                        if let sysBUID = lockdown?.systemBUID, !sysBUID.isEmpty {
                            identifierRow(label: NSLocalizedString("SystemBUID", comment: ""), value: sysBUID, fieldKey: "lockdown_sysbuid")
                            divider
                        }
                        if let hostID = lockdown?.hostID, !hostID.isEmpty {
                            identifierRow(label: NSLocalizedString("HostID", comment: ""), value: hostID, fieldKey: "lockdown_hostid")
                            divider
                        }
                        if let udid = lockdown?.udid, !udid.isEmpty {
                            identifierRow(label: NSLocalizedString("Hardware UDID", comment: ""), value: udid, fieldKey: "lockdown_udid")
                            divider
                        }
                        if let wifi = lockdown?.wifiMACAddress, !wifi.isEmpty {
                            identifierRow(label: NSLocalizedString("WiFi MAC", comment: ""), value: wifi, fieldKey: "lockdown_wifi")
                            divider
                        }
                    }

                    infoRow(label: NSLocalizedString("File Size", comment: ""), value: ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
                    if let created = creationDate {
                        divider
                        infoRow(label: NSLocalizedString("Date Created", comment: ""), value: formatDate(created))
                    }
                    if let mod = modDate {
                        divider
                        infoRow(label: NSLocalizedString("Date Modified", comment: ""), value: formatDate(mod))
                    }
                }
            } else {
                SwiftUI.Button {
                    viewModel.promptImport(for: proto)
                } label: {
                    VStack(spacing: 0) {
                        missingCardHeader(for: proto)
                        divider
                        infoRow(label: NSLocalizedString("File Name", comment: ""), value: fileURL.lastPathComponent, isMonospaced: true)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    SwiftUI.Button {
                        viewModel.promptImport(for: proto)
                    } label: {
                        Label("Import Pairing File", systemImage: "square.and.arrow.down")
                    }
                }
            }
        }
        .background(Color.settingsRowBackground)
        .cornerRadius(ShellSwiftUI.cardCornerRadius)
    }

    private func installedCardHeader(for proto: PairingProtocol, isValid: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: proto == .rppairing ? "bolt.horizontal.circle.fill" : "lock.shield.fill")
                .font(.system(size: 22))
                .foregroundColor(proto == .rppairing ? .cyan : .green)

            Text(proto == .rppairing ? NSLocalizedString("Remote Pairing File", comment: "") : "电脑配对文件")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color.shellPrimaryText)

            Spacer()

            if isValid {
                Text("Configured")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.15))
                    .cornerRadius(6)
            } else {
                Text("Invalid")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(6)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color.shellSecondaryText)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private func missingCardHeader(for proto: PairingProtocol) -> some View {
        HStack(spacing: 12) {
            Image(systemName: proto == .rppairing ? "bolt.horizontal.circle" : "lock.shield")
                .font(.system(size: 22))
                .foregroundColor(Color.shellSecondaryText)

            Text(proto == .rppairing ? NSLocalizedString("Remote Pairing File", comment: "") : "电脑配对文件")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color.shellPrimaryText)

            Spacer()

            Text("Missing")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.15))
                .cornerRadius(6)

            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.accentColor)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private func identifierRow(label: String, value: String, fieldKey: String) -> some View {
        let isRevealed = !viewModel.isGlobalHideActive || viewModel.revealedFieldKeys.contains(fieldKey)
        let displayValue = isRevealed ? value : "••••••••••••••••"

        return SwiftUI.Button {
            viewModel.toggleReveal(for: fieldKey)
        } label: {
            HStack {
                Text(label)
                    .font(.system(size: 14))
                    .foregroundColor(Color.shellSecondaryText)
                Spacer()
                Text(displayValue)
                    .font(.system(size: 13, weight: .medium, design: isRevealed ? .monospaced : .default))
                    .foregroundColor(Color.shellPrimaryText)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
        }
        .buttonStyle(.plain)
    }

    private func infoRow(label: String, value: String, isMonospaced: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14))
                .foregroundColor(Color.shellSecondaryText)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium, design: isMonospaced ? .monospaced : .default))
                .foregroundColor(Color.shellPrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    @ViewBuilder
    private func protocolStatusRow(for proto: PairingProtocol) -> some View {
        HStack {
            Text("Status")
                .font(.system(size: 14))
                .foregroundColor(Color.shellSecondaryText)

            Spacer()

            HStack(spacing: 8) {
                if proto == viewModel.activeProtocol {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(ledColor(for: proto))
                            .frame(width: 7, height: 7)
                            .shadow(color: ledColor(for: proto).opacity(0.8), radius: 3)

                        Text("Active")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.shellPrimaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.shellCardHighlighted))
                }

                if proto == effectivePreferred {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 7, height: 7)
                            .shadow(color: Color.yellow.opacity(0.8), radius: 3)

                        Text("Preferred")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.shellPrimaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.shellCardHighlighted))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var pairingMethodsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("配对方式")
                .font(.shellSectionTitle)
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                NavigationLink(destination: WirelessPairView()) {
                    HStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.shellPrimaryText)
                        Text("无线配对")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(Color.shellPrimaryText)
                        Spacer()
                        pairingStatusText(paired: wirelessPaired)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color.shellSecondaryText)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                }

                divider

                SwiftUI.Button {
                    viewModel.showFileImporter = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.shellPrimaryText)
                        Text("电脑配对")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(Color.shellPrimaryText)
                        Spacer()
                        pairingStatusText(paired: computerPaired)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color.shellSecondaryText)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                }

                #if os(iOS)
                divider

                NavigationLink(destination: PairingTutorialView()) {
                    HStack(spacing: 12) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.shellPrimaryText)
                        Text("配对教程")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(Color.shellPrimaryText)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color.shellSecondaryText)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                }
                #endif
            }
            .background(Color.settingsRowBackground)
            .cornerRadius(ShellSwiftUI.cardCornerRadius)
        }
    }

    private var statusCardSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("状态")
                .font(.shellSectionTitle)
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 10) {
                // 全部按真实状态显示：配对文件在不在、回环开没开。
                Label(wirelessPaired ? "无线配对已完成" : "无线配对未完成",
                      systemImage: wirelessPaired ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundColor(wirelessPaired ? .green : Color.shellSecondaryText)
                Label(computerPaired ? "电脑配对已完成" : "电脑配对未完成",
                      systemImage: computerPaired ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundColor(computerPaired ? .green : Color.shellSecondaryText)
                Label(ConnectionConfig.shared.useLocalVPN ? "回环隧道已开启" : "回环隧道未开启",
                      systemImage: ConnectionConfig.shared.useLocalVPN ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundColor(ConnectionConfig.shared.useLocalVPN ? .green : Color.shellSecondaryText)
                Text("UDID：\(deviceUDID ?? (udidFetchFailed ? "读取失败" : (wirelessPaired || computerPaired ? "正在读取…" : "配对后显示")))")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.shellSecondaryText)
                if deviceUDID == nil, let udidErrorText {
                    Text(udidErrorText)
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.settingsRowBackground)
            .cornerRadius(ShellSwiftUI.cardCornerRadius)
        }
    }

    private var managementSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("管理")
                .font(.shellSectionTitle)
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                SwiftUI.Button(action: {
                    viewModel.confirmReset()
                }) {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.counterclockwise.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.red)
                        Text("重置配对文件")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.red)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                }
            }
            .background(Color.settingsRowBackground)
            .cornerRadius(ShellSwiftUI.cardCornerRadius)

            Text("重置会删掉无线配对和电脑配对的凭据，之后要重新配对并重启 Xix。")
                .font(.system(size: 12))
                .foregroundColor(Color.shellSecondaryText)
                .padding(.horizontal, 4)
                .padding(.top, 4)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.settingsDivider)
            .frame(height: 1)
            .padding(.leading, 16)
    }

    private func ledColor(for proto: PairingProtocol) -> Color {
        switch proto {
        case .lockdown:
            return .green
        case .rppairing:
            return .cyan
        case .unknown:
            return .orange
        }
    }

    private func activeProtocolTagText(for proto: PairingProtocol) -> String {
        switch proto {
        case .lockdown:
            return "电脑配对"
        case .rppairing:
            return "无线配对"
        case .unknown:
            return "未配对"
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
