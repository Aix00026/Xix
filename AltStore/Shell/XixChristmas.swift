//
//  XixChristmas.swift
//  Xix 圣诞界面：标题圣诞帽、雪屋/圣诞树/雪松、飘雪、灵动岛下挂式水晶球；
//  点开底部弹出圣诞水晶球，每天抽一次源卡（服务端判定，最高 7 天）。
//  装饰全部自绘（CoreGraphics + 系统符号），不复制任何闭源应用素材。
//

#if os(iOS)
import UIKit
import QuartzCore

// MARK: - 飘雪

final class XixSnowView: UIView
{
    private var emitter: CAEmitterLayer?

    override func layoutSubviews()
    {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let emitter
        {
            // 发射区铺满整个界面：雪从上到下处处都有，不只堆在上面
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            emitter.emitterSize = bounds.size
            return
        }
        let layer = CAEmitterLayer()
        layer.frame = bounds
        layer.emitterPosition = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        layer.emitterSize = bounds.size
        layer.emitterShape = .rectangle
        layer.zPosition = 999
        let image = Self.snowflakeImage().cgImage
        // 两层雪花（远小近大），笔直朝下飘：不旋转、不斜飘、不歪。
        func makeCell(birthRate: Float, velocity: CGFloat, scale: CGFloat,
                      scaleRange: CGFloat, alpha: Float) -> CAEmitterCell
        {
            let cell = CAEmitterCell()
            cell.birthRate = birthRate
            cell.lifetime = 30
            cell.lifetimeRange = 4
            cell.velocity = velocity
            cell.velocityRange = 8
            cell.emissionLongitude = .pi / 2 // 朝下
            cell.emissionRange = 0.05 // 几乎笔直，只有一点点自然散开
            cell.yAcceleration = 0
            cell.xAcceleration = 0
            cell.scale = scale
            cell.scaleRange = scaleRange
            cell.color = UIColor.white.withAlphaComponent(CGFloat(alpha)).cgColor
            cell.alphaRange = 0.12
            cell.spin = 0
            cell.spinRange = 0
            cell.contents = image
            return cell
        }
        // 小雪花、少数量、慢慢飘（真机反馈：之前又大又多）
        layer.emitterCells = [
            makeCell(birthRate: 2, velocity: 13, scale: 0.024, scaleRange: 0.008, alpha: 0.55),
            makeCell(birthRate: 1, velocity: 19, scale: 0.038, scaleRange: 0.012, alpha: 0.75),
        ]
        self.layer.addSublayer(layer)
        emitter = layer
    }

    /// 精致真雪花：六臂、每臂三对递减分枝、中心小六边形，细线条带柔光，
    /// 不描粗蓝边（之前粗边显得脏和丑）。
    private static func snowflakeImage() -> UIImage
    {
        let size = CGSize(width: 72, height: 72)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            c.setLineCap(.round)
            c.setLineJoin(.round)
            let center = CGPoint(x: 36, y: 36)
            func flakePath() -> CGPath
            {
                let path = CGMutablePath()
                // 中心小六边形
                for i in 0..<6
                {
                    let a = CGFloat(i) * .pi / 3 - .pi / 2
                    let pt = CGPoint(x: center.x + cos(a) * 5,
                                     y: center.y + sin(a) * 5)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                for i in 0..<6
                {
                    let angle = CGFloat(i) * .pi / 3 - .pi / 2
                    let dir = CGPoint(x: cos(angle), y: sin(angle))
                    let end = CGPoint(x: center.x + dir.x * 30,
                                      y: center.y + dir.y * 30)
                    path.move(to: center)
                    path.addLine(to: end)
                    // 三对分枝，越靠外越短，角度 45 度
                    for (dist, len) in [(CGFloat(11), CGFloat(11)),
                                        (CGFloat(19), CGFloat(9)),
                                        (CGFloat(26), CGFloat(6))]
                    {
                        let base = CGPoint(x: center.x + dir.x * dist,
                                           y: center.y + dir.y * dist)
                        for sign: CGFloat in [-1, 1]
                        {
                            let ba = angle + sign * .pi / 4
                            path.move(to: base)
                            path.addLine(to: CGPoint(x: base.x + cos(ba) * len,
                                                     y: base.y + sin(ba) * len))
                        }
                    }
                    // 臂端小菱形
                    let tip = CGPoint(x: center.x + dir.x * 33,
                                      y: center.y + dir.y * 33)
                    path.move(to: CGPoint(x: tip.x, y: tip.y - 2.4))
                    path.addLine(to: CGPoint(x: tip.x + 2.4, y: tip.y))
                    path.addLine(to: CGPoint(x: tip.x, y: tip.y + 2.4))
                    path.addLine(to: CGPoint(x: tip.x - 2.4, y: tip.y))
                    path.closeSubpath()
                }
                return path
            }
            // 柔光底（浅色页也能看清轮廓）
            c.saveGState()
            c.setShadow(offset: .zero, blur: 3,
                        color: UIColor(red: 0.45, green: 0.60, blue: 0.82, alpha: 0.65).cgColor)
            c.addPath(flakePath())
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            c.setLineWidth(3.2)
            c.strokePath()
            c.restoreGState()
            c.addPath(flakePath())
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.98).cgColor)
            c.setLineWidth(1.9)
            c.strokePath()
        }
    }
}

// MARK: - 圣诞头部（应用页顶部）

final class XixChristmasHeaderView: UIView
{
    var onCrystalBallTap: (() -> Void)?

    private let backgroundImageView = UIImageView()

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?)
    {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection)
        {
            applyHeaderAppearance()
        }
    }

    /// 深色自动切换黑色夜版头图（贴图保留、屋子开灯、星星/花圈黄灯亮），浅色用原图。
    private func applyHeaderAppearance()
    {
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundImageView.image = dark ? XixEmbeddedIcons.christmasHeaderNight : XixEmbeddedIcons.christmasHeader
        backgroundColor = dark ? .black : UIColor(red: 0.78, green: 0.89, blue: 0.99, alpha: 1)
    }
    private let ballButton = UIButton(type: .custom)

    override init(frame: CGRect)
    {
        super.init(frame: frame)
        clipsToBounds = false // 扭蛋下半截伸到页签行上，和参考图一样

        applyHeaderAppearance()
        backgroundImageView.contentMode = .scaleAspectFill
        backgroundImageView.clipsToBounds = true
        addSubview(backgroundImageView)

        ballButton.setImage(XixEmbeddedIcons.crystalBall, for: .normal)
        ballButton.imageView?.contentMode = .scaleAspectFit
        ballButton.accessibilityLabel = "圣诞水晶球，每日抽奖"
        ballButton.addTarget(self, action: #selector(ballTapped), for: .touchUpInside)
        addSubview(ballButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        backgroundImageView.frame = bounds
        // 参考图坐标（1040 宽）：扭蛋 x 855–1025、y 265–510，头图高 420
        let scale = bounds.width / 1040
        ballButton.frame = CGRect(x: 855 * scale, y: 265 * scale,
                                  width: 170 * scale, height: 245 * scale)
    }

    @objc private func ballTapped()
    {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onCrystalBallTap?()
    }


    func drawCrystalBall(_ c: CGContext, center: CGPoint, radius: CGFloat)
    {
        let circle = UIBezierPath(ovalIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        c.saveGState()
        circle.addClip()
        // 球内浅蓝天空
        let colors = [UIColor(red: 0.78, green: 0.90, blue: 1.0, alpha: 0.92).cgColor,
                      UIColor(red: 0.94, green: 0.98, blue: 1.0, alpha: 0.92).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 1])
        {
            c.drawLinearGradient(gradient,
                                 start: CGPoint(x: center.x, y: center.y - radius),
                                 end: CGPoint(x: center.x, y: center.y + radius), options: [])
        }
        // 球内雪地
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y + radius * 0.38,
                                    width: radius * 2, height: radius)).fill()
        // 球内雪屋
        drawHouse(c, x: center.x - radius * 0.52, groundY: center.y + radius * 0.62,
                  width: radius * 0.72, height: radius * 0.48)
        // 球内圣诞树
        drawPine(c, centerX: center.x + radius * 0.48, groundY: center.y + radius * 0.62,
                 height: radius * 0.78,
                 color: UIColor(red: 0.12, green: 0.46, blue: 0.28, alpha: 1))
        // 高光
        UIColor.white.withAlphaComponent(0.8).setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - radius * 0.66,
                                    y: center.y - radius * 0.74,
                                    width: radius * 0.36, height: radius * 0.17)).fill()
        c.restoreGState()
        UIColor.white.withAlphaComponent(0.95).setStroke()
        circle.lineWidth = 1.6
        circle.stroke()
    }

    // 球内雪屋（drawCrystalBall 用，头图自绘删除时误删，一并补回）
    func drawHouse(_ c: CGContext, x: CGFloat, groundY: CGFloat,
                   width: CGFloat, height: CGFloat)
    {
        let bodyHeight = height * 0.62
        let body = CGRect(x: x, y: groundY - bodyHeight, width: width, height: bodyHeight)
        UIColor(red: 0.55, green: 0.36, blue: 0.22, alpha: 1).setFill()
        UIBezierPath(roundedRect: body, cornerRadius: width * 0.06).fill()
        // 雪顶
        let roof = UIBezierPath()
        roof.move(to: CGPoint(x: x - width * 0.08, y: groundY - bodyHeight))
        roof.addLine(to: CGPoint(x: x + width / 2, y: groundY - height))
        roof.addLine(to: CGPoint(x: x + width * 1.08, y: groundY - bodyHeight))
        roof.close()
        UIColor.white.setFill()
        roof.fill()
        // 暖窗
        UIColor(red: 1.0, green: 0.80, blue: 0.42, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.14, y: groundY - bodyHeight * 0.72,
                                         width: width * 0.24, height: bodyHeight * 0.34),
                     cornerRadius: 2).fill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.62, y: groundY - bodyHeight * 0.72,
                                         width: width * 0.24, height: bodyHeight * 0.34),
                     cornerRadius: 2).fill()
        // 门
        UIColor(red: 0.35, green: 0.20, blue: 0.12, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.40, y: groundY - bodyHeight * 0.52,
                                         width: width * 0.20, height: bodyHeight * 0.52),
                     cornerRadius: 2).fill()
    }

    // 球内圣诞树（drawCrystalBall 用）
    func drawPine(_ c: CGContext, centerX: CGFloat, groundY: CGFloat,
                  height: CGFloat, color: UIColor)
    {
        // 树干
        UIColor(red: 0.40, green: 0.26, blue: 0.15, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: centerX - height * 0.045, y: groundY - height * 0.14,
                                  width: height * 0.09, height: height * 0.14)).fill()
        // 三层树冠
        color.setFill()
        for i in 0..<3
        {
            let layerH = height * 0.42
            let topY = groundY - height + CGFloat(i) * height * 0.26
            let halfW = height * (0.20 + CGFloat(i) * 0.09)
            let tri = UIBezierPath()
            tri.move(to: CGPoint(x: centerX, y: topY))
            tri.addLine(to: CGPoint(x: centerX - halfW, y: topY + layerH))
            tri.addLine(to: CGPoint(x: centerX + halfW, y: topY + layerH))
            tri.close()
            tri.fill()
        }
        // 彩灯
        let lights: [UIColor] = [.systemRed, .systemYellow, .systemBlue, .systemOrange]
        for (i, light) in lights.enumerated()
        {
            light.setFill()
            let lx = centerX + (i % 2 == 0 ? -1 : 1) * height * (0.10 + CGFloat(i) * 0.03)
            let ly = groundY - height * (0.68 - CGFloat(i) * 0.15)
            UIBezierPath(ovalIn: CGRect(x: lx - 2, y: ly - 2, width: 4, height: 4)).fill()
        }
    }
}

// MARK: - 抽奖客户端

struct XixDrawResponse: Decodable
{
    let ok: Bool?
    let already: Bool?
    let prizeDays: Int?
    let sourceURL: URL?
    let expiresAt: Date?
    let message: String?

    enum CodingKeys: String, CodingKey
    {
        case ok, already, message
        case prizeDays = "prize_days"
        case sourceURL = "source_url"
        case expiresAt = "expires_at"
    }
}

enum XixDrawClient
{
    /// 每日一抽，服务端按设备 UDID 判定；中奖直接绑本机下发专属源，
    /// 不展示完整卡密。
    static func draw() async throws -> XixDrawResponse
    {
        guard let endpoint = XixAixSourceConfig.drawEndpoint else
        {
            throw XixAixSourceError.endpointNotConfigured
        }
        let udid: String
        do { udid = try await PairingFileManager.shared.resolveUDID() }
        catch {
            throw XixAixSourceError.serverRejected(
                message: (error as? LocalizedError)?.errorDescription ?? "设备号没读出来，请重试。")
        }
        XixDeviceIDStore.deviceID = udid
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["udid": udid])

        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw XixAixSourceError.network }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else
        {
            let body = try? decoder.decode(XixServerErrorBody.self, from: data)
            throw XixAixSourceError.serverRejected(
                message: body?.message ?? "抽奖尚未开通，请稍后再来。")
        }
        return try decoder.decode(XixDrawResponse.self, from: data)
    }
}

// MARK: - 圣诞水晶球底部弹出页

final class XixCrystalBallViewController: UIViewController
{
    private let ballView = XixBigCrystalBallView()
    private let resultLabel = UILabel()
    private let drawButton = UIButton(type: .system)
    private var isWorking = false

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        let titleLabel = UILabel()
        titleLabel.text = "圣诞水晶球"
        titleLabel.font = .systemFont(ofSize: 26, weight: .bold)
        titleLabel.textColor = .white

        let subtitleLabel = UILabel()
        subtitleLabel.text = "节日彩蛋 · 每天抽一次，最高中 7 天源卡"
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = .secondaryLabel
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        resultLabel.font = .preferredFont(forTextStyle: .headline)
        resultLabel.textAlignment = .center
        resultLabel.numberOfLines = 0
        resultLabel.text = "左右拨动水晶球，或点下面按钮抽奖"


        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = ShellTheme.accentColor
        config.baseForegroundColor = ShellTheme.onAccentColor
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 12, leading: 28, bottom: 12, trailing: 28)
        drawButton.configuration = config
        drawButton.setTitle("抽一次", for: .normal)
        drawButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        drawButton.addTarget(self, action: #selector(drawTapped), for: .touchUpInside)

        let snow = XixSnowView()
        snow.isUserInteractionEnabled = false

        for sub in [snow, titleLabel, subtitleLabel, closeButton,
                    ballView, resultLabel, drawButton]
        {
            sub.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            snow.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            snow.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            snow.topAnchor.constraint(equalTo: view.topAnchor),
            snow.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            closeButton.topAnchor.constraint(equalTo: titleLabel.topAnchor),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            ballView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            ballView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 28),
            ballView.widthAnchor.constraint(equalToConstant: 230),
            ballView.heightAnchor.constraint(equalToConstant: 230),
            resultLabel.topAnchor.constraint(equalTo: ballView.bottomAnchor, constant: 20),
            resultLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            resultLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
                        drawButton.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 18),
            drawButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(ballPanned(_:)))
        ballView.addGestureRecognizer(pan)
        ballView.isUserInteractionEnabled = true
    }

    @objc private func closeTapped()
    {
        dismiss(animated: true)
    }

    @objc private func ballPanned(_ gesture: UIPanGestureRecognizer)
    {
        let translation = gesture.translation(in: view)
        ballView.transform = CGAffineTransform(
            translationX: max(-36, min(36, translation.x)), y: 0)
            .rotated(by: max(-0.12, min(0.12, translation.x / 300)))
        if gesture.state == .ended
        {
            UIView.animate(withDuration: 0.45, delay: 0,
                           usingSpringWithDamping: 0.45, initialSpringVelocity: 0.6)
            {
                self.ballView.transform = .identity
            }
            if abs(translation.x) > 40 { drawTapped() }
        }
    }

    @objc private func drawTapped()
    {
        guard !isWorking else { return }
        isWorking = true
        drawButton.isEnabled = false
        resultLabel.text = "水晶球转动中…"
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        ballView.shake()

        Task { @MainActor in
            defer
            {
                self.isWorking = false
                self.drawButton.isEnabled = true
            }
            do
            {
                let result = try await XixDrawClient.draw()
                let days = result.prizeDays ?? 0
                if days > 0, let sourceURL = result.sourceURL
                {
                    try XixAixSourceStore.save(
                        sourceURL: sourceURL, sourceName: "Aix 软件源",
                        expiresAt: result.expiresAt,
                        cardSuffix: "圣诞抽奖 \(days) 天")
                    try? await XixSourceAdder().addSource(
                        url: sourceURL, name: "Aix 软件源")
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.resultLabel.text = (result.already == true)
                        ? "今天已经抽过了：\(days) 天源卡已绑本机，去源页看看吧"
                        : "恭喜中了 \(days) 天源卡！已绑本机自动激活，去源页看看吧"
                }
                else if days > 0
                {
                    self.resultLabel.text = "中了 \(days) 天源卡，但源下发失败，明天再点一次补发"
                }
                else
                {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    self.resultLabel.text = (result.already == true)
                        ? "今天已经抽过了，明天再来"
                        : "这次没中，明天再来试试手气"
                }
            }
            catch
            {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                self.resultLabel.text = (error as? LocalizedError)?.errorDescription
                    ?? "抽奖失败，请稍后重试"
            }
        }
    }
}

final class XixBigCrystalBallView: UIView
{
    override init(frame: CGRect)
    {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func shake()
    {
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [0, -0.08, 0.08, -0.05, 0.05, 0]
        animation.duration = 0.6
        layer.add(animation, forKey: "shake")
    }

    override func draw(_ rect: CGRect)
    {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let helper = XixChristmasHeaderView()
        helper.drawCrystalBall(
            c, center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2 - 4)
    }
}
#endif
