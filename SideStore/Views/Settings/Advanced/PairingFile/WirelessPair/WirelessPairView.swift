//
//  WirelessPairView.swift
//  SideStore
//
//  Created by Magesh K on 04/07/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI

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
            // First page: the whole flow written out as five steps
            // (words only, no numbers), centered. This page stays until the user taps
            // "已打开，继续" — it never advances by itself.
            if stage == .developerMode {
                VStack(alignment: .center, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.accentColor)
                        Text("先打开开发者模式")
                            .font(.headline)
                    }

                    Text("打开「设置 → 隐私与安全性 → 开发者模式」，打开开关，按提示重启手机，重启后点「打开」确认。已经打开的直接点下面「已打开，继续」。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    // Five steps, words only with no numbering, centered, no box:
                    // the words float on the snowy night background.
                    VStack(alignment: .center, spacing: 9) {
                        ForEach(Array([
                            "设置",
                            "隐私与安全性",
                            "开发者模式",
                            "找到 Xix",
                            "输入锁屏密码"
                        ].enumerated()), id: \.offset) { index, step in
                            Text(step)
                                .font(.body.weight(.semibold))
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 6)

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
                .padding(.top, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            // Status scene, no circle anywhere: a Xix Christmas tree
            // under a snowy night sky — twinkling lights, a lit house,
            // pines and a moon. While advertising, sparks rise from
            // the star; once paired, the star turns green with a check.
            ZStack {
                // Moon and stars
                Image(systemName: "moon.fill")
                    .font(.system(size: 30))
                    .foregroundColor(Color(red: 1.0, green: 0.93, blue: 0.72))
                    .shadow(color: Color.yellow.opacity(0.65), radius: 10)
                    .offset(x: 128, y: -86)
                ForEach(0..<12, id: \.self) { index in
                    Image(systemName: "sparkle")
                        .font(.system(size: index % 3 == 0 ? 11 : 7))
                        .foregroundColor(Color.white.opacity(breathing ? 0.95 : 0.35))
                        .offset(
                            x: [-150.0, -112.0, -74.0, -38.0, 42.0, 82.0, 150.0, -132.0, -56.0, 64.0, 116.0, -92.0][index],
                            y: [-92.0, -58.0, -96.0, -70.0, -94.0, -64.0, -44.0, -26.0, -104.0, -102.0, -88.0, -38.0][index]
                        )
                        .animation(
                            .easeInOut(duration: 1.6).repeatForever(autoreverses: true).delay(Double(index) * 0.22),
                            value: breathing
                        )
                }

                // Distant pines along the horizon
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<9, id: \.self) { index in
                        Image(systemName: "tree.fill")
                            .font(.system(size: [34.0, 48.0, 38.0, 54.0, 42.0, 56.0, 40.0, 50.0, 36.0][index]))
                            .foregroundColor(Color(red: 0.05, green: 0.20, blue: 0.18).opacity(0.85))
                    }
                }
                .offset(y: 58)

                // Lit house on the left
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: 0.32, green: 0.19, blue: 0.11))
                        .frame(width: 52, height: 38)
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(Color.white.opacity(0.95))
                        .offset(y: -28)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(red: 1.0, green: 0.78, blue: 0.32))
                        .frame(width: 13, height: 15)
                        .shadow(color: Color.orange.opacity(0.95), radius: 8)
                        .offset(x: -12, y: 2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(red: 0.20, green: 0.11, blue: 0.06))
                        .frame(width: 13, height: 24)
                        .offset(x: 13, y: 7)
                }
                .offset(x: -118, y: 52)

                // Sparks rising from the star while advertising
                if viewModel.isAdvertising {
                    ForEach(0..<9, id: \.self) { index in
                        Image(systemName: "sparkles")
                            .font(.system(size: index % 3 == 0 ? 15 : 10))
                            .foregroundColor(index % 2 == 0 ? Color.yellow : Color.cyan)
                            .offset(
                                x: [-52.0, -34.0, -16.0, 0.0, 16.0, 34.0, 52.0, -8.0, 8.0][index],
                                y: ripple ? -128 : -58
                            )
                            .opacity(ripple ? 0.0 : 1.0)
                            .animation(
                                .easeOut(duration: 2.4)
                                    .repeatForever(autoreverses: false)
                                    .delay(Double(index) * 0.27),
                                value: ripple
                            )
                    }
                }

                // The tree: three layered tiers, trunk, twinkling lights
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: 0.30, green: 0.18, blue: 0.10))
                        .frame(width: 16, height: 26)
                        .offset(y: 86)
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 118))
                        .foregroundColor(Color(red: 0.06, green: 0.34, blue: 0.22))
                        .offset(y: 42)
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 92))
                        .foregroundColor(Color(red: 0.08, green: 0.42, blue: 0.27))
                        .offset(y: 2)
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 64))
                        .foregroundColor(Color(red: 0.10, green: 0.50, blue: 0.32))
                        .offset(y: -38)
                    // Snow resting on the tiers
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 64, height: 7)
                        .offset(y: 24)
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 44, height: 6)
                        .offset(y: -16)
                    // Twinkling ornaments
                    ForEach(0..<14, id: \.self) { index in
                        Image(systemName: "circle.fill")
                            .font(.system(size: index % 3 == 0 ? 9 : 7))
                            .foregroundColor(
                                [Color.red, Color.yellow, Color.cyan, Color.orange, Color.pink][index % 5]
                                    .opacity(breathing ? 1.0 : 0.35)
                            )
                            .shadow(color: Color.yellow.opacity(0.7), radius: breathing ? 6 : 1)
                            .offset(
                                x: [0.0, -14.0, 15.0, -24.0, 6.0, 26.0, -34.0, -8.0, 18.0, 38.0, -44.0, -20.0, 2.0, 30.0][index],
                                y: [-52.0, -34.0, -30.0, -8.0, -4.0, -10.0, 18.0, 22.0, 20.0, 24.0, 48.0, 50.0, 54.0, 52.0][index]
                            )
                            .animation(
                                .easeInOut(duration: 0.9).repeatForever(autoreverses: true).delay(Double(index) * 0.16),
                                value: breathing
                            )
                    }
                    // Star on top; green once paired
                    Image(systemName: "star.fill")
                        .font(.system(size: 34))
                        .foregroundColor(stage == .paired && !viewModel.isAdvertising ? Color.green : Color.yellow)
                        .shadow(color: (stage == .paired && !viewModel.isAdvertising ? Color.green : Color.yellow).opacity(0.85), radius: breathing ? 14 : 6)
                        .scaleEffect(breathing ? 1.14 : 0.94)
                        .rotationEffect(.degrees(rotating ? 360 : 0))
                        .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathing)
                        .animation(.linear(duration: 24).repeatForever(autoreverses: false), value: rotating)
                        .offset(y: -82)
                    // Santa hat tipped beside the star, Xix-style
                    ZStack {
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 40, height: 11)
                        Image(systemName: "triangle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(Color(red: 0.85, green: 0.12, blue: 0.16))
                            .rotationEffect(.degrees(26))
                            .offset(x: 7, y: -13)
                        Image(systemName: "circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color.white)
                            .offset(x: 21, y: -24)
                    }
                    .offset(x: 34, y: -72)
                    .shadow(color: Color.black.opacity(0.25), radius: 4, y: 2)
                }
                .offset(x: 18, y: 6)
                .opacity(stage == .developerMode ? 0.8 : 1.0)

                // Paired check beside the tree
                if stage == .paired && !viewModel.isAdvertising {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 44))
                        .foregroundColor(Color.green)
                        .shadow(color: Color.green.opacity(0.7), radius: 10)
                        .offset(x: 118, y: 30)
                        .transition(.scale.combined(with: .opacity))
                }

                // Snowy ground the scene stands on
                Capsule()
                    .fill(Color.white.opacity(0.96))
                    .frame(width: 340, height: 34)
                    .offset(y: 104)
            }
            .frame(height: 240)
            .padding(.top, viewModel.isAdvertising ? 16 : 0)
            .padding(.bottom, viewModel.isAdvertising ? 16 : 0)

                // Status Info
                VStack(spacing: 8) {
                    Text(stage == .developerMode ? "打开开发者模式" : viewModel.statusText)
                        .font(.title2)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    
                    Text(stage == .developerMode ? "打开后点上面「已打开，继续」，再开始配对。" : viewModel.subStatusText)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .transition(.scale.combined(with: .opacity))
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
        .background(
            LinearGradient(
                gradient: Gradient(colors: [Color(red: 0.03, green: 0.07, blue: 0.20), Color(red: 0.01, green: 0.02, blue: 0.07), Color.black]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .overlay(snowfall.allowsHitTesting(false))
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
    
    /// Snow drifting down the whole page, behind the words.
    private var snowfall: some View {
        GeometryReader { geo in
            ForEach(0..<42, id: \.self) { index in
                let seed = Double((index * 37) % 100) / 100.0
                let seedY = Double((index * 53) % 100) / 100.0
                Circle()
                    .fill(Color.white.opacity(0.28 + seed * 0.5))
                    .frame(width: 2 + seed * 3.5, height: 2 + seed * 3.5)
                    .position(
                        x: seed * geo.size.width + (breathing ? 14 : -14),
                        y: seedY * geo.size.height + (breathing ? 46 : -46)
                    )
                    .animation(
                        .linear(duration: 7 + seed * 6).repeatForever(autoreverses: true),
                        value: breathing
                    )
            }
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
