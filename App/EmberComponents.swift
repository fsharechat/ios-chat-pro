// App/EmberComponents.swift
import UIKit

// MARK: - 丝带几何

/// 熔岩丝带的公共几何：正弦中心线 + 更慢的正弦调制粗细。
private enum RibbonGeometry {
    struct Band {
        var baseY: CGFloat
        var amplitude: CGFloat
        var wavelength: CGFloat
        var phase: CGFloat
        var thickness: CGFloat
        var thicknessWavelength: CGFloat
        var thicknessPhase: CGFloat
    }

    /// 一条丝带的闭合轮廓，以及上沿（白色发丝高光）路径。
    static func paths(for band: Band, width: CGFloat, samples: Int = 72) -> (shape: CGPath, crest: CGPath) {
        var top: [CGPoint] = []
        var bottom: [CGPoint] = []
        let count = max(samples, 2)
        for i in 0..<count {
            let x = width * CGFloat(i) / CGFloat(count - 1)
            let center = band.baseY + band.amplitude * sin(2 * .pi * x / band.wavelength + band.phase)
            let swell = 0.55 + 0.45 * sin(2 * .pi * x / band.thicknessWavelength + band.thicknessPhase)
            let half = band.thickness * swell / 2
            top.append(CGPoint(x: x, y: center - half))
            bottom.append(CGPoint(x: x, y: center + half))
        }
        let shape = CGMutablePath()
        shape.addLines(between: top)
        for point in bottom.reversed() { shape.addLine(to: point) }
        shape.closeSubpath()
        let crest = CGMutablePath()
        crest.addLines(between: top)
        return (shape, crest)
    }

    static func fill(_ path: CGPath, in context: CGContext, colors: [UIColor], from start: CGPoint, to end: CGPoint) {
        let cgColors = colors.map(\.cgColor) as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: nil) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
}

// MARK: - Ribbon Field（每屏至多一处）

/// 大幅熔岩丝带：6–7 条带，violet → gold 层叠，每条带 1pt 白色高光；
/// 先画一遍模糊（热度），再叠一遍清晰；下方 2/3 覆盖 canvas 渐变遮罩，
/// 让叠在上面的文字始终落在暗处。按 DESIGN.md，一个页面只放一处。
final class RibbonFieldView: UIView {
    /// 随机种子：不同页面用不同种子，丝带形态不重复。
    var seed: CGFloat = 0 { didSet { setNeedsRender() } }
    /// 是否绘制底部 canvas 遮罩（文字叠在下方时需要）。
    var showsScrim = true { didSet { scrimLayer.isHidden = !showsScrim } }

    private let glowView = UIImageView()
    private let crispView = UIImageView()
    private let scrimLayer = CAGradientLayer()
    private var renderedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        // 底色与遮罩跟随当前 canvas：浅色下丝带淡入奶油底，不出现深色断层。
        // 需要深色舞台的容器（如英雄卡）自行设 overrideUserInterfaceStyle = .dark。
        backgroundColor = Ember.Color.canvas
        glowView.contentMode = .scaleToFill
        crispView.contentMode = .scaleToFill
        addSubview(glowView)
        addSubview(crispView)
        scrimLayer.locations = [0.33, 0.66, 1]
        layer.addSublayer(scrimLayer)
        updateScrimColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        glowView.frame = bounds
        crispView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimLayer.frame = bounds
        CATransaction.commit()
        if bounds.size != renderedSize { render() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateScrimColors()
    }

    private func updateScrimColors() {
        let canvas = Ember.Color.canvas.resolvedColor(with: traitCollection)
        scrimLayer.colors = [canvas.withAlphaComponent(0).cgColor,
                             canvas.withAlphaComponent(0.62).cgColor,
                             canvas.withAlphaComponent(0.97).cgColor]
    }

    private func setNeedsRender() {
        renderedSize = .zero
        setNeedsLayout()
    }

    private func bands(in size: CGSize) -> [RibbonGeometry.Band] {
        let count = 7
        return (0..<count).map { index in
            let i = CGFloat(index)
            return RibbonGeometry.Band(
                baseY: size.height * (0.16 + i * 0.085),
                amplitude: size.height * (0.07 + 0.012 * i),
                wavelength: size.width * (1.05 + 0.13 * sin(i * 1.7 + seed)),
                phase: i * 0.9 + seed * 1.3,
                thickness: size.height * (0.20 - 0.012 * i),
                thicknessWavelength: size.width * (0.8 + 0.1 * i),
                thicknessPhase: i * 1.4 + seed
            )
        }
    }

    /// 第 i 条带取光谱中相邻两色做两段渐变：最早的带是 violet → magenta，最后是 orange → gold。
    private func colors(forBand index: Int, of count: Int) -> [UIColor] {
        let spectrum = Ember.spectrum
        let t = CGFloat(index) / CGFloat(max(count - 1, 1)) * CGFloat(spectrum.count - 2)
        let lower = min(Int(t), spectrum.count - 2)
        return [spectrum[lower], spectrum[lower + 1]]
    }

    private func render() {
        let size = bounds.size
        renderedSize = size
        guard size.width > 0, size.height > 0 else { return }
        let bands = bands(in: size)
        let format = UIGraphicsImageRendererFormat.preferred()
        let crisp = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let context = ctx.cgContext
            for (index, band) in bands.enumerated() {
                let (shape, crest) = RibbonGeometry.paths(for: band, width: size.width)
                RibbonGeometry.fill(shape, in: context, colors: colors(forBand: index, of: bands.count),
                                    from: CGPoint(x: 0, y: band.baseY - band.thickness),
                                    to: CGPoint(x: size.width, y: band.baseY + band.thickness))
                context.addPath(crest)
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.28).cgColor)
                context.setLineWidth(1)
                context.strokePath()
            }
        }
        crispView.image = crisp
        glowView.image = Self.blurred(crisp, radius: 30)
    }

    private static func blurred(_ image: UIImage, radius: CGFloat) -> UIImage? {
        guard let input = CIImage(image: image),
              let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = CIContext(options: nil).createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: .up)
    }
}

// MARK: - Ribbon Strand（唯一的装饰线）

/// 细丝带：三条带沿中线起伏，振幅为高度的 24%，约 130pt 一个波，从左到右走完光谱。
/// 用作分区分割线、进度条、占比计量。`progress < 1` 时彩色部分只画到进度处，
/// 其余为单色轨道；`fadesOut` 让右端渐隐（分区标题里使用）。
final class RibbonStrandView: UIView {
    var progress: CGFloat = 1 { didSet { setNeedsDisplay() } }
    var fadesOut = false { didSet { updateFadeMask() } }
    var phase: CGFloat = 0 { didSet { setNeedsDisplay() } }

    private let fadeMask = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0).cgColor]
        fadeMask.locations = [0.35, 1]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Ember.Spacing.strandHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fadeMask.frame = bounds
    }

    private func updateFadeMask() {
        layer.mask = fadesOut ? fadeMask : nil
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        let height = bounds.height
        let width = bounds.width
        let bands: [RibbonGeometry.Band] = (0..<3).map { index in
            let i = CGFloat(index)
            return RibbonGeometry.Band(
                baseY: height / 2,
                amplitude: height * 0.24,
                wavelength: 130 + 18 * i,
                phase: phase + i * 2.1,
                thickness: height * (0.46 - 0.1 * i),
                thicknessWavelength: 90 + 30 * i,
                thicknessPhase: i * 1.3 + phase
            )
        }
        let samples = max(Int(width / 4), 24)
        let track = Ember.Color.strandTrack.resolvedColor(with: traitCollection)
        let split = width * min(max(progress, 0), 1)
        for band in bands {
            let (shape, _) = RibbonGeometry.paths(for: band, width: width, samples: samples)
            if split < width {
                context.saveGState()
                context.clip(to: CGRect(x: split, y: 0, width: width - split, height: height))
                context.addPath(shape)
                context.setFillColor(track.cgColor)
                context.fillPath()
                context.restoreGState()
            }
            if split > 0 {
                context.saveGState()
                context.clip(to: CGRect(x: 0, y: 0, width: split, height: height))
                RibbonGeometry.fill(shape, in: context, colors: Ember.spectrum,
                                    from: .zero, to: CGPoint(x: max(width, 1), y: 0))
                context.restoreGState()
            }
        }
    }
}

// MARK: - 琥珀主按钮

/// gold → orange 对角渐变的胶囊按钮，暖黑文字，橙色光晕，按下缩放 0.97。
/// 全应用唯一允许的渐变填充。
final class AmberButton: UIButton {
    private let gradientLayer = CAGradientLayer()

    init(title: String, systemImage: String? = nil) {
        super.init(frame: .zero)
        gradientLayer.colors = Ember.amberGradient.map(\.cgColor)
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradientLayer, at: 0)
        Ember.Shadow.applyAmberGlow(to: layer)

        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = Ember.Color.onAmber
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22)
        config.imagePadding = 8
        if let systemImage {
            config.image = UIImage(systemName: systemImage,
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .heavy))
        }
        configuration = config
        setTitle(title, for: .normal)
        heightAnchor.constraint(greaterThanOrEqualToConstant: Ember.Spacing.buttonHeight).isActive = true

        configurationUpdateHandler = { button in
            guard var config = button.configuration else { return }
            let title = button.title(for: .normal) ?? ""
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([
                .font: Ember.Typography.button.font,
                .foregroundColor: Ember.Color.onAmber,
            ]))
            config.background.backgroundColor = .clear
            button.configuration = config
            button.alpha = button.isEnabled ? 1 : 0.45
            let pressed = button.isHighlighted
            UIView.animate(withDuration: 0.15) {
                button.transform = pressed ? CGAffineTransform(scaleX: Ember.Motion.pressedScale, y: Ember.Motion.pressedScale) : .identity
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setTitle(_ title: String?, for state: UIControl.State) {
        super.setTitle(title, for: state)
        setNeedsUpdateConfiguration()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        gradientLayer.cornerRadius = bounds.height / 2
        CATransaction.commit()
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    }
}

// MARK: - 玻璃圆形按钮

/// 叠在丝带上的控件：白 12% 玻璃 + 14% 描边的圆形图标按钮。
final class GlassIconButton: UIButton {
    init(systemImage: String, diameter: CGFloat = Ember.Size.glassIcon, pointSize: CGFloat = 16) {
        super.init(frame: .zero)
        setImage(UIImage(systemName: systemImage,
                         withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)), for: .normal)
        tintColor = Ember.Night.text
        backgroundColor = Ember.Night.glass
        layer.borderColor = Ember.Night.glassStroke.cgColor
        layer.borderWidth = 1
        layer.cornerRadius = diameter / 2
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isHighlighted: Bool {
        didSet {
            let scale = isHighlighted ? Ember.Motion.pressedScale : 1
            UIView.animate(withDuration: 0.15) { self.transform = CGAffineTransform(scaleX: scale, y: scale) }
        }
    }
}

// MARK: - Eyebrow 标签

/// 全大写的小标签（+1.4 字距）。`glass` 为 true 时包一层玻璃胶囊，带一个金色圆点。
final class EyebrowLabel: UIView {
    private let label = UILabel()
    private let dot = UIView()

    init(text: String, glass: Bool, color: UIColor = Ember.Color.secondary) {
        super.init(frame: .zero)
        label.attributedText = NSAttributedString(string: text.uppercased(),
                                                  attributes: Ember.Typography.eyebrow.attributes(color: color))
        let stack = UIStackView(arrangedSubviews: glass ? [dot, label] : [label])
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        dot.backgroundColor = Ember.Night.gold
        dot.layer.cornerRadius = 3
        let inset: CGFloat = glass ? 10 : 0
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: glass ? 7 : 0),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: glass ? -7 : 0),
        ])
        if glass {
            backgroundColor = Ember.Night.glass
            layer.borderColor = Ember.Night.glassStroke.cgColor
            layer.borderWidth = 1
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

// MARK: - 丝带分区标题

/// 分区标题：标题（21pt / 800）+ 向右渐隐的 12pt 细丝带 + 可选的右侧次要标签。
final class RibbonSectionHeaderView: UIView {
    init(title: String, trailing: String? = nil) {
        super.init(frame: .zero)
        let titleLabel = UILabel()
        titleLabel.attributedText = NSAttributedString(string: title,
                                                       attributes: Ember.Typography.section.attributes(color: Ember.Color.text))
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let strand = RibbonStrandView()
        strand.fadesOut = true
        strand.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [UIView] = [titleLabel, strand]
        if let trailing {
            let trailingLabel = UILabel()
            trailingLabel.text = trailing
            trailingLabel.font = Ember.Typography.meta.font
            trailingLabel.textColor = Ember.Color.secondary
            trailingLabel.setContentHuggingPriority(.required, for: .horizontal)
            views.append(trailingLabel)
        }
        let stack = UIStackView(arrangedSubviews: views)
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            strand.heightAnchor.constraint(equalToConstant: Ember.Spacing.strandHeight),
            strand.widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

// MARK: - 顶部暖光

/// canvas 顶部一处 22% 的径向暖光（DESIGN.md §1）。作为最底层背景层使用。
final class CanvasGlowLayer: CAGradientLayer {
    override init() {
        super.init()
        type = .radial
        apply(userInterfaceStyle: .dark)
        locations = [0, 0.45, 1]
        startPoint = CGPoint(x: 0.5, y: 0)
        endPoint = CGPoint(x: 1.1, y: 1)
    }

    override init(layer: Any) { super.init(layer: layer) }

    /// 深色：橙 22% → 品红 8%（设计稿原值）。浅色：奶油底上同样比例几乎看不出，
    /// 提到橙 30% → 品红 12%，让白天也有一层可见的暖光。
    func apply(userInterfaceStyle: UIUserInterfaceStyle) {
        let light = userInterfaceStyle == .light
        colors = [Ember.Night.orange.withAlphaComponent(light ? 0.30 : 0.22).cgColor,
                  Ember.Night.magenta.withAlphaComponent(light ? 0.12 : 0.08).cgColor,
                  UIColor.clear.cgColor]
        opacity = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
