//
//  WirelessPairView.swift
//  SideStore
//
//  Created by Magesh K on 04/07/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI

struct WirelessPairView: View {
    @StateObject private var viewModel = WirelessPairViewModel()
    @State private var ripple = false
    @State private var breathing = false
    
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.68)
    
    var body: some View {
        VStack(spacing: 24) {
            // Step 1 guide: Developer Mode must be on before pairing.
            if !viewModel.isAdvertising && !viewModel.isPaired {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "1.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.accentColor)
                        Text("第一步：打开开发者模式")
                            .font(.headline)
                    }

                    Text("打开「设置 → 隐私与安全性 → 开发者模式」，打开开关，按提示重启手机，重启后点「打开」确认。已经打开的直接跳到第二步。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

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
                        .frame(height: 38)
                        .background(Color.accentColor)
                        .clipShape(Capsule())
                    }
                    #endif

                    HStack(spacing: 8) {
                        Image(systemName: "2.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.accentColor)
                        Text("第二步：输入配对码")
                            .font(.headline)
                    }
                    .padding(.top, 2)

                    Text("点下面按钮开始配对，再打开「设置」点「与 Xix 配对」，输入这里显示的 6 位配对码。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                #if !os(tvOS)
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.shellCard))
                #else
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.1)))
                #endif
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            // Pulsing Status Orb
                ZStack {
                    // Outer breathing glow
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: viewModel.isPaired && !viewModel.isAdvertising ? [Color.green.opacity(0.25), Color.clear] : viewModel.isAdvertising ? [Color.accentColor.opacity(0.25), Color.clear] : [Color.gray.opacity(0.1), Color.clear],
                                center: .center,
                                startRadius: 20,
                                endRadius: 110
                            )
                        )
                        .frame(width: 240, height: 240)
                        .scaleEffect(breathing && viewModel.isAdvertising ? 1.15 : 1.0)
                        .opacity(viewModel.isAdvertising ? 1.0 : 0.5)
                        .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: breathing)

                    // Radar ripple rings expanding outward while advertising
                    if viewModel.isAdvertising {
                        ForEach(0..<3, id: \.self) { index in
                            Circle()
                                .stroke(Color.accentColor.opacity(0.45), lineWidth: 2)
                                .frame(width: 100, height: 100)
                                .scaleEffect(ripple ? 2.2 : 0.9)
                                .opacity(ripple ? 0.0 : 0.7)
                                .animation(
                                    .easeOut(duration: 2.4)
                                        .repeatForever(autoreverses: false)
                                        .delay(Double(index) * 0.8),
                                    value: ripple
                                )
                        }
                    }

                    // Central Orb
                    Circle()
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: viewModel.isPaired && !viewModel.isAdvertising ? [Color.green, Color.green.opacity(0.8)] : viewModel.isAdvertising ? [Color.accentColor, Color.accentColor.opacity(0.8)] : [Color.gray, Color.gray.opacity(0.8)]),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 90, height: 90)
                        .scaleEffect(breathing && viewModel.isAdvertising ? 1.07 : 1.0)
                        .shadow(color: viewModel.isAdvertising ? Color.accentColor.opacity(0.5) : Color.clear, radius: 15)
                        .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: breathing)
                    
                    Group {
                        if viewModel.isPaired && !viewModel.isAdvertising {
                            Image(systemName: "checkmark")
                                .transition(.scale.combined(with: .opacity))
                        } else if viewModel.isAdvertising {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Image(systemName: "wifi.slash")
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundColor(.white)
                }
                .frame(height: 220)
                .padding(.top, viewModel.isAdvertising ? 20 : 0)
                .padding(.bottom, viewModel.isAdvertising ? 20 : 0)
                
                // Status Info
                VStack(spacing: 8) {
                    Text(viewModel.statusText)
                        .font(.title2)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    
                    Text(viewModel.subStatusText)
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
                
                // Main Button
                SwiftUI.Button(action: togglePairing) {
                    HStack {
                        if viewModel.isAdvertising {
                            Text("Stop Pairing Server")
                                .transition(.scale.combined(with: .opacity))
                        } else if viewModel.isPaired {
                            Text("重新配对")
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Text("Start Pairing Server")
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
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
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
                breathing = false
                DispatchQueue.main.async {
                    ripple = true
                    breathing = true
                }
            } else {
                ripple = false
                breathing = false
            }
        }
        .onAppear {
            if viewModel.isAdvertising {
                ripple = true
                breathing = true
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
        .alert("第二步：输入配对码", isPresented: $viewModel.isPinPromptPresented) {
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
                    Text("第二步：输入配对码")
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
