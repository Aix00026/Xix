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
            ballButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            ballButton.topAnchor.constraint(equalTo: topAnchor, constant: 56),
            ballButton.widthAnchor.constraint(equalToConstant: 68),
            ballButton.heightAnchor.constraint(equalToConstant: 72),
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
        drawSky(c, in: rect)
        drawGarland(c, in: rect)
        drawVillage(c, in: rect)
        drawSantaHat(c)
        drawHangingBall(c, in: rect)
    }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?)
    {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }

    /// 参考图：整页浅蓝雪景，天空上深下浅，底部与页面底色衔接
    private func drawSky(_ c: CGContext, in rect: CGRect)
    {
        let top = isDark ? UIColor(red: 0.10, green: 0.18, blue: 0.32, alpha: 1)
                         : UIColor(red: 0.62, green: 0.80, blue: 0.97, alpha: 1)
        let bottom = isDark ? UIColor(red: 0.07, green: 0.12, blue: 0.22, alpha: 1)
                            : UIColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [top.cgColor, bottom.cgColor] as CFArray,
                              locations: [0, 1])
        {
            c.drawLinearGradient(g, start: .zero,
                                 end: CGPoint(x: 0, y: rect.height), options: [])
        }
        // 静止雪点（飘雪层之外，参考图里散布的小雪花）
        UIColor.white.withAlphaComponent(isDark ? 0.5 : 0.85).setFill()
        let dots: [(CGFloat, CGFloat, CGFloat)] = [
            (0.16, 0.10, 2.2), (0.30, 0.22, 1.6), (0.44, 0.08, 2.6),
            (0.58, 0.30, 1.8), (0.70, 0.14, 2.2), (0.82, 0.36, 1.6),
            (0.24, 0.48, 1.8), (0.64, 0.52, 2.4), (0.90, 0.10, 1.8),
            (0.08, 0.36, 1.6), (0.50, 0.44, 1.5), (0.76, 0.58, 1.7),
        ]
        for (fx, fy, r) in dots
        {
            UIBezierPath(ovalIn: CGRect(x: rect.width * fx - r, y: rect.height * fy - r,
                                        width: r * 2, height: r * 2)).fill()
        }
    }

    /// 参考图：顶部中右横向松枝花环，红浆果 + 垂下的暖黄小灯
    private func drawGarland(_ c: CGContext, in rect: CGRect)
    {
        let y: CGFloat = 8
        let x0 = rect.width * 0.42
        let x1 = rect.width * 0.86
        // 松枝主干（双层弧线）
        for (dy, w, alpha) in [(CGFloat(0), CGFloat(7), CGFloat(1)), (5, 5, 0.85)] as [(CGFloat, CGFloat, CGFloat)]
        {
            c.setStrokeColor(UIColor(red: 0.13, green: 0.40, blue: 0.25, alpha: alpha).cgColor)
            c.setLineWidth(w)
            c.setLineCap(.round)
            let branch = UIBezierPath()
            branch.move(to: CGPoint(x: x0, y: y + dy))
            branch.addQuadCurve(to: CGPoint(x: x1, y: y + dy),
                                controlPoint: CGPoint(x: (x0 + x1) / 2, y: y + dy + 9))
            branch.stroke()
        }
        // 针叶短刺
        c.setStrokeColor(UIColor(red: 0.16, green: 0.48, blue: 0.30, alpha: 1).cgColor)
        c.setLineWidth(1.6)
        var x = x0 + 4
        while x < x1 - 2
        {
            let t = (x - x0) / (x1 - x0)
            let by = y + sin(t * .pi) * 4.5
            c.move(to: CGPoint(x: x, y: by))
            c.addLine(to: CGPoint(x: x - 3, y: by + 6))
            c.move(to: CGPoint(x: x, y: by))
            c.addLine(to: CGPoint(x: x + 3, y: by + 6))
            x += 7
        }
        c.strokePath()
        // 积雪
        UIColor.white.withAlphaComponent(0.9).setFill()
        for fx: CGFloat in [0.47, 0.60, 0.73, 0.83]
        {
            UIBezierPath(ovalIn: CGRect(x: rect.width * fx - 7, y: y - 4, width: 14, height: 5)).fill()
        }
        // 红浆果簇
        for fx: CGFloat in [0.55, 0.58, 0.70, 0.73]
        {
            UIColor(red: 0.85, green: 0.15, blue: 0.20, alpha: 1).setFill()
            let bx = rect.width * fx
            for (dx, dy) in [(0, 0), (5, 3), (-4, 4)] as [(CGFloat, CGFloat)]
            {
                UIBezierPath(ovalIn: CGRect(x: bx + dx - 3, y: y + 2 + dy - 3, width: 6, height: 6)).fill()
            }
        }
        // 垂下的暖黄小灯
        for fx: CGFloat in [0.50, 0.63, 0.78]
        {
            let lx = rect.width * fx
            c.setStrokeColor(UIColor(red: 0.85, green: 0.65, blue: 0.25, alpha: 1).cgColor)
            c.setLineWidth(1)
            c.move(to: CGPoint(x: lx, y: y + 8))
            c.addLine(to: CGPoint(x: lx, y: y + 15))
            c.strokePath()
            UIColor(red: 1.0, green: 0.82, blue: 0.40, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: lx - 3, y: y + 15, width: 6, height: 7)).fill()
        }
    }

    /// 参考图：圣诞帽戴在 Xix 最后一个字母上，向右歪，红帽白檐白绒球
    private func drawSantaHat(_ c: CGContext)
    {
        c.saveGState()
        c.translateBy(x: 86, y: 30)
        c.rotate(by: 0.28)
        let hat = UIBezierPath()
        hat.move(to: CGPoint(x: -24, y: 6))
        hat.addCurve(to: CGPoint(x: 8, y: -20),
                     controlPoint1: CGPoint(x: -18, y: -14),
                     controlPoint2: CGPoint(x: -4, y: -22))
        hat.addCurve(to: CGPoint(x: 26, y: -6),
                     controlPoint1: CGPoint(x: 20, y: -18),
                     controlPoint2: CGPoint(x: 27, y: -14))
        hat.addCurve(to: CGPoint(x: 18, y: 8),
                     controlPoint1: CGPoint(x: 24, y: 0),
                     controlPoint2: CGPoint(x: 21, y: 5))
        hat.close()
        UIColor(red: 0.86, green: 0.14, blue: 0.18, alpha: 1).setFill()
        hat.fill()
        // 帽檐
        UIColor.white.setFill()
        UIBezierPath(roundedRect: CGRect(x: -26, y: 2, width: 46, height: 11),
                     cornerRadius: 5.5).fill()
        // 绒球
        UIBezierPath(ovalIn: CGRect(x: 20, y: -14, width: 14, height: 14)).fill()
        c.restoreGState()
    }

    /// 参考图：底部雪松剪影一排 + 绿色圣诞树 + 两间雪屋，压在页签上方
    private func drawVillage(_ c: CGContext, in rect: CGRect)
    {
        let groundY = rect.height - 2
        // 远景蓝灰雪松
        (isDark ? UIColor(red: 0.35, green: 0.50, blue: 0.75, alpha: 0.45)
                : UIColor(red: 0.62, green: 0.76, blue: 0.92, alpha: 0.85)).setFill()
        var x: CGFloat = 2
        var i = 0
        while x < rect.width
        {
            let h: CGFloat = [34, 24, 40, 28][i % 4]
            let w: CGFloat = 22
            let tree = UIBezierPath()
            tree.move(to: CGPoint(x: x, y: groundY))
            tree.addLine(to: CGPoint(x: x + w / 2, y: groundY - h))
            tree.addLine(to: CGPoint(x: x + w, y: groundY))
            tree.close()
            tree.fill()
            x += 17
            i += 1
        }
        // 近景白色雪松（错落）
        (isDark ? UIColor(red: 0.75, green: 0.85, blue: 0.98, alpha: 0.75)
                : UIColor.white.withAlphaComponent(0.95)).setFill()
        x = 10
        i = 0
        while x < rect.width
        {
            let h: CGFloat = [26, 36, 22, 32][i % 4]
            let w: CGFloat = 20
            let tree = UIBezierPath()
            tree.move(to: CGPoint(x: x, y: groundY))
            tree.addLine(to: CGPoint(x: x + w / 2, y: groundY - h))
            tree.addLine(to: CGPoint(x: x + w, y: groundY))
            tree.close()
            tree.fill()
            x += 23
            i += 1
        }

        // 绿色圣诞树（左中，彩灯 + 金星）
        let treeX = rect.width * 0.335
        drawPine(c, centerX: treeX, groundY: groundY, height: 66,
                 color: UIColor(red: 0.09, green: 0.42, blue: 0.26, alpha: 1))
        let lights: [UIColor] = [.systemYellow, .systemOrange, .systemYellow, .systemRed, .systemYellow, .systemOrange]
        for (idx, color) in lights.enumerated()
        {
            color.setFill()
            let ly = groundY - 12 - CGFloat(idx) * 9
            let lx = treeX + (idx % 2 == 0 ? -9 : 9) * (1 - CGFloat(idx) * 0.10)
            UIBezierPath(ovalIn: CGRect(x: lx - 2.4, y: ly - 2.4, width: 4.8, height: 4.8)).fill()
        }
        drawStar(c, center: CGPoint(x: treeX, y: groundY - 68), radius: 6)

        // 两间雪屋（中部一大一小）
        drawHouse(c, x: rect.width * 0.405, groundY: groundY, width: 46, height: 30)
        drawHouse(c, x: rect.width * 0.555, groundY: groundY, width: 34, height: 23)
    }

    private func drawPine(_ c: CGContext, centerX: CGFloat, groundY: CGFloat,
                          height: CGFloat, color: UIColor)
    {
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
            UIColor.white.withAlphaComponent(isDark ? 0.35 : 0.55).setFill()
            UIBezierPath(ovalIn: CGRect(x: centerX - halfW * 0.55, y: bottom - 3,
                                        width: halfW * 0.7, height: 4)).fill()
        }
    }

    private func drawHouse(_ c: CGContext, x: CGFloat, groundY: CGFloat,
                           width: CGFloat, height: CGFloat)
    {
        UIColor(red: 0.72, green: 0.45, blue: 0.28, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x, y: groundY - height, width: width, height: height),
                     cornerRadius: 3).fill()
        // 雪屋顶
        UIColor.white.setFill()
        let roof = UIBezierPath()
        roof.move(to: CGPoint(x: x - 4, y: groundY - height + 2))
        roof.addQuadCurve(to: CGPoint(x: x + width / 2, y: groundY - height - 13),
                          controlPoint: CGPoint(x: x + width * 0.22, y: groundY - height - 10))
        roof.addQuadCurve(to: CGPoint(x: x + width + 4, y: groundY - height + 2),
                          controlPoint: CGPoint(x: x + width * 0.78, y: groundY - height - 10))
        roof.addQuadCurve(to: CGPoint(x: x - 4, y: groundY - height + 2),
                          controlPoint: CGPoint(x: x + width / 2, y: groundY - height + 6))
        roof.close()
        roof.fill()
        // 暖窗
        UIColor(red: 1.0, green: 0.80, blue: 0.38, alpha: 1).setFill()
        let winW = width * 0.20
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.16, y: groundY - height * 0.68,
                                         width: winW, height: height * 0.36), cornerRadius: 2).fill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.64, y: groundY - height * 0.68,
                                         width: winW, height: height * 0.36), cornerRadius: 2).fill()
        // 门
        UIColor(red: 0.45, green: 0.26, blue: 0.16, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: x + width * 0.42, y: groundY - height * 0.52,
                                         width: width * 0.17, height: height * 0.52),
                     cornerRadius: 3).fill()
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

    /// 参考图：右上加号（系统液态玻璃）下方金链吊着水晶球扭蛋，红蝴蝶结，球内雪屋圣诞树
    private func drawHangingBall(_ c: CGContext, in rect: CGRect)
    {
        let center = CGPoint(x: rect.width - 38, y: 94)
        let radius: CGFloat = 31
        // 金链（从加号下方垂到球顶）
        c.setStrokeColor(UIColor(red: 0.82, green: 0.62, blue: 0.24, alpha: 1).cgColor)
        c.setLineWidth(1.6)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: center.x, y: -2))
        c.addLine(to: CGPoint(x: center.x, y: center.y - radius - 6))
        c.strokePath()
        // 链珠
        UIColor(red: 0.90, green: 0.70, blue: 0.30, alpha: 1).setFill()
        var cy: CGFloat = 4
        while cy < center.y - radius - 8
        {
            UIBezierPath(ovalIn: CGRect(x: center.x - 1.8, y: cy, width: 3.6, height: 3.6)).fill()
            cy += 7
        }
        // 金色吊环 + 红蝴蝶结
        c.setStrokeColor(UIColor(red: 0.82, green: 0.62, blue: 0.24, alpha: 1).cgColor)
        c.setLineWidth(2)
        c.strokeEllipse(in: CGRect(x: center.x - 4, y: center.y - radius - 9, width: 8, height: 8))
        UIColor(red: 0.86, green: 0.14, blue: 0.20, alpha: 1).setFill()
        for dir: CGFloat in [-1, 1]
        {
            let bow = UIBezierPath()
            bow.move(to: CGPoint(x: center.x, y: center.y - radius + 1))
            bow.addQuadCurve(to: CGPoint(x: center.x + dir * 13, y: center.y - radius - 5),
                             controlPoint: CGPoint(x: center.x + dir * 8, y: center.y - radius - 8))
            bow.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius + 1),
                             controlPoint: CGPoint(x: center.x + dir * 8, y: center.y - radius + 5))
            bow.close()
            bow.fill()
        }
        UIBezierPath(ovalIn: CGRect(x: center.x - 3.5, y: center.y - radius - 2.5,
                                    width: 7, height: 7)).fill()
        drawCrystalBall(c, center: center, radius: radius)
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
