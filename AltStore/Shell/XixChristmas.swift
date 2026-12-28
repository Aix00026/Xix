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

        titleLabel.text = "Xix"
        titleLabel.font = .systemFont(ofSize: 40, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText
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
            ballButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -64),
            ballButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            ballButton.widthAnchor.constraint(equalToConstant: 64),
            ballButton.heightAnchor.constraint(equalToConstant: 84),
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

    /// Xix 标题头上的圣诞帽（标题在左上，帽子扣在第一个 X 上方）
    private func drawSantaHat(_ c: CGContext)
    {
        let hat = UIBezierPath()
        hat.move(to: CGPoint(x: 26, y: 30))
        hat.addQuadCurve(to: CGPoint(x: 78, y: 16),
                         controlPoint: CGPoint(x: 44, y: 2))
        hat.addQuadCurve(to: CGPoint(x: 70, y: 34),
                         controlPoint: CGPoint(x: 74, y: 26))
        hat.close()
        UIColor.systemRed.setFill()
        hat.fill()
        // 帽檐
        let brim = UIBezierPath(roundedRect: CGRect(x: 22, y: 28, width: 54, height: 11),
                                cornerRadius: 5.5)
        UIColor.white.setFill()
        brim.fill()
        // 帽尖绒球
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: 72, y: 8, width: 15, height: 15)).fill()
    }

    /// 底部雪地 + 圣诞树 + 雪屋 + 普通雪松
    private func drawVillage(_ c: CGContext, in rect: CGRect)
    {
        let groundY = rect.height - 6
        // 远山雪松剪影
        UIColor.systemBlue.withAlphaComponent(0.16).setFill()
        var x: CGFloat = 90
        var i = 0
        while x < rect.width - 10
        {
            let h: CGFloat = (i % 2 == 0) ? 34 : 24
            let tree = UIBezierPath()
            tree.move(to: CGPoint(x: x, y: groundY))
            tree.addLine(to: CGPoint(x: x + 11, y: groundY - h))
            tree.addLine(to: CGPoint(x: x + 22, y: groundY))
            tree.close()
            tree.fill()
            x += 24
            i += 1
        }
        // 圣诞树（带彩灯与星星）
        drawPine(c, centerX: 150, groundY: groundY, height: 58,
                 color: UIColor(red: 0.08, green: 0.42, blue: 0.24, alpha: 1))
        let lights: [UIColor] = [.systemYellow, .systemRed, .systemOrange, .systemPink]
        for (idx, color) in lights.enumerated()
        {
            color.setFill()
            let ly = groundY - 14 - CGFloat(idx) * 11
            let lx: CGFloat = 150 + (idx % 2 == 0 ? -7 : 7)
            UIBezierPath(ovalIn: CGRect(x: lx - 2.5, y: ly - 2.5, width: 5, height: 5)).fill()
        }
        drawStar(c, center: CGPoint(x: 150, y: groundY - 62), radius: 6)
        // 雪屋两间
        drawHouse(c, x: 196, groundY: groundY, width: 46, height: 30)
        drawHouse(c, x: 258, groundY: groundY, width: 34, height: 23)
        // 普通雪松（白绿）
        drawPine(c, centerX: 316, groundY: groundY, height: 42,
                 color: UIColor(red: 0.45, green: 0.62, blue: 0.55, alpha: 1))
        // 雪地
        UIColor.white.withAlphaComponent(0.85).setFill()
        UIBezierPath(rect: CGRect(x: 0, y: groundY, width: rect.width, height: 6)).fill()
    }

    private func drawPine(_ c: CGContext, centerX: CGFloat, groundY: CGFloat,
                          height: CGFloat, color: UIColor)
    {
        color.setFill()
        for tier in 0..<3
        {
            let tierH = height * 0.42
            let bottom = groundY - CGFloat(tier) * height * 0.27
            let halfW = height * (0.34 - CGFloat(tier) * 0.08)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: centerX - halfW, y: bottom))
            path.addLine(to: CGPoint(x: centerX, y: bottom - tierH))
            path.addLine(to: CGPoint(x: centerX + halfW, y: bottom))
            path.close()
            path.fill()
        }
        UIColor.brown.setFill()
        UIBezierPath(rect: CGRect(x: centerX - 3, y: groundY - 5, width: 6, height: 5)).fill()
    }

    private func drawHouse(_ c: CGContext, x: CGFloat, groundY: CGFloat,
                           width: CGFloat, height: CGFloat)
    {
        UIColor(red: 0.72, green: 0.42, blue: 0.24, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: x, y: groundY - height, width: width, height: height)).fill()
        // 雪屋顶
        UIColor.white.setFill()
        let roof = UIBezierPath()
        roof.move(to: CGPoint(x: x - 4, y: groundY - height))
        roof.addLine(to: CGPoint(x: x + width / 2, y: groundY - height - 13))
        roof.addLine(to: CGPoint(x: x + width + 4, y: groundY - height))
        roof.close()
        roof.fill()
        // 暖窗
        UIColor.systemYellow.setFill()
        UIBezierPath(rect: CGRect(x: x + width * 0.18, y: groundY - height * 0.62,
                                  width: 8, height: 9)).fill()
        UIBezierPath(rect: CGRect(x: x + width * 0.62, y: groundY - height * 0.62,
                                  width: 8, height: 9)).fill()
    }

    private func drawStar(_ c: CGContext, center: CGPoint, radius: CGFloat)
    {
        UIColor.systemYellow.setFill()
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

    /// 灵动岛下挂式：松枝花环 + 挂雪花 + 水晶球（可点区域与 ballButton 对齐）
    private func drawGarlandAndBall(_ c: CGContext, in rect: CGRect)
    {
        let garlandY: CGFloat = 12
        let startX = rect.width - 210
        let endX = rect.width - 70
        // 松枝
        c.setStrokeColor(UIColor(red: 0.10, green: 0.38, blue: 0.22, alpha: 1).cgColor)
        c.setLineWidth(7)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: startX, y: garlandY))
        c.addQuadCurve(to: CGPoint(x: endX, y: garlandY),
                       control: CGPoint(x: (startX + endX) / 2, y: garlandY + 16))
        c.strokePath()
        // 红果与小灯
        for i in 0..<7
        {
            let t = CGFloat(i) / 6
            let gx = startX + (endX - startX) * t
            let gy = garlandY + sin(t * .pi) * 8
            (i % 2 == 0 ? UIColor.systemRed : UIColor.systemYellow).setFill()
            UIBezierPath(ovalIn: CGRect(x: gx - 3.5, y: gy - 3.5, width: 7, height: 7)).fill()
        }
        // 挂雪花（左）
        let flakeCenter = CGPoint(x: startX + 42, y: garlandY + 34)
        c.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.75).cgColor)
        c.setLineWidth(1.2)
        c.move(to: CGPoint(x: flakeCenter.x, y: garlandY + 6))
        c.addLine(to: CGPoint(x: flakeCenter.x, y: flakeCenter.y - 10))
        c.strokePath()
        if let flake = UIImage(systemName: "snowflake")?
            .withTintColor(.systemBlue, renderingMode: .alwaysOriginal)
        {
            flake.draw(in: CGRect(x: flakeCenter.x - 11, y: flakeCenter.y - 11,
                                  width: 22, height: 22))
        }
        // 水晶球（右，挂在花环下）
        let ballCenter = CGPoint(x: rect.width - 96, y: 56)
        c.setStrokeColor(UIColor.systemYellow.cgColor)
        c.setLineWidth(1.6)
        c.move(to: CGPoint(x: ballCenter.x, y: garlandY + 6))
        c.addLine(to: CGPoint(x: ballCenter.x, y: ballCenter.y - 24))
        c.strokePath()
        drawCrystalBall(c, center: ballCenter, radius: 24)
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
        guard let udid = XixDeviceIDStore.deviceID else
        {
            throw XixAixSourceError.missingDeviceID
        }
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
    private let deviceField = UITextField()
    private var isWorking = false

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        let titleLabel = UILabel()
        titleLabel.text = "圣诞水晶球"
        titleLabel.font = .systemFont(ofSize: 26, weight: .bold)
        titleLabel.textColor = ShellTheme.primaryText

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

        deviceField.placeholder = "本机设备 ID（UDID，只填一次）"
        deviceField.borderStyle = .roundedRect
        deviceField.autocapitalizationType = .allCharacters
        deviceField.autocorrectionType = .no
        deviceField.keyboardType = .asciiCapable
        deviceField.returnKeyType = .done
        deviceField.text = XixDeviceIDStore.deviceID
        deviceField.isHidden = XixDeviceIDStore.deviceID != nil

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .systemRed
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 12, leading: 28, bottom: 12, trailing: 28)
        drawButton.configuration = config
        drawButton.setTitle("抽一次", for: .normal)
        drawButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        drawButton.addTarget(self, action: #selector(drawTapped), for: .touchUpInside)

        let snow = XixSnowView()
        snow.isUserInteractionEnabled = false

        for sub in [snow, titleLabel, subtitleLabel, closeButton,
                    ballView, resultLabel, deviceField, drawButton]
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
            deviceField.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 16),
            deviceField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            deviceField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            drawButton.topAnchor.constraint(equalTo: deviceField.bottomAnchor, constant: 18),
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
        if XixDeviceIDStore.deviceID == nil
        {
            guard let deviceID = XixDeviceIDStore.normalized(deviceField.text ?? "") else
            {
                resultLabel.text = "先填写本机设备 ID（UDID）再抽奖"
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                return
            }
            XixDeviceIDStore.deviceID = deviceID
            deviceField.isHidden = true
        }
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
