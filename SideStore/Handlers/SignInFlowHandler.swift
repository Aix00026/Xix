//
//  SignInFlowHandler.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import UIKit
import SideSign

/// The credential-prompt contract shared by the shell login screen (iOS,
/// `ShellAuthenticationViewController`) and the storyboard login screen
/// (tvOS, `AuthenticationViewController`). SignInFlowHandler drives either
/// one through this protocol.
private protocol CredentialPrompting: UIViewController {
    var authenticationHandler: ((String, String, @escaping (Result<(ALTAccount, ALTAppleAPISession), Error>) -> Void) -> Void)? { get set }
    var completionHandler: (((ALTAccount, ALTAppleAPISession, String)?) -> Void)? { get set }
}

extension AuthenticationViewController: CredentialPrompting {}
#if os(iOS)
extension ShellAuthenticationViewController: CredentialPrompting {}
#endif

class SignInFlowHandler: AnyObject, SignInHandler, AnisetteServerHandler {

    private weak var presentingViewController: UIViewController?
    private weak var presentedAuthVC: UIViewController?

    private var credentialsContinuation: CheckedContinuation<(String, String), Error>?
    private var activeAuthCompletionHandler: ((Result<(ALTAccount, ALTAppleAPISession), Error>) -> Void)?
    var showsDoItLater: Bool = false

    private lazy var navigationController: UINavigationController = {
        let navigationController = UINavigationController(navigationBarClass: NavigationBar.self, toolbarClass: nil)
        navigationController.isModalInPresentation = true
        navigationController.navigationBar.prefersLargeTitles = true
        #if os(iOS)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = ShellTheme.background
        appearance.shadowColor = nil
        appearance.titleTextAttributes = [.foregroundColor: ShellTheme.primaryText]
        appearance.largeTitleTextAttributes = [.foregroundColor: ShellTheme.primaryText]
        navigationController.navigationBar.standardAppearance = appearance
        navigationController.navigationBar.scrollEdgeAppearance = appearance
        navigationController.navigationBar.compactAppearance = appearance
        navigationController.navigationBar.tintColor = ShellTheme.accentColor
        #endif
        return navigationController
    }()
    
    init(presentingViewController: UIViewController?) {
        self.presentingViewController = presentingViewController
    }

    private var isPresenterAvailable: Bool {
        return self.presentingViewController != nil || self.navigationController.presentingViewController != nil
    }

    private var activePresenter: UIViewController? {
        if self.navigationController.presentingViewController != nil {
            return self.navigationController
        }
        return self.presentingViewController?.presentedViewController ?? self.presentingViewController
    }
    
    @MainActor
    func credentials() async throws -> (String, String) {
        guard let presentingViewController = self.presentingViewController else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot prompt for credentials because presentingViewController is nil")
        }
        
        if let _ = self.presentedAuthVC {
            return try await withCheckedThrowingContinuation { continuation in
                self.credentialsContinuation = continuation
            }
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            self.credentialsContinuation = continuation

            #if os(iOS)
            let authVC: CredentialPrompting = ShellAuthenticationViewController()
            #else
            let storyboard = UIStoryboard(name: "Authentication", bundle: nil)
            let authVC: CredentialPrompting = storyboard.instantiateViewController(withIdentifier: "authenticationViewController") as! AuthenticationViewController
            #endif
            self.presentedAuthVC = authVC
            
            authVC.authenticationHandler = { [weak self] (appleID, password, completionHandler) in
                guard let self = self else { return }
                self.activeAuthCompletionHandler = completionHandler
                if let credsContinuation = self.credentialsContinuation {
                    self.credentialsContinuation = nil
                    credsContinuation.resume(returning: (appleID, password))
                }
            }
            
            authVC.completionHandler = { [weak self] (result) in
                guard let self = self else { return }
                if result == nil {
                    // Cancelled
                    if let credsContinuation = self.credentialsContinuation {
                        self.credentialsContinuation = nil
                        credsContinuation.resume(throwing: OperationError.cancelled)
                    }
                    self.presentedAuthVC = nil
                    
                    if self.navigationController.presentingViewController != nil {
                        self.navigationController.dismiss(animated: true)
                    }
                } else {
                    // Success (dismissed)
                    self.presentedAuthVC = nil
                }
            }
            
            #if os(iOS)
            self.navigationController.view.tintColor = ShellTheme.accentColor
            #else
            self.navigationController.view.tintColor = .altInvertedPrimary
            #endif
            self.navigationController.setViewControllers([authVC], animated: false)
            presentingViewController.present(self.navigationController, animated: true)
        }
    }
    
    @MainActor
    func handleSignInResult(_ result: Result<(ALTAccount, ALTAppleAPISession), Error>) async {
        if let completionHandler = self.activeAuthCompletionHandler {
            self.activeAuthCompletionHandler = nil
            switch result {
            case .success((let account, let session)):
                completionHandler(.success((account, session)))
            case .failure(let error):
                completionHandler(.failure(error))
            }
        }
    }
    
    @MainActor
    func verificationCode(for request: TwoFactorRequest) async throws -> TwoFactorResponse {
        guard self.isPresenterAvailable else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot prompt for 2FA verification code because presenting view controller is unavailable")
        }

        let errorMessage: String? = request.error

        if let errorMessage, !errorMessage.isEmpty {
            let shouldRetry = try await showErrorRetryAlert(message: errorMessage)
            guard shouldRetry else {
                return .cancel
            }
        }

        switch request {
        case .selectDeliveryMethod(let preferredMode, let phoneNumbers):
            return try await withCheckedThrowingContinuation { continuation in
                self.showDeliveryMethodDialog(
                    preferredMode: preferredMode,
                    phoneNumbers: phoneNumbers,
                    activeID: phoneNumbers.first?.id ?? "",
                    continuation: continuation
                )
            }

        case .trustedDevice:
            return try await promptCodeEntry(
                title: NSLocalizedString("Please enter the 6-digit verification code that was sent to your Apple devices.", comment: ""),
                phoneNumbers: [],
                activePhoneID: "",
                currentDeliveryMode: nil,
                isTrustedDevice: true
            )

        case .sms(let phoneNumbers, let activeID, _):
            let activePhone = phoneNumbers.first(where: { $0.id == activeID })
            let title: String
            if let activePhone, !activePhone.number.isEmpty {
                title = String(format: NSLocalizedString("Please enter the 6-digit verification code sent via SMS to %@.", comment: ""), activePhone.number)
            } else {
                title = NSLocalizedString("Please enter the 6-digit verification code sent via SMS to your phone.", comment: "")
            }
            return try await promptCodeEntry(
                title: title,
                phoneNumbers: phoneNumbers,
                activePhoneID: activeID,
                currentDeliveryMode: .sms,
                isTrustedDevice: false
            )

        case .voice(let phoneNumbers, let activeID, _):
            let activePhone = phoneNumbers.first(where: { $0.id == activeID })
            let title: String
            if let activePhone, !activePhone.number.isEmpty {
                title = String(format: NSLocalizedString("Please enter the 6-digit verification code sent via phone call to %@.", comment: ""), activePhone.number)
            } else {
                title = NSLocalizedString("Please enter the 6-digit verification code sent via phone call.", comment: "")
            }
            return try await promptCodeEntry(
                title: title,
                phoneNumbers: phoneNumbers,
                activePhoneID: activeID,
                currentDeliveryMode: .voice,
                isTrustedDevice: false
            )
        }
    }

    @MainActor
    private func showErrorRetryAlert(message: String) async throws -> Bool {
        return try await withCheckedThrowingContinuation { continuation in
            let alert = UIAlertController(
                title: NSLocalizedString("Verification Failed", comment: ""),
                message: message,
                preferredStyle: .alert
            )
            
            alert.addAction(UIAlertAction(title: NSLocalizedString("Retry", comment: ""), style: .default) { _ in
                continuation.resume(returning: true)
            })

            alert.addAction(UIAlertAction(title: systemLocalizedString("Cancel"), style: .cancel) { _ in
                continuation.resume(returning: false)
            })

            self.present(alert)
        }
    }

    @MainActor
    func accountRepair(url: URL, message: String) async -> AccountRepairDecision {
        guard self.isPresenterAvailable else {
            return .cancel
        }

        return await withCheckedContinuation { continuation in
            let appleAccountURL = AppConstants.URLs.appleAccount
            let baseMessage = message.isEmpty ? AppConstants.defaultAccountRepairMessage : message
            let displayMessage = """
                \(baseMessage)

                \(NSLocalizedString("Warning: Repeatedly skipping this without completing required verification or terms may lead to your account being restricted by Apple over time.", comment: ""))
                """

            let alert = UIAlertController(
                title: NSLocalizedString("Account Repair Required", comment: ""),
                message: displayMessage,
                preferredStyle: .alert
            )

            alert.addAction(UIAlertAction(title: NSLocalizedString("Open Developer Account", comment: ""), style: .default) { [weak self] _ in
                self?.activePresenter?.openWebURL(url)
                continuation.resume(returning: .cancel)
            })

            alert.addAction(UIAlertAction(title: NSLocalizedString("Open Apple Account", comment: ""), style: .default) { [weak self] _ in
                self?.activePresenter?.openWebURL(appleAccountURL)
                continuation.resume(returning: .cancel)
            })

            alert.addAction(UIAlertAction(title: NSLocalizedString("Skip & Continue", comment: ""), style: .default) { _ in
                continuation.resume(returning: .proceed)
            })

            alert.addAction(UIAlertAction(title: systemLocalizedString("Cancel"), style: .cancel) { _ in
                continuation.resume(returning: .cancel)
            })

            self.present(alert)
        }
    }

    @MainActor
    private func promptCodeEntry(title: String,
                                 phoneNumbers: [TrustedPhoneNumber],
                                 activePhoneID: String,
                                 currentDeliveryMode: TwoFactorDeliveryMode?,
                                 isTrustedDevice: Bool) async throws -> TwoFactorResponse
    {
        return try await withCheckedThrowingContinuation { continuation in
            var secondary: [(String, () -> Void)] = []
            if isTrustedDevice {
                secondary.append((NSLocalizedString("Other Options…", comment: ""), { [weak self] in
                    guard let self = self else { continuation.resume(returning: .cancel); return }
                    self.showDeliveryMethodDialog(preferredMode: .sms, phoneNumbers: phoneNumbers, activeID: activePhoneID, continuation: continuation)
                }))
            } else if let mode = currentDeliveryMode {
                let resendTitle = (mode == .sms)
                    ? NSLocalizedString("Resend SMS", comment: "")
                    : NSLocalizedString("Call Again", comment: "")
                secondary.append((resendTitle, {
                    if case .voice = mode { return continuation.resume(returning: .requestVoice(phoneID: activePhoneID)) }
                    if case .sms = mode { return continuation.resume(returning: .requestSMS(phoneID: activePhoneID)) }
                }))
                secondary.append((NSLocalizedString("Other Options…", comment: ""), { [weak self] in
                    guard let self = self else { continuation.resume(returning: .cancel); return }
                    self.showDeliveryMethodDialog(preferredMode: .trustedDevice, phoneNumbers: phoneNumbers, activeID: activePhoneID, continuation: continuation)
                }))
                if phoneNumbers.count > 1 {
                    secondary.append((NSLocalizedString("Choose Different Number", comment: ""), { [weak self] in
                        guard let self = self else { continuation.resume(returning: .cancel); return }
                        self.showPhoneNumberSelectionDialog(phoneNumbers: phoneNumbers, activeID: activePhoneID, mode: mode, continuation: continuation)
                    }))
                }
            }
            let vc = XixTwoFactorCodeViewController(title: title, secondaryActions: secondary) { response in
                continuation.resume(returning: response)
            }
            self.presentModal(vc)
        }
    }

    @MainActor
    private func showDeliveryMethodDialog(preferredMode: TwoFactorDeliveryMode,
                                          phoneNumbers: [TrustedPhoneNumber],
                                          activeID: String,
                                          continuation: CheckedContinuation<TwoFactorResponse, Error>)
    {
        let options: [(symbol: String, title: String, recommended: Bool, action: () -> Void)] = [
            ("iphone", NSLocalizedString("Apple Devices", comment: ""), preferredMode == .trustedDevice, {
                continuation.resume(returning: .requestTrustedDevice)
            }),
            ("message.fill", NSLocalizedString("Text Message (SMS)", comment: ""), preferredMode == .sms, { [weak self] in
                guard let self = self else { continuation.resume(returning: .cancel); return }
                if phoneNumbers.count > 1 {
                    self.showPhoneNumberSelectionDialog(phoneNumbers: phoneNumbers, activeID: activeID, mode: .sms, continuation: continuation)
                } else {
                    continuation.resume(returning: .requestSMS(phoneID: phoneNumbers.first?.id ?? activeID))
                }
            }),
            ("phone.fill", NSLocalizedString("Phone Call", comment: ""), preferredMode == .voice, { [weak self] in
                guard let self = self else { continuation.resume(returning: .cancel); return }
                if phoneNumbers.count > 1 {
                    self.showPhoneNumberSelectionDialog(phoneNumbers: phoneNumbers, activeID: activeID, mode: .voice, continuation: continuation)
                } else {
                    continuation.resume(returning: .requestVoice(phoneID: phoneNumbers.first?.id ?? activeID))
                }
            }),
        ]
        let vc = XixTwoFactorOptionsViewController(
            title: NSLocalizedString("Verification Method", comment: ""),
            subtitle: NSLocalizedString("How would you like to receive your verification code?", comment: ""),
            options: options
        ) { continuation.resume(returning: .cancel) }
        self.presentModal(vc)
    }

    @MainActor
    private func showPhoneNumberSelectionDialog(phoneNumbers: [TrustedPhoneNumber],
                                                 activeID: String,
                                                 mode: TwoFactorDeliveryMode,
                                                 continuation: CheckedContinuation<TwoFactorResponse, Error>)
    {
        let options: [(symbol: String, title: String, recommended: Bool, action: () -> Void)] = phoneNumbers.map { phone in
            ("phone.fill", phone.id == activeID ? "\(phone.number)（当前）" : phone.number, phone.id == activeID, {
                if case .voice = mode { return continuation.resume(returning: .requestVoice(phoneID: phone.id)) }
                if case .sms = mode { return continuation.resume(returning: .requestSMS(phoneID: phone.id)) }
            })
        }
        let vc = XixTwoFactorOptionsViewController(
            title: NSLocalizedString("Select Phone Number", comment: ""),
            subtitle: NSLocalizedString("Choose a phone number to receive your verification code:", comment: ""),
            options: options
        ) { continuation.resume(returning: .cancel) }
        self.presentModal(vc)
    }

    @MainActor
    private func presentModal(_ viewController: UIViewController) {
        var anchor = self.activePresenter
        while let presented = anchor?.presentedViewController { anchor = presented }
        viewController.modalPresentationStyle = .overFullScreen
        viewController.modalTransitionStyle = .crossDissolve
        anchor?.present(viewController, animated: true)
    }

    @MainActor
    func resolveRevocation(certificates: [ALTX509Certificate], teamType: ALTTeamType) async throws -> RevokeDecision {
        guard self.isPresenterAvailable else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot resolve certificate revocation because presenting view controller is unavailable")
        }

        return try await withCheckedThrowingContinuation { continuation in
            let alertController = UIAlertController(
                title: NSLocalizedString("Revoke Certificates", comment: ""),
                message: NSLocalizedString("Select iOS Development certificate(s) to revoke:", comment: ""),
                preferredStyle: .alert
            )
            
            let revokeVC = RevokeCertificatesAlertViewController(certificates: certificates, teamType: teamType)
            alertController.setValue(revokeVC, forKey: "contentViewController")
            
            let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
                if teamType == .free {
                    let warningAlert = UIAlertController(
                        title: NSLocalizedString("Warning", comment: ""),
                        message: NSLocalizedString("Xix cannot manage the existing certificate without owning its private key. The apps signed with the existing certificate will expire soon unless they are resigned and renewed explicitly by Xix.", comment: ""),
                        preferredStyle: .alert
                    )
                    warningAlert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in
                        warningAlert.dismiss(animated: true) {
                            continuation.resume(returning: .keepExisting)
                        }
                    })
                    self.present(warningAlert)
                } else {
                    continuation.resume(returning: .keepExisting)
                }
            }
            
            let isPaid = (teamType != .free && teamType != .unknown)
            let initialCount = revokeVC.getSelectedCertificates().count
            let initialTitle: String
            if isPaid {
                initialTitle = (initialCount == 0) ? "Continue Without Revoking" : "Revoke Selected (\(initialCount))"
            } else {
                initialTitle = "Revoke"
            }
            let actionStyle: UIAlertAction.Style = (isPaid && initialCount == 0) ? .default : .destructive
            let revokeAction = UIAlertAction(title: initialTitle, style: actionStyle) { _ in
                alertController.dismiss(animated: true) {
                    let selected = revokeVC.getSelectedCertificates()
                    continuation.resume(returning: .revokeSelected(selected))
                }
            }
            
            if isPaid {
                revokeAction.isEnabled = true
                revokeVC.onSelectionChanged = { selected in
                    if selected.isEmpty {
                        revokeAction.setValue(NSLocalizedString("Continue Without Revoking", comment: ""), forKey: "title")
                        revokeAction.setValue(nil, forKey: "titleTextColor")
                    } else {
                        revokeAction.setValue("Revoke Selected (\(selected.count))", forKey: "title")
                        revokeAction.setValue(UIColor.systemRed, forKey: "titleTextColor")
                    }
                }
            }
            
            alertController.addAction(cancelAction)
            alertController.addAction(revokeAction)
            
            self.present(alertController)
        }
    }
    
    @MainActor
    func resolveTeam(_ teams: [ALTTeam]) async throws -> ALTTeam {
        guard self.isPresenterAvailable else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot resolve team selection because presenting view controller is unavailable")
        }

        return try await withCheckedThrowingContinuation { continuation in
            let storyboard = UIStoryboard(name: "Authentication", bundle: nil)
            let selectTeamViewController = storyboard.instantiateViewController(withIdentifier: "selectTeamViewController") as! SelectTeamViewController
            selectTeamViewController.teams = teams
            selectTeamViewController.completionHandler = { result in
                continuation.resume(with: result)
            }
            self.present(selectTeamViewController)
        }
    }
    
    @MainActor
    func resolvePostAuth() async {
        await withCheckedContinuation { continuation in
            var hasResumed = false
            let storyboard = UIStoryboard(name: "Authentication", bundle: nil)
            let instructionsViewController = storyboard.instantiateViewController(withIdentifier: "instructionsViewController") as! InstructionsViewController
            instructionsViewController.showsBottomButton = true
            instructionsViewController.completionHandler = {
                guard !hasResumed else {
                    debugLog("[SignInFlowHandler] resolvePostAuth completionHandler invoked more than once. Ignoring.")
                    return
                }
                hasResumed = true
                continuation.resume(returning: ())
            }
            self.present(instructionsViewController)
        }
    }
    
    @MainActor
    func resolveDeviceRegistrationErrors(_ error: Error) async -> ProvisioningErrorDecision {
        let title: String
        if error is OperationError {
            title = NSLocalizedString("Device Registration Error", comment: "")
        } else {
            title = NSLocalizedString("Developer Portal Error", comment: "")
        }

        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(
                title: title,
                message: error.localizedDescription,
                preferredStyle: .alert
            )
            
            if self.showsDoItLater {
                let retryAction = UIAlertAction(title: NSLocalizedString("Retry", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .retry)
                    }
                }
                let laterAction = UIAlertAction(title: NSLocalizedString("Do It Later", comment: ""), style: .cancel) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .cancel)
                    }
                }
                alertController.addAction(retryAction)
                alertController.addAction(laterAction)
            } else {
                let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .cancel)
                    }
                }
                
                let skipAction = UIAlertAction(title: NSLocalizedString("Skip", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .skip)
                    }
                }
                
                let retryAction = UIAlertAction(title: NSLocalizedString("Retry", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .retry)
                    }
                }
                
                alertController.addAction(retryAction)
                alertController.addAction(skipAction)
                alertController.addAction(cancelAction)
            }
            
            self.present(alertController)
        }
    }
    
    @MainActor
    func resolveProvisioningError(_ error: Error) async -> ProvisioningErrorDecision {
        return await withCheckedContinuation { continuation in
            let alertController = UIAlertController(
                title: NSLocalizedString("Developer Portal Error", comment: ""),
                message: error.localizedDescription,
                preferredStyle: .alert
            )
            
            if self.showsDoItLater {
                let retryAction = UIAlertAction(title: NSLocalizedString("Retry", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .retry)
                    }
                }
                let laterAction = UIAlertAction(title: NSLocalizedString("Do It Later", comment: ""), style: .cancel) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .cancel)
                    }
                }
                alertController.addAction(retryAction)
                alertController.addAction(laterAction)
            } else {
                let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .cancel)
                    }
                }
                
                let skipAction = UIAlertAction(title: NSLocalizedString("Skip", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .skip)
                    }
                }
                
                let retryAction = UIAlertAction(title: NSLocalizedString("Retry", comment: ""), style: .default) { _ in
                    alertController.dismiss(animated: true) {
                        continuation.resume(returning: .retry)
                    }
                }
                
                alertController.addAction(cancelAction)
                alertController.addAction(skipAction)
                alertController.addAction(retryAction)
            }
            
            self.present(alertController)
        }
    }
    
    @MainActor
    func showCertificateSkipAcknowledgment() async {
        await withCheckedContinuation { continuation in
            let alertController = UIAlertController(
                title: NSLocalizedString("Certificate Setup Skipped", comment: ""),
                message: NSLocalizedString("Active signing certificate is not present and wasn't fetched/setup properly. You can complete this later from Me → Apple IDs: tap your Apple ID, then Complete Pending Actions.", comment: ""),
                preferredStyle: .alert
            )
            alertController.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in
                alertController.dismiss(animated: true) {
                    continuation.resume()
                }
            })
            self.present(alertController)
        }
    }

    @MainActor
    func showDeviceRegistrationSkipAcknowledgment() async {
        await withCheckedContinuation { continuation in
            let alertController = UIAlertController(
                title: NSLocalizedString("Device Registration Skipped", comment: ""),
                message: NSLocalizedString("Your device is not yet registered under this developer team. Apps cannot be installed or refreshed until registration is completed. You can complete this later from Me → Apple IDs: tap your Apple ID, then Complete Pending Actions.", comment: ""),
                preferredStyle: .alert
            )
            alertController.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in
                alertController.dismiss(animated: true) {
                    continuation.resume()
                }
            })
            self.present(alertController)
        }
    }
    
    @MainActor
    func resolveResign(mismatchReason: CodeSignValidationReason, context: StandaloneOperationContext) async throws -> Bool {
        guard self.isPresenterAvailable else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot resolve resign prompt because presenting view controller is unavailable")
        }

        let isFreeTeam = try await AuthManager.shared.getAuthenticatedTeam().type == .free

        return try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false
            let storyboard = UIStoryboard(name: "Authentication", bundle: nil)
            let resignViewController = storyboard.instantiateViewController(withIdentifier: "resignAltStoreViewController") as! ResignAltStoreViewController
            resignViewController.context = context
            resignViewController.mismatchReason = mismatchReason
            resignViewController.isFreeTeam = isFreeTeam ?? false
            resignViewController.completionHandler = { result in
                guard !hasResumed else {
                    debugLog("[SignInFlowHandler] resolveResign completionHandler invoked more than once. Ignoring.")
                    return
                }
                hasResumed = true
                switch result {
                case .success:
                    continuation.resume(returning: true)
                case .failure:
                    continuation.resume(returning: false)
                }
            }
            self.present(resignViewController)
        }
    }
    
    @MainActor
    func complete() async {
        if self.navigationController.presentingViewController != nil {
            self.navigationController.dismiss(animated: true)
        }
    }
    
    @MainActor
    private func present(_ viewController: UIViewController) {
        let anchorVC = self.activePresenter
        if viewController is UIAlertController {
            anchorVC?.present(viewController, animated: true)
            return
        }
        
        if self.navigationController.presentingViewController != nil {
            if self.navigationController.viewControllers.contains(viewController) {
                // Already in stack
            } else {
                viewController.navigationItem.leftBarButtonItem = nil
                self.navigationController.pushViewController(viewController, animated: true)
            }
        } else {
            self.navigationController.setViewControllers([viewController], animated: false)
            anchorVC?.present(self.navigationController, animated: true)
        }
    }

    @MainActor
    func warnOutdatedAnisetteServer() async throws -> Bool {
        guard let presenter = self.activePresenter else {
            throw OperationError.invalidParameters("SignInFlowHandler: Cannot show outdated anisette warning because presenting view controller is unavailable")
        }
        
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: NSLocalizedString("WARNING: Outdated anisette server", comment: ""), message: NSLocalizedString("We've detected you are using an older anisette server. Using this server has a higher likelihood of locking your account and causing other issues. Are you sure you want to continue?", comment: ""), preferredStyle: UIAlertController.Style.alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Continue", comment: ""), style: UIAlertAction.Style.destructive, handler: { action in
                continuation.resume(returning: true)
            }))
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: UIAlertAction.Style.cancel, handler: { action in
                continuation.resume(returning: false)
            }))
            
            presenter.present(alert, animated: true)
        }
    }
}


// MARK: - Xix 双重验证美化页（液态玻璃卡片）

private enum XixTwoFactorStyle {
    static var accent: UIColor {
        #if os(iOS)
        return ShellTheme.accentColor
        #else
        return .systemBlue
        #endif
    }
    static var onAccent: UIColor {
        #if os(iOS)
        return ShellTheme.onAccentColor
        #else
        return .white
        #endif
    }
    static var primaryText: UIColor {
        #if os(iOS)
        return ShellTheme.primaryText
        #else
        return .label
        #endif
    }
    static var secondaryText: UIColor {
        #if os(iOS)
        return ShellTheme.secondaryText
        #else
        return .secondaryLabel
        #endif
    }
    static var cardFill: UIColor {
        #if os(iOS)
        return ShellTheme.card.withAlphaComponent(0.72)
        #else
        return UIColor.systemBackground.withAlphaComponent(0.85)
        #endif
    }
    static var boxFill: UIColor {
        #if os(iOS)
        return ShellTheme.cardHighlighted.withAlphaComponent(0.85)
        #else
        return UIColor.secondarySystemBackground.withAlphaComponent(0.9)
        #endif
    }

    static func makeGlassCard() -> UIVisualEffectView {
        let effect: UIVisualEffect
        #if os(iOS)
        if #available(iOS 26.0, *) {
            effect = UIGlassEffect(style: .regular)
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        #else
        effect = UIBlurEffect(style: .systemUltraThinMaterial)
        #endif
        let view = UIVisualEffectView(effect: effect)
        view.layer.cornerRadius = 30
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.contentView.backgroundColor = cardFill
        view.layer.borderWidth = 0.5
        view.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.18
        view.layer.shadowRadius = 24
        view.layer.shadowOffset = CGSize(width: 0, height: 10)
        return view
    }

    static func makeTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.textColor = primaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }

    static func makeSubtitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 14)
        label.textColor = secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }

    static func makeIconBadge(symbol: String) -> UIView {
        let badge = UIView()
        badge.backgroundColor = accent.withAlphaComponent(0.14)
        badge.layer.cornerRadius = 26
        badge.layer.cornerCurve = .continuous
        let imageView = UIImageView(image: UIImage(systemName: symbol))
        imageView.tintColor = accent
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(imageView)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 52),
            badge.heightAnchor.constraint(equalToConstant: 52),
            imageView.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 26),
            imageView.heightAnchor.constraint(equalToConstant: 26),
        ])
        return badge
    }
}

private class XixTwoFactorBaseViewController: UIViewController {
    let cardView = XixTwoFactorStyle.makeGlassCard()
    let stackView = UIStackView()
    private var cardCenterY: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)
        stackView.axis = .vertical
        stackView.spacing = 14
        stackView.alignment = .fill
        stackView.translatesAutoresizingMaskIntoConstraints = false
        cardView.contentView.addSubview(stackView)

        let centerY = cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40)
        cardCenterY = centerY
        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerY,
            cardView.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -36),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            cardView.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stackView.topAnchor.constraint(equalTo: cardView.contentView.topAnchor, constant: 26),
            stackView.leadingAnchor.constraint(equalTo: cardView.contentView.leadingAnchor, constant: 24),
            stackView.trailingAnchor.constraint(equalTo: cardView.contentView.trailingAnchor, constant: -24),
            stackView.bottomAnchor.constraint(equalTo: cardView.contentView.bottomAnchor, constant: -22),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillChange(_ notification: Notification) {
        let isShow = notification.name == UIResponder.keyboardWillShowNotification
        cardCenterY?.constant = isShow ? -120 : -40
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    func addCentered(_ view: UIView) {
        let row = UIStackView(arrangedSubviews: [UIView(), view, UIView()])
        row.axis = .horizontal
        stackView.addArrangedSubview(row)
    }

    func makeSecondaryButton(title: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.baseForegroundColor = XixTwoFactorStyle.accent
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
            var attrs = attrs
            attrs.font = .systemFont(ofSize: 16, weight: .medium)
            return attrs
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }
}

private final class XixTwoFactorCodeViewController: XixTwoFactorBaseViewController, UITextFieldDelegate {
    private let titleText: String
    private let secondaryActions: [(String, () -> Void)]
    private let onFinish: (TwoFactorResponse) -> Void
    private var finished = false

    private let hiddenField = UITextField()
    private var boxLabels: [UILabel] = []
    private var boxViews: [UIView] = []
    private let continueButton = UIButton(type: .system)

    init(title: String, secondaryActions: [(String, () -> Void)], onFinish: @escaping (TwoFactorResponse) -> Void) {
        self.titleText = title
        self.secondaryActions = secondaryActions
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        addCentered(XixTwoFactorStyle.makeIconBadge(symbol: "lock.shield.fill"))
        stackView.addArrangedSubview(XixTwoFactorStyle.makeTitle("双重验证"))
        stackView.addArrangedSubview(XixTwoFactorStyle.makeSubtitle(titleText))

        // 6 格验证码
        let boxesRow = UIStackView()
        boxesRow.axis = .horizontal
        boxesRow.spacing = 8
        boxesRow.distribution = .fillEqually
        for _ in 0..<6 {
            let box = UIView()
            box.backgroundColor = XixTwoFactorStyle.boxFill
            box.layer.cornerRadius = 14
            box.layer.cornerCurve = .continuous
            box.layer.borderWidth = 1.5
            box.layer.borderColor = UIColor.clear.cgColor
            box.heightAnchor.constraint(equalToConstant: 56).isActive = true
            let label = UILabel()
            label.font = .systemFont(ofSize: 26, weight: .bold)
            label.textColor = XixTwoFactorStyle.primaryText
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            ])
            boxViews.append(box)
            boxLabels.append(label)
            boxesRow.addArrangedSubview(box)
        }
        let boxesContainer = UIView()
        boxesRow.translatesAutoresizingMaskIntoConstraints = false
        boxesContainer.addSubview(boxesRow)
        NSLayoutConstraint.activate([
            boxesRow.topAnchor.constraint(equalTo: boxesContainer.topAnchor),
            boxesRow.leadingAnchor.constraint(equalTo: boxesContainer.leadingAnchor),
            boxesRow.trailingAnchor.constraint(equalTo: boxesContainer.trailingAnchor),
            boxesRow.bottomAnchor.constraint(equalTo: boxesContainer.bottomAnchor),
        ])
        hiddenField.keyboardType = .numberPad
        hiddenField.textContentType = .oneTimeCode
        hiddenField.autocorrectionType = .no
        hiddenField.autocapitalizationType = .none
        hiddenField.textColor = .clear
        hiddenField.tintColor = .clear
        hiddenField.delegate = self
        hiddenField.translatesAutoresizingMaskIntoConstraints = false
        boxesContainer.addSubview(hiddenField)
        NSLayoutConstraint.activate([
            hiddenField.topAnchor.constraint(equalTo: boxesContainer.topAnchor),
            hiddenField.leadingAnchor.constraint(equalTo: boxesContainer.leadingAnchor),
            hiddenField.trailingAnchor.constraint(equalTo: boxesContainer.trailingAnchor),
            hiddenField.bottomAnchor.constraint(equalTo: boxesContainer.bottomAnchor),
        ])
        stackView.addArrangedSubview(boxesContainer)

        continueButton.setTitle(NSLocalizedString("Continue", comment: ""), for: .normal)
        continueButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        continueButton.layer.cornerRadius = 16
        continueButton.layer.cornerCurve = .continuous
        continueButton.heightAnchor.constraint(equalToConstant: 52).isActive = true
        continueButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        stackView.addArrangedSubview(continueButton)

        for (title, action) in secondaryActions {
            stackView.addArrangedSubview(makeSecondaryButton(title: title) { [weak self] in
                self?.finish { action() }
            })
        }
        stackView.addArrangedSubview(makeSecondaryButton(title: systemLocalizedString("Cancel")) { [weak self] in
            self?.finish { self?.onFinish(.cancel) }
        })

        updateBoxes()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hiddenField.becomeFirstResponder()
    }

    private func finish(_ action: @escaping () -> Void) {
        guard !finished else { return }
        finished = true
        hiddenField.resignFirstResponder()
        dismiss(animated: true) { action() }
    }

    private func submit() {
        let code = hiddenField.text ?? ""
        guard code.count == 6 else { return }
        finish { [onFinish] in onFinish(.verificationCode(code)) }
    }

    private func updateBoxes() {
        let code = Array(hiddenField.text ?? "")
        for i in 0..<6 {
            boxLabels[i].text = i < code.count ? String(code[i]) : ""
            let isCurrent = i == code.count
            let isFilled = i < code.count
            boxViews[i].layer.borderColor = (isCurrent || isFilled)
                ? XixTwoFactorStyle.accent.cgColor : UIColor.clear.cgColor
        }
        let ready = code.count == 6
        continueButton.isEnabled = ready
        continueButton.backgroundColor = ready
            ? XixTwoFactorStyle.accent
            : XixTwoFactorStyle.accent.withAlphaComponent(0.35)
        continueButton.setTitleColor(XixTwoFactorStyle.onAccent, for: .normal)
        continueButton.setTitleColor(XixTwoFactorStyle.onAccent.withAlphaComponent(0.8), for: .disabled)
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let range = Range(range, in: current) else { return false }
        let updated = current.replacingCharacters(in: range, with: string)
            .filter { $0.isNumber }
        textField.text = String(updated.prefix(6))
        updateBoxes()
        return false
    }
}

private final class XixTwoFactorOptionsViewController: XixTwoFactorBaseViewController {
    private let titleText: String
    private let subtitleText: String
    private let options: [(symbol: String, title: String, recommended: Bool, action: () -> Void)]
    private let onCancel: () -> Void
    private var finished = false

    init(title: String, subtitle: String,
         options: [(symbol: String, title: String, recommended: Bool, action: () -> Void)],
         onCancel: @escaping () -> Void) {
        self.titleText = title
        self.subtitleText = subtitle
        self.options = options
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        addCentered(XixTwoFactorStyle.makeIconBadge(symbol: "envelope.badge.shield.half.filled"))
        stackView.addArrangedSubview(XixTwoFactorStyle.makeTitle(titleText))
        stackView.addArrangedSubview(XixTwoFactorStyle.makeSubtitle(subtitleText))

        for option in options {
            stackView.addArrangedSubview(makeOptionRow(option))
        }

        stackView.addArrangedSubview(makeSecondaryButton(title: systemLocalizedString("Cancel")) { [weak self] in
            self?.finish { self?.onCancel() }
        })
    }

    private func finish(_ action: @escaping () -> Void) {
        guard !finished else { return }
        finished = true
        dismiss(animated: true) { action() }
    }

    private func makeOptionRow(_ option: (symbol: String, title: String, recommended: Bool, action: () -> Void)) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: option.symbol)
        config.imagePadding = 12
        config.baseForegroundColor = XixTwoFactorStyle.primaryText
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
        var title = AttributedString(option.title)
        title.font = .systemFont(ofSize: 16, weight: .medium)
        config.attributedTitle = title
        if option.recommended {
            var subtitle = AttributedString("推荐")
            subtitle.font = .systemFont(ofSize: 12, weight: .semibold)
            subtitle.foregroundColor = XixTwoFactorStyle.accent
            config.attributedSubtitle = subtitle
            config.titlePadding = 2
        }
        config.background.backgroundColor = XixTwoFactorStyle.boxFill
        config.background.cornerRadius = 16
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.finish { option.action() }
        })
        button.tintColor = XixTwoFactorStyle.accent
        button.contentHorizontalAlignment = .leading
        return button
    }
}

