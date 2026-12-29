//
//  WirelessPairView.swift
//  SideStore
//
//  Created by Magesh K on 04/07/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import UIKit

struct WirelessPairView: View {
    /// The page only moves forward when the user does the next thing:
    /// tapping "已打开，继续" leaves the Developer Mode guide, tapping
    /// "开始配对" starts advertising, and entering the code in Settings
    /// (which completes pairing) lands on the paired state. Nothing
    /// advances on a timer or just because a flag flipped in the background.
    private enum Stage {
        case developerMode
        case pairing
        case paired
    }

    @StateObject private var viewModel = WirelessPairViewModel()
    @State private var stage: Stage = .developerMode
    @State private var ripple = false
    @State private var breathing = false
    @State private var rotating = false
    @State private var repairing = false
    
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.68)
    
    var body: some View {
        VStack(spacing: 24) {
            // Confirmed layout: original blue circle wireless icon in
            // the middle (green once paired, ripples green too), words
            // below it. No connection details or status text anywhere.
            ZStack {
                let paired = stage == .paired && !viewModel.isAdvertising
                let tint = paired ? Color.green : Color(red: 0.20, green: 0.47, blue: 1.0)
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .stroke(tint.opacity(ripple ? 0.0 : 0.55), lineWidth: 2)
                        .frame(width: 150, height: 150)
                        .scaleEffect(ripple ? 1.9 : 1.0)
                        .animation(
                            .easeOut(duration: 2.4)
                                .repeatForever(autoreverses: false)
                                .delay(Double(index) * 0.8),
                            value: ripple
                        )
                }
                Circle()
                    .fill(tint)
                    .frame(width: 150, height: 150)
                    .shadow(color: tint.opacity(0.65), radius: breathing ? 26 : 14)
                    .scaleEffect(breathing ? 1.04 : 0.98)
                    .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathing)
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 62, weight: .semibold))
                    .foregroundColor(.white)
            }
            .frame(height: 240)
            .padding(.top, viewModel.isAdvertising ? 16 : 0)
            .padding(.bottom, viewModel.isAdvertising ? 16 : 0)
            .onAppear {
                ripple = false
                DispatchQueue.main.async { ripple = true }
            }

                // Below the animation only: the tutorial words, the
                // pairing-code hint, or the green paired state. No
                // connection details, device ID, port, network note, or
                // advertising status text is shown anywhere.
                if stage == .developerMode {
                    VStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .center, spacing: 9) {
                            ForEach([
                                "设置",
                                "隐私与安全性",
                                "开发者模式",
                                "找到 Xix",
                                "输入锁屏密码"
                            ], id: \.self) { step in
                                Text(step)
                                    .font(.body.weight(.semibold))
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)

                        HStack(spacing: 10) {
                            #if !os(tvOS)
                            SwiftUI.Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "gearshape.fill")
                                    Text("打开设置")
                                }
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 10)
                                .frame(height: 40)
                            }
                            #endif

                            SwiftUI.Button {
                                withAnimation(spring) {
                                    stage = .pairing
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text("已打开，继续")
                                    Image(systemName: "arrow.right")
                                }
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 40)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .transition(.opacity)
                } else if stage == .paired && !viewModel.isAdvertising {
                    Text("已配对")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundColor(.green)
                        .multilineTextAlignment(.center)
                } else {
                    VStack(spacing: 8) {
                        Text("输入配对码")
                            .font(.title2)
                            .fontWeight(.bold)
                            .multilineTextAlignment(.center)
                        Text("去设置点「与 Xix 配对」")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                }
                
                // Error Display
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .transition(.opacity)
                }
                
                Spacer()
                
                // Main Button. Hidden on the guide page: the only way
                // forward there is the user's own "已打开，继续" tap.
                if stage != .developerMode {
                    VStack(spacing: 14) {
                        SwiftUI.Button(action: togglePairing) {
                            HStack {
                                if viewModel.isAdvertising {
                                    Text("停止配对")
                                        .transition(.scale.combined(with: .opacity))
                                } else if stage == .paired {
                                    Text("重新配对")
                                        .transition(.scale.combined(with: .opacity))
                                } else {
                                    Text("开始配对")
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(viewModel.isAdvertising ? Color.red : Color.accentColor)
                            .clipShape(Capsule())
                            .shadow(color: (viewModel.isAdvertising ? Color.red : Color.accentColor).opacity(0.3), radius: 10, y: 5)
                        }
                        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: viewModel.isAdvertising)

                        if stage == .pairing && !viewModel.isAdvertising {
                            SwiftUI.Button {
                                withAnimation(spring) {
                                    stage = .developerMode
                                }
                            } label: {
                                Text("返回上一步")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(XixSnowRepresentable().ignoresSafeArea().allowsHitTesting(false))
        .navigationTitle("无线配对")
        .preferredColorScheme(.dark)
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button {
                    debugLog("[WirelessPairView] Trailing toolbar bolt button tapped -> openClientDialog()")
                    viewModel.openClientDialog()
                } label: {
                    Image(systemName: "bolt.horizontal.fill")
                        .font(.system(size: 16, weight: .medium))
                }
                .accessibilityLabel("Connect to Target Device")
            }
        }
        .onChange(of: viewModel.isAdvertising) { advertising in
            if advertising {
                ripple = false
                DispatchQueue.main.async {
                    ripple = true
                }
            } else {
                ripple = false
                if repairing {
                    // The re-pairing the user started has ended; the
                    // pairing file (old or freshly written) is in place.
                    repairing = false
                    withAnimation(spring) {
                        stage = .paired
                    }
                }
            }
        }
        .onChange(of: viewModel.isPaired) { paired in
            // Only the pairing the user just completed by entering the
            // code moves the page to 已配对.
            if paired && !viewModel.isAdvertising && stage == .pairing {
                withAnimation(spring) {
                    stage = .paired
                }
            }
        }
        .onAppear {
            // Land on the truthful page when entering: already paired
            // shows 已配对, already advertising shows the pairing page.
            // After that, only the user's taps move the page.
            if viewModel.isAdvertising {
                stage = .pairing
                ripple = true
            } else if viewModel.isPaired {
                stage = .paired
            }
            breathing = false
            rotating = false
            DispatchQueue.main.async {
                breathing = true
                rotating = true
            }
            debugLog("[WirelessPairView] onAppear (isAdvertising=\(viewModel.isAdvertising), serviceID=\(viewModel.serviceID ?? "nil"), port=\(viewModel.port.map(String.init) ?? "nil"))")
        }
        .onDisappear {
            debugLog("[WirelessPairView] onDisappear (isAdvertising=\(viewModel.isAdvertising))")
        }
        .sheet(isPresented: $viewModel.isTargetDialogPresented) {
            if #available(iOS 16.0, tvOS 16.0, *) {
                WirelessPairTargetDialog(viewModel: viewModel)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            } else {
                WirelessPairTargetDialog(viewModel: viewModel)
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.pinCode != nil },
            set: { if !$0 { viewModel.pinCode = nil } }
        )) {
            if let pin = viewModel.pinCode {
                if #available(iOS 16.0, tvOS 16.0, *) {
                    WirelessPairPinDialog(pin: pin, hint: viewModel.liveActivityHint) {
                        viewModel.pinCode = nil
                    }
                    .presentationDetents([.fraction(0.45), .medium])
                    .presentationDragIndicator(.hidden)
                    .interactiveDismissDisabled(true)
                } else {
                    WirelessPairPinDialog(pin: pin, hint: viewModel.liveActivityHint) {
                        viewModel.pinCode = nil
                    }
                    .interactiveDismissDisabled(true)
                }
            }
        }
        .alert("输入配对码", isPresented: $viewModel.isPinPromptPresented) {
            TextField("6 位配对码", text: $viewModel.enteredPin)
                .keyboardType(.numberPad)
            SwiftUI.Button("配对") {
                viewModel.submitEnteredPin()
            }
            SwiftUI.Button("取消", role: .cancel) {
                viewModel.cancelPinPrompt()
            }
        } message: {
            Text("输入另一台设备屏幕上显示的 6 位配对码。")
        }
    }
    
    private func togglePairing() {
        debugLog("[WirelessPairView] togglePairing tapped (currently isAdvertising=\(viewModel.isAdvertising))")
        withAnimation(spring) {
            if stage == .paired && !viewModel.isAdvertising {
                // 重新配对 is the user's tap: back to the pairing page,
                // then start advertising.
                stage = .pairing
                repairing = true
            }
            viewModel.togglePairing()
        }
    }
}

struct WirelessPairPinDialog: View {
    let pin: String
    /// Why the code may not be showing in the Dynamic Island, if known.
    let hint: String?
    let onClose: () -> Void
    
    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44))
                    .foregroundColor(.accentColor)
                    .padding(.top, 24)
                
                VStack(spacing: 6) {
                    Text("输入配对码")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("打开「设置」点「与 Xix 配对」，输入下面的 6 位配对码。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                HStack(spacing: 8) {
                    let chars = Array(pin)
                    ForEach(0..<chars.count, id: \.self) { index in
                        if index == 3 {
                            Text("-")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        Text(String(chars[index]))
                            .font(.system(size: 38, weight: .bold, design: .monospaced))
                            .frame(width: 34, height: 54)
                    }
                }
                .padding(.vertical, 8)

                if let hint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal)
            
            SwiftUI.Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(Color.secondary.opacity(0.8))
            }
            .padding([.top, .trailing], 16)
        }
        .background(Color.shellBackground)
    }
}


/// 全界面飘雪层（和三页同一套雪花），只铺雪、不改配对三页版式。
private struct XixSnowRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> XixSnowView {
        let view = XixSnowView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ uiView: XixSnowView, context: Context) {}
}
