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

                    // Five steps, numbered, centered, no box and no badges:
                    // the words float on the snowy night background.
                    VStack(alignment: .center, spacing: 9) {
                        ForEach(Array([
                            "设置",
                            "隐私与安全性",
                            "开发者模式",
                            "找到 Xix",
                            "输入锁屏密码"
                        ].enumerated()), id: \.offset) { index, step in
                            Text("\(index + 1). \(step)")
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

                    // Xix crystal ball: one refined circle holding a tiny
                    // snowy night — moon, pines, a lit house and snow —
                    // under glass. No box anywhere on this page.
                    ZStack {
                        // Night sky inside the ball
                        Circle()
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [Color(red: 0.05, green: 0.10, blue: 0.28), orbColor.opacity(0.85), Color(red: 0.02, green: 0.05, blue: 0.16)]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        // Moon
                        Circle()
                            .fill(Color(red: 1.0, green: 0.93, blue: 0.72))
                            .frame(width: 17, height: 17)
                            .shadow(color: Color.yellow.opacity(0.65), radius: 7)
                            .offset(x: 27, y: -31)
                        // Pine silhouettes
                        ForEach(0..<5, id: \.self) { index in
                            Image(systemName: "tree.fill")
                                .font(.system(size: [30.0, 40.0, 26.0, 36.0, 24.0][index]))
                                .foregroundColor(Color(red: 0.04, green: 0.16, blue: 0.14).opacity(0.92))
                                .offset(x: [-38.0, -20.0, 2.0, 24.0, 40.0][index], y: [16.0, 10.0, 18.0, 12.0, 18.0][index])
                        }
                        // Lit house
                        ZStack {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(red: 0.30, green: 0.18, blue: 0.10))
                                .frame(width: 24, height: 17)
                            Image(systemName: "triangle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(Color.white.opacity(0.92))
                                .offset(y: -13)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color(red: 1.0, green: 0.78, blue: 0.32))
                                .frame(width: 7, height: 8)
                                .shadow(color: Color.orange.opacity(0.9), radius: 5)
                        }
                        .offset(x: -6, y: 24)
                        // Snow ground
                        Ellipse()
                            .fill(Color.white.opacity(0.96))
                            .frame(width: 118, height: 42)
                            .offset(y: 52)
                        // Falling snow inside the ball
                        ForEach(0..<14, id: \.self) { index in
                            Circle()
                                .fill(Color.white.opacity(0.85))
                                .frame(width: index % 3 == 0 ? 3.4 : 2.2, height: index % 3 == 0 ? 3.4 : 2.2)
                                .offset(
                                    x: [-42.0, -30.0, -18.0, -7.0, 5.0, 16.0, 29.0, 41.0, -36.0, -12.0, 10.0, 34.0, -24.0, 22.0][index],
                                    y: [-34.0, -12.0, -40.0, -22.0, -36.0, -16.0, -42.0, -20.0, 2.0, 6.0, -2.0, 4.0, -28.0, -30.0][index]
                                )
                        }
                        // Glass: top-left sheen + fine double rim
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color.white.opacity(0.50), Color.clear],
                                    center: UnitPoint(x: 0.30, y: 0.20),
                                    startRadius: 2,
                                    endRadius: 66
                                )
                            )
                        Ellipse()
                            .fill(Color.white.opacity(0.34))
                            .frame(width: 42, height: 19)
                            .blur(radius: 6)
                            .rotationEffect(.degrees(-24))
                            .offset(x: -20, y: -34)
                        Circle()
                            .stroke(Color.white.opacity(0.55), lineWidth: 1.2)
                        Circle()
                            .stroke(orbColor.opacity(0.45), lineWidth: 3)
                            .padding(2.5)
                    }
                    .frame(width: 118, height: 118)
                    .clipShape(Circle())
                    .scaleEffect(breathing && viewModel.isAdvertising ? 1.07 : 1.0)
                    .shadow(color: orbColor.opacity(viewModel.isAdvertising ? 0.55 : 0.30), radius: 18, y: 6)
                    .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathing)

                    // Santa hat tipped on the ball, Xix-style
                    ZStack {
                        Ellipse()
                            .fill(Color.white)
                            .frame(width: 46, height: 13)
                        Image(systemName: "triangle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(Color(red: 0.85, green: 0.12, blue: 0.16))
                            .rotationEffect(.degrees(24))
                            .offset(x: 8, y: -15)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 12, height: 12)
                            .offset(x: 24, y: -27)
                    }
                    .offset(x: 30, y: -58)
                    .shadow(color: Color.black.opacity(0.25), radius: 4, y: 2)

                    // Crystal-ball base the circle rests on
                    VStack(spacing: 0) {
                        Capsule()
                            .fill(LinearGradient(gradient: Gradient(colors: [Color(red: 0.45, green: 0.32, blue: 0.16), Color(red: 0.72, green: 0.54, blue: 0.26), Color(red: 0.40, green: 0.28, blue: 0.13)]), startPoint: .leading, endPoint: .trailing))
                            .frame(width: 74, height: 11)
                        Capsule()
                            .fill(Color(red: 0.30, green: 0.21, blue: 0.10))
                            .frame(width: 92, height: 8)
                    }
                    .offset(y: 66)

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
                    .font(.system(size: 27, weight: .semibold))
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
