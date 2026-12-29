//
//  SplashView.swift
//  SideStore
//
//  Created by Magesh K on 14/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//
//  Xix 开屏：黑底 + Xix 定版图标（黑底白字戴圣诞帽，AppLogo 已换成
//  定版图标图）+ Xix 字样，图标轻放大淡入，约 1 秒进主界面。
//  不用底座 openSSS/SideStore 标志。
//

import SwiftUI

@MainActor
final class SplashViewModel: ObservableObject {
    @Published var status: String = ""

    func updateStatus(_ text: String) {
        status = text
    }
}

struct SplashView: View {
    @ObservedObject var viewModel: SplashViewModel
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Spacer()

                // 定版图标内嵌在代码里，不依赖 AppLogo 二进制资源是否
                // 推上仓库（#115 开屏还是紫色 oS 旧图就是这个原因）。
                Image(uiImage: XixEmbeddedIcons.xix ?? UIImage(named: "AppLogo") ?? UIImage(systemName: "app.fill")!)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 116, height: 116)
                    .cornerRadius(26)
                    .scaleEffect(appeared ? 1.0 : 0.82)
                    .opacity(appeared ? 1.0 : 0.0)

                Text("Xix")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                    .opacity(appeared ? 1.0 : 0.0)
                    .offset(y: appeared ? 0 : 8)

                Spacer()

                if !viewModel.status.isEmpty {
                    Text(viewModel.status)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(.bottom, 48)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.55)) {
                appeared = true
            }
        }
    }
}
