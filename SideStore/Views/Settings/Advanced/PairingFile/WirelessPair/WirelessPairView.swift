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
            // First page: the whole flow written out as five numbered
            // steps, centered. This page stays until the user taps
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

                    // Five steps, numbered and centered as one block.
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array([
                            "打开开发者模式",
                            "点「开始配对」",
                            "去设置点「与 Xix 配对」",
                            "输入配对码",
                            "配对完成"
                        ].enumerated()), id: \.offset) { index, step in
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Color.accentColor))
                                Text(step)
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    }
                    .padding(.vertical, 4)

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
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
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
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .center)
                #if !os(tvOS)
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.shellCard))
                #else
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.1)))
                #endif
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            // Status orb: layered glow, rotating light ring, orbiting
            // sparks and radar ripples while advertising.
                ZStack {
                    // Soft breathing glow behind everything
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [orbColor.opacity(viewModel.isAdvertising ? 0.38 : 0.20), orbColor.opacity(0.10), Color.clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: 130
                            )
                        )
                        .frame(width: 270, height: 270)
                        .scaleEffect(breathing ? 1.12 : 0.96)
                        .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathing)

                    // Slow dashed halo turning the other way
                    Circle()
                        .stroke(
                            orbColor.opacity(0.28),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 11])
                        )
                        .frame(width: 196, height: 196)
                        .rotationEffect(.degrees(rotating ? -360 : 0))
                        .animation(.linear(duration: 26).repeatForever(autoreverses: false), value: rotating)

                    // Radar ripples expanding outward while advertising
                    if viewModel.isAdvertising {
                        ForEach(0..<4, id: \.self) { index in
                            Circle()
                                .stroke(
                                    AngularGradient(
                                        gradient: Gradient(colors: [Color.accentColor.opacity(0.65), Color.cyan.opacity(0.25), Color.accentColor.opacity(0.65)]),
                                        center: .center
                                    ),
                                    lineWidth: 2.5 - Double(index) * 0.4
                                )
                                .frame(width: 108, height: 108)
                                .scaleEffect(ripple ? 2.45 : 0.85)
                                .opacity(ripple ? 0.0 : 0.75)
                                .animation(
                                    .easeOut(duration: 2.8)
                                        .repeatForever(autoreverses: false)
                                        .delay(Double(index) * 0.7),
                                    value: ripple
                                )
                        }
                    }

                    // Bright arc ring sweeping around the orb
                    Circle()
                        .trim(from: 0, to: 0.72)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [Color.clear, orbColor.opacity(0.15), orbColor, Color.white.opacity(0.9)]),
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                        )
                        .frame(width: 148, height: 148)
                        .rotationEffect(.degrees(rotating ? 360 : 0))
                        .animation(.linear(duration: 5).repeatForever(autoreverses: false), value: rotating)
                        .opacity(viewModel.isAdvertising || stage == .paired ? 1.0 : 0.55)

                    // Orbiting sparks
                    ZStack {
                        ForEach(0..<3, id: \.self) { index in
                            Circle()
                                .fill(index == 0 ? Color.white : orbColor)
                                .frame(width: index == 0 ? 7 : 5, height: index == 0 ? 7 : 5)
                                .shadow(color: orbColor.opacity(0.8), radius: 5)
                                .offset(x: [0.0, 84.0, -84.0][index], y: [-97.0, 49.0, 49.0][index])
                        }
                    }
                    .rotationEffect(.degrees(rotating ? 360 : 0))
                    .animation(.linear(duration: 9).repeatForever(autoreverses: false), value: rotating)
                    .opacity(viewModel.isAdvertising ? 1.0 : 0.45)

                    // Central glass orb
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [orbColor.opacity(0.75), orbColor, orbColor.opacity(0.85)]),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color.white.opacity(0.45), Color.clear],
                                    center: UnitPoint(x: 0.32, y: 0.24),
                                    startRadius: 2,
                                    endRadius: 62
                                )
                            )
                        Ellipse()
                            .fill(Color.white.opacity(0.28))
                            .frame(width: 44, height: 22)
                            .blur(radius: 7)
                            .offset(x: -16, y: -30)
                    }
                    .frame(width: 96, height: 96)
                    .scaleEffect(breathing && viewModel.isAdvertising ? 1.07 : 1.0)
                    .shadow(color: orbColor.opacity(viewModel.isAdvertising ? 0.55 : 0.30), radius: 18, y: 6)
                    .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathing)

                    Group {
                        if stage == .paired && !viewModel.isAdvertising {
                            Image(systemName: "checkmark")
                                .transition(.scale.combined(with: .opacity))
                        } else if stage == .developerMode {
                            Image(systemName: "gearshape.fill")
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundColor(.white)
                    .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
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
        .navigationTitle("Wireless Pairing")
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
    
    private var orbColor: Color {
        if stage == .paired && !viewModel.isAdvertising {
            return .green
        }
        return .accentColor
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
                            .font(.system(size: 30, weight: .bold, design: .monospaced))
                            .frame(width: 40, height: 54)
                            #if !os(tvOS)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.shellCard))
                            #else
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)))
                            #endif
                            .shadow(color: Color.black.opacity(0.1), radius: 4, x: 0, y: 2)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor.opacity(0.4), lineWidth: 1.5))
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
