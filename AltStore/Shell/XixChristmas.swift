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
        guard emitter == nil, bounds.width > 0 else { return }
        let layer = CAEmitterLayer()
        layer.emitterPosition = CGPoint(x: bounds.width / 2, y: -10)
        layer.emitterSize = CGSize(width: bounds.width, height: 1)
        layer.emitterShape = .line
        let cell = CAEmitterCell()
        cell.birthRate = 6
        cell.lifetime = 14
        cell.velocity = 28
        cell.velocityRange = 14
        cell.yAcceleration = 6
        cell.xAcceleration = 4
        cell.scale = 0.05
        cell.scaleRange = 0.035
        cell.alphaRange = 0.35
        cell.spin = 0.4
        cell.contents = Self.snowflakeImage().cgImage
        layer.emitterCells = [cell]
        self.layer.addSublayer(layer)
        emitter = layer
    }

    private static func snowflakeImage() -> UIImage
    {
        let size = CGSize(width: 48, height: 48)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.95).cgColor)
            c.setLineWidth(3)
            c.setLineCap(.round)
            let center = CGPoint(x: 24, y: 24)
            for i in 0..<6
            {
                let angle = CGFloat(i) * .pi / 3
                let end = CGPoint(x: center.x + cos(angle) * 18,
                                  y: center.y + sin(angle) * 18)
                c.move(to: center)
                c.addLine(to: end)
                for sign: CGFloat in [-1, 1]
                {
                    let branchAngle = angle + sign * .pi / 4
                    let base = CGPoint(x: center.x + cos(angle) * 11,
                                       y: center.y + sin(angle) * 11)
                    c.move(to: base)
                    c.addLine(to: CGPoint(x: base.x + cos(branchAngle) * 7,
                                          y: base.y + sin(branchAngle) * 7))
                }
            }
            c.strokePath()
        }
    }
}

// MARK: - 圣诞头部（应用页顶部）

final class XixChristmasHeaderView: UIView
{
    var onCrystalBallTap: (() -> Void)?

    private let titleLabel = UILabel()
    private let snowView = XixSnowView()
    private let ballButton = UIButton(type: .custom)

    override init(frame: CGRect)
    {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        titleLabel.text = "" // 标志已含 Xix，不重复文字
        titleLabel.font = .systemFont(ofSize: 40, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        snowView.isUserInteractionEnabled = false
        snowView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(snowView)

        ballButton.accessibilityLabel = "圣诞水晶球，每日抽奖"
        ballButton.addTarget(self, action: #selector(ballTapped), for: .touchUpInside)
        ballButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ballButton)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            snowView.leadingAnchor.constraint(equalTo: leadingAnchor),
            snowView.trailingAnchor.constraint(equalTo: trailingAnchor),
            snowView.topAnchor.constraint(equalTo: topAnchor),
            snowView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ballButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            ballButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            ballButton.widthAnchor.constraint(equalToConstant: 52),
            ballButton.heightAnchor.constraint(equalToConstant: 64),
        ])
        // 挂饰轻轻摆动
        let swing = CABasicAnimation(keyPath: "transform.rotation.z")
        swing.fromValue = -0.06
        swing.toValue = 0.06
        swing.duration = 1.8
        swing.autoreverses = true
        swing.repeatCount = .infinity
        swing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ballButton.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        ballButton.layer.add(swing, forKey: "swing")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func ballTapped()
    {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onCrystalBallTap?()
    }

    override func draw(_ rect: CGRect)
    {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        drawSantaHat(c)
        drawVillage(c, in: rect)
        drawGarlandAndBall(c, in: rect)
    }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?)
    {
        super.traitCollectionDidChange(previousTraitCollection)
        titleLabel.textColor = .white
        setNeedsDisplay()
    }

    /// Xix 标题头上的圣诞帽（比例与标题字号匹配，不拉伸）
    private func drawSantaHat(_ c: CGContext)
    {
        // 帽身：柔和弧线，尖端右垂
        let hat = UIBezierPath()
        hat.move(to: CGPoint(x: 24, y: 34))
        hat.addCurve(to: CGPoint(x: 66, y: 12),
                     controlPoint1: CGPoint(x: 30, y: 14),
                     controlPoint2: CGPoint(x: 48, y: 6))
        hat.addCurve(to: CGPoint(x: 72, y: 30),
                     controlPoint1: CGPoint(x: 76, y: 16),
                     controlPoint2: CGPoint(x: 74, y: 24))
        hat.addLine(to: CGPoint(x: 58, y: 36))
        hat.close()
        UIColor(red: 0.82, green: 0.16, blue: 0.20, alpha: 1).setFill()
        hat.fill()
        // 帽檐（微倾斜胶囊）
        c.saveGState()
        c.translateBy(x: 42, y: 36)
        c.rotate(by: -0.06)
        UIColor.white.setFill()
        UIBezierPath(roundedRect: CGRect(x: -21, y: -5, width: 42, height: 10),
                     cornerRadius: 5).fill()
        c.restoreGState()
        // 绒球
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: 64, y: 6, width: 13, height: 13)).fill()
    }

    /// 底部村庄：一间雪屋 + 圣诞树 + 雪松，雪地渐隐融入背景（无白杠）
    private func drawVillage(_ c: CGContext, in rect: CGRect)
    {
        let groundY = rect.height - 18
        // 远景雪丘（柔和曲线）
        let hill = UIBezierPath()
        hill.move(to: CGPoint(x: 0, y: rect.height))
        hill.addLine(to: CGPoint(x: 0, y: groundY + 6))
        hill.addCurve(to: CGPoint(x: rect.width * 0.55, y: groundY + 2),
                      controlPoint1: CGPoint(x: rect.width * 0.22, y: groundY - 8),
                      controlPoint2: CGPoint(x: rect.width * 0.38, y: groundY + 8))
        hill.addCurve(to: CGPoint(x: rect.width, y: groundY + 8),
                      controlPoint1: CGPoint(x: rect.width * 0.72, y: groundY - 4),
                      controlPoint2: CGPoint(x: rect.width * 0.88, y: groundY + 10))
        hill.addLine(to: CGPoint(x: rect.width, y: rect.height))
        hill.close()
        c.saveGState()
        hill.addClip()
        let snowTop = isDark ? UIColor(red: 0.16, green: 0.20, blue: 0.30, alpha: 1)
                             : UIColor(red: 0.90, green: 0.94, blue: 1.0, alpha: 1)
        let snowBottom = ShellTheme.background
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [snowTop.cgColor, snowBottom.cgColor] as CFArray,
                                     locations: [0, 1])
        {
            c.drawLinearGradient(gradient,
                                 start: CGPoint(x: 0, y: groundY - 10),
                                 end: CGPoint(x: 0, y: rect.height), options: [])
        }
        c.restoreGState()

        // 远山雪松剪影（淡）
        (isDark ? UIColor(red: 0.35, green: 0.50, blue: 0.75, alpha: 0.28)
                : UIColor(red: 0.45, green: 0.62, blue: 0.85, alpha: 0.30)).setFill()
        var x: CGFloat = rect.width * 0.30
        var i = 0
        while x < rect.width - 30
        {
            let h: CGFloat = (i % 2 == 0) ? 30 : 21
            let tree = UIBezierPath()
            tree.move(to: CGPoint(x: x, y: groundY + 4))
            tree.addLine(to: CGPoint(x: x + 9, y: groundY + 4 - h))
            tree.addLine(to: CGPoint(x: x + 18, y: groundY + 4))
            tree.close()
            tree.fill()
            x += 21
            i += 1
        }

        // 圣诞树（左中，精致分层 + 彩灯 + 星星）
        let treeX = rect.width * 0.42
        drawPine(c, centerX: treeX, groundY: groundY + 6, height: 62,
                 color: UIColor(red: 0.10, green: 0.42, blue: 0.26, alpha: 1))
        let lights: [UIColor] = [.systemYellow, .systemRed, .systemOrange, .systemPink, .systemTeal]
        for (idx, color) in lights.enumerated()
        {
            color.setFill()
            let ly = groundY - 8 - CGFloat(idx) * 10
            let lx = treeX + (idx % 2 == 0 ? -8 : 8) * (1 - CGFloat(idx) * 0.12)
            UIBezierPath(ovalIn: CGRect(x: lx - 2.2, y: ly - 2.2, width: 4.4, height: 4.4)).fill()
        }
        drawStar(c, center: CGPoint(x: treeX, y: groundY - 60), radius: 5.5)

        // 一间雪屋（右中）
        drawHouse(c, x: rect.width * 0.58, groundY: groundY + 6, width: 52, height: 34)

        // 普通雪松（屋旁）
        drawPine(c, centerX: rect.width * 0.58 + 72, groundY: groundY + 6, height: 44,
                 color: UIColor(red: 0.30, green: 0.52, blue: 0.44, alpha: 1))
    }

    private func drawPine(_ c: CGContext, centerX: CGFloat, groundY: CGFloat,
                          height: CGFloat, color: UIColor)
    {
        // 树干
        UIColor(red: 0.42, green: 0.28, blue: 0.18, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: centerX - 2.5, y: groundY - 6, width: 5, height: 6),
                     cornerRadius: 1.5).fill()
        for tier in 0..<3
        {
            let tierH = height * 0.44
            let bottom = groundY - 4 - CGFloat(tier) * height * 0.26
            let halfW = height * (0.32 - CGFloat(tier) * 0.075)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: centerX - halfW, y: bottom))
            path.addQuadCurve(to: CGPoint(x: centerX, y: bottom - tierH),
                              controlPoint: CGPoint(x: centerX - halfW * 0.35, y: bottom - tierH * 0.55))
            path.addQuadCurve(to: CGPoint(x: centerX + halfW, y: bottom),
                              controlPoint: CGPoint(x: centerX + halfW * 0.35, y: bottom - tierH * 0.55))
            path.addQuadCurve(to: CGPoint(x: centerX - halfW, y: bottom),
                              controlPoint: CGPoint(x: centerX, y: bottom + 4))
            path.close()
            color.setFill()
            path.fill()
            // 积雪高光
            UIColor.white.withAlphaComponent(isDark ? 0.35 : 0.55).setFill()
            UIBezierPath(ovalIn: CGRect(x: centerX - halfW * 0.55, y: bottom - 3,
                                        width: halfW * 0.7, height: 4)).fill()
        }
    }

    private func drawHouse(_ c: CGContext, x: CGFloat, groundY: CGFloat,
                           width: CGFloat, height: CGFloat)
    {
        // 墙体（暖木色，圆角）
        UIColor(red: 0.66, green: 0.42, blue: 0.28, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x, y: groundY - height, width: width, height: height),
                     cornerRadius: 3).fill()
        // 雪屋顶（厚雪弧线）
        UIColor.white.setFill()
        let roof = UIBezierPath()
        roof.move(to: CGPoint(x: x - 5, y: groundY - height + 2))
        roof.addQuadCurve(to: CGPoint(x: x + width / 2, y: groundY - height - 15),
                          controlPoint: CGPoint(x: x + width * 0.22, y: groundY - height - 11))
        roof.addQuadCurve(to: CGPoint(x: x + width + 5, y: groundY - height + 2),
                          controlPoint: CGPoint(x: x + width * 0.78, y: groundY - height - 11))
        roof.addQuadCurve(to: CGPoint(x: x - 5, y: groundY - height + 2),
                          controlPoint: CGPoint(x: x + width / 2, y: groundY - height + 7))
        roof.close()
        roof.fill()
        // 烟囱 + 烟
        UIColor(red: 0.55, green: 0.35, blue: 0.25, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: x + width * 0.68, y: groundY - height - 12, width: 7, height: 12)).fill()
        UIColor.white.withAlphaComponent(0.7).setFill()
        UIBezierPath(ovalIn: CGRect(x: x + width * 0.68, y: groundY - height - 19, width: 8, height: 6)).fill()
        UIBezierPath(ovalIn: CGRect(x: x + width * 0.68 + 3, y: groundY - height - 24, width: 6, height: 5)).fill()
        // 门 + 暖窗（圆角、发光）
        UIColor(red: 0.45, green: 0.26, blue: 0.16, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.42, y: groundY - 18, width: 11, height: 18),
                     cornerRadius: 4).fill()
        UIColor(red: 1.0, green: 0.78, blue: 0.35, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.14, y: groundY - height * 0.66, width: 10, height: 11),
                     cornerRadius: 2).fill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.74, y: groundY - height * 0.66, width: 10, height: 11),
                     cornerRadius: 2).fill()
    }

    private func drawStar(_ c: CGContext, center: CGPoint, radius: CGFloat)
    {
        UIColor(red: 1.0, green: 0.80, blue: 0.25, alpha: 1).setFill()
        let path = UIBezierPath()
        for i in 0..<10
        {
            let r = i % 2 == 0 ? radius : radius * 0.45
            let angle = CGFloat(i) * .pi / 5 - .pi / 2
            let point = CGPoint(x: center.x + cos(angle) * r,
                                y: center.y + sin(angle) * r)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        path.fill()
    }

    /// 右上角 ➕ 下面吊着的水晶球挂件（小巧、轻摆、可点）
    private func drawGarlandAndBall(_ c: CGContext, in rect: CGRect)
    {
        // 灵动岛下松枝花环（居中轻摆视觉）：松枝弧 + 雪花 + 红球
        c.setStrokeColor(UIColor(red: 0.12, green: 0.42, blue: 0.26, alpha: 1).cgColor)
        c.setLineWidth(4)
        c.setLineCap(.round)
        let garland = UIBezierPath()
        garland.move(to: CGPoint(x: rect.width/2 - 46, y: 2))
        garland.addQuadCurve(to: CGPoint(x: rect.width/2 + 46, y: 2),
                             controlPoint: CGPoint(x: rect.width/2, y: 26))
        garland.stroke()
        for (dx, dy) in [(-30, 10), (0, 16), (30, 10)] as [(CGFloat, CGFloat)] {
            UIColor.systemRed.setFill()
            UIBezierPath(ovalIn: CGRect(x: rect.width/2 + dx - 3, y: dy, width: 6, height: 6)).fill()
        }
        UIColor.white.setStroke()
        c.setLineWidth(1.3)
        for dx: CGFloat in [-16, 16] {
            let cx = rect.width/2 + dx; let cy: CGFloat = 13
            for angle in [0, CGFloat.pi/3, 2*CGFloat.pi/3] {
                c.move(to: CGPoint(x: cx - cos(angle)*5, y: cy - sin(angle)*5))
                c.addLine(to: CGPoint(x: cx + cos(angle)*5, y: cy + sin(angle)*5))
            }
        }
        c.strokePath()
        let ballCenter = CGPoint(x: rect.width - 34, y: 42)
        // 吊绳
        c.setStrokeColor(UIColor(red: 0.85, green: 0.65, blue: 0.25, alpha: 1).cgColor)
        c.setLineWidth(1.4)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: ballCenter.x, y: 0))
        c.addLine(to: CGPoint(x: ballCenter.x, y: ballCenter.y - 15))
        c.strokePath()
        // 吊环
        c.setStrokeColor(UIColor(red: 0.85, green: 0.65, blue: 0.25, alpha: 1).cgColor)
        c.setLineWidth(1.6)
        c.strokeEllipse(in: CGRect(x: ballCenter.x - 3.5, y: ballCenter.y - 19, width: 7, height: 7))
        // 松枝小簇
        c.setStrokeColor(UIColor(red: 0.12, green: 0.42, blue: 0.26, alpha: 1).cgColor)
        c.setLineWidth(3)
        for dx: CGFloat in [-10, -5, 5, 10]
        {
            c.move(to: CGPoint(x: ballCenter.x, y: 4))
            c.addQuadCurve(to: CGPoint(x: ballCenter.x + dx, y: 12),
                           control: CGPoint(x: ballCenter.x + dx * 0.5, y: 2))
        }
        c.strokePath()
        UIColor.systemRed.setFill()
        UIBezierPath(ovalIn: CGRect(x: ballCenter.x - 12, y: 8, width: 5, height: 5)).fill()
        UIBezierPath(ovalIn: CGRect(x: ballCenter.x + 7, y: 8, width: 5, height: 5)).fill()
        drawCrystalBall(c, center: ballCenter, radius: 15)
    }

    func drawCrystalBall(_ c: CGContext, center: CGPoint, radius: CGFloat)
    {
        let circle = UIBezierPath(ovalIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        c.saveGState()
        circle.addClip()
        let colors = [UIColor(red: 0.35, green: 0.75, blue: 1, alpha: 1).cgColor,
                      UIColor(red: 0.30, green: 0.35, blue: 0.95, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 1])
        {
            c.drawLinearGradient(gradient,
                                 start: CGPoint(x: center.x - radius, y: center.y - radius),
                                 end: CGPoint(x: center.x + radius, y: center.y + radius),
                                 options: [])
        }
        // 球内雪地
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y + radius * 0.45,
                                    width: radius * 2, height: radius)).fill()
        // 礼物盒
        let giftW = radius * 0.72
        UIColor.systemRed.setFill()
        UIBezierPath(roundedRect: CGRect(x: center.x - giftW / 2,
                                         y: center.y + radius * 0.05,
                                         width: giftW, height: giftW * 0.8),
                     cornerRadius: 3).fill()
        UIColor.systemYellow.setFill()
        UIBezierPath(rect: CGRect(x: center.x - 2, y: center.y + radius * 0.05,
                                  width: 4, height: giftW * 0.8)).fill()
        // 高光
        UIColor.white.withAlphaComponent(0.75).setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - radius * 0.62,
                                    y: center.y - radius * 0.72,
                                    width: radius * 0.34, height: radius * 0.16)).fill()
        c.restoreGState()
        UIColor.white.withAlphaComponent(0.9).setStroke()
        circle.lineWidth = 1.5
        circle.stroke()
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
