// App/VideoPlayerViewController.swift
import AVFoundation
import CryptoKit
import UIKit

/// 全屏视频播放：与 Android 的视频预览界面一致。未下载的视频先显示加载进度，
/// 下载完自动播放；底部是播放/暂停、时间、可拖动进度条，下滑关闭。
final class VideoPlayerViewController: UIViewController {
    private let remoteURL: URL
    private let thumbnail: UIImage?

    private let contentView = UIView()
    private let playerView = PlayerView()
    private let thumbnailView = UIImageView()
    private let overlayView = PassthroughView()
    private let centerPlayButton = CircleIconButton(symbol: "play.fill", pointSize: 24)
    private let loadingView = LoadingRingView()
    private let messageLabel = UILabel()
    private let controlsView = ControlsBackgroundView()
    private let playPauseButton = CircleIconButton(symbol: "pause.fill", pointSize: 18)
    private let timeLabel = UILabel()
    private let slider = UISlider()

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var downloadTask: URLSessionDownloadTask?
    private var progressObservation: NSKeyValueObservation?
    /// 拖动进度条期间及 seek 完成前，不用播放位置覆盖进度条
    private var isSeeking = false
    private var playCompleted = false
    private var isClosed = false

    init(remoteURL: URL, thumbnail: UIImage?) {
        self.remoteURL = remoteURL
        self.thumbnail = thumbnail
        super.init(nibName: nil, bundle: nil)
        // 保留底下的聊天界面，下滑关闭时能透出来
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layoutViews()

        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        NotificationCenter.default.addObserver(
            self, selector: #selector(pauseForBackground),
            name: UIApplication.willResignActiveNotification, object: nil)
        load()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            tearDown()
        } else {
            player?.pause()
        }
    }

    deinit { tearDown() }

    private func tearDown() {
        isClosed = true
        progressObservation = nil
        downloadTask?.cancel()
        downloadTask = nil
        releasePlayer()
    }

    private func releasePlayer() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.removeAll()
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        player?.pause()
        player = nil
        playerView.playerLayer.player = nil
    }

    // MARK: - 布局

    private func layoutViews() {
        for sub in [contentView, overlayView] {
            sub.frame = view.bounds
            sub.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(sub)
        }
        playerView.playerLayer.videoGravity = .resizeAspect
        thumbnailView.contentMode = .scaleAspectFit
        thumbnailView.image = thumbnail
        for sub in [playerView, thumbnailView] {
            sub.frame = contentView.bounds
            sub.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(sub)
        }

        messageLabel.textColor = .white
        messageLabel.font = .systemFont(ofSize: 14)
        messageLabel.isHidden = true

        timeLabel.textColor = .white
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)

        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.35)
        slider.setThumbImage(Self.thumbImage, for: .normal)
        slider.accessibilityLabel = "播放进度"

        centerPlayButton.accessibilityLabel = "播放"
        centerPlayButton.isHidden = true
        loadingView.isHidden = true
        controlsView.isHidden = true

        for sub in [controlsView, centerPlayButton, loadingView, messageLabel] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            overlayView.addSubview(sub)
        }
        for sub in [playPauseButton, timeLabel, slider] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            controlsView.addSubview(sub)
        }

        let safe = overlayView.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            centerPlayButton.centerXAnchor.constraint(equalTo: overlayView.centerXAnchor),
            centerPlayButton.centerYAnchor.constraint(equalTo: overlayView.centerYAnchor),
            centerPlayButton.widthAnchor.constraint(equalToConstant: 60),
            centerPlayButton.heightAnchor.constraint(equalToConstant: 60),

            loadingView.centerXAnchor.constraint(equalTo: overlayView.centerXAnchor),
            loadingView.centerYAnchor.constraint(equalTo: overlayView.centerYAnchor),
            loadingView.widthAnchor.constraint(equalToConstant: 64),
            loadingView.heightAnchor.constraint(equalToConstant: 64),

            messageLabel.centerXAnchor.constraint(equalTo: overlayView.centerXAnchor),
            messageLabel.topAnchor.constraint(equalTo: centerPlayButton.bottomAnchor, constant: 12),

            controlsView.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor),
            controlsView.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor),
            controlsView.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor),

            playPauseButton.topAnchor.constraint(equalTo: controlsView.topAnchor, constant: 24),
            playPauseButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            playPauseButton.widthAnchor.constraint(equalToConstant: 40),
            playPauseButton.heightAnchor.constraint(equalToConstant: 40),

            timeLabel.leadingAnchor.constraint(equalTo: playPauseButton.trailingAnchor, constant: 8),
            timeLabel.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),

            slider.topAnchor.constraint(equalTo: playPauseButton.bottomAnchor, constant: 4),
            slider.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 18),
            slider.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -18),
            slider.heightAnchor.constraint(equalToConstant: 32),
            slider.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
        ])

        centerPlayButton.addTarget(self, action: #selector(centerPlayTapped), for: .touchUpInside)
        playPauseButton.addTarget(self, action: #selector(playPauseTapped), for: .touchUpInside)
        slider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    private static let thumbImage: UIImage = {
        let size = CGSize(width: 12, height: 12)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
        }
    }()

    // MARK: - 加载

    /// Caches/Videos/<地址摘要>.<扩展名>，已下载的视频再次打开直接播放
    private var cacheURL: URL {
        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        let ext = remoteURL.pathExtension.isEmpty ? "mp4" : remoteURL.pathExtension
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Videos/\(name).\(ext)")
    }

    private func load() {
        messageLabel.isHidden = true
        centerPlayButton.isHidden = true
        let localURL = cacheURL
        if FileManager.default.fileExists(atPath: localURL.path) {
            play(localURL)
            return
        }

        loadingView.progress = 0
        loadingView.isHidden = false
        let task = URLSession.shared.downloadTask(with: remoteURL) { [weak self] tempURL, response, error in
            // 临时文件在本回调返回后即被系统删除，必须同步移动；完整下载后才会落到缓存路径
            var succeeded = false
            let statusOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
            if error == nil, statusOK, let tempURL {
                let fm = FileManager.default
                try? fm.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: localURL)
                succeeded = (try? fm.moveItem(at: tempURL, to: localURL)) != nil
            }
            DispatchQueue.main.async {
                guard let self, !self.isClosed else { return }
                self.progressObservation = nil
                self.downloadTask = nil
                self.loadingView.isHidden = true
                if succeeded {
                    self.play(localURL)
                } else {
                    self.showFailure("视频加载失败，点击重试")
                }
            }
        }
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            DispatchQueue.main.async { self?.loadingView.progress = fraction }
        }
        downloadTask = task
        task.resume()
    }

    private func showFailure(_ text: String) {
        messageLabel.text = text
        messageLabel.isHidden = false
        centerPlayButton.isHidden = false
        controlsView.isHidden = true
        thumbnailView.isHidden = false
    }

    // MARK: - 播放

    private func play(_ url: URL) {
        // 静音开关打开时也要有声音，与语音播放一致
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)

        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        playCompleted = false
        isSeeking = false
        slider.value = 0
        playerView.playerLayer.player = player

        observations = [
            item.observe(\.status) { [weak self] item, _ in
                DispatchQueue.main.async { self?.itemStatusChanged(item) }
            },
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                DispatchQueue.main.async { self?.updatePlayState() }
            },
            // 首帧就绪再撤封面，避免闪黑
            playerView.playerLayer.observe(\.isReadyForDisplay) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                DispatchQueue.main.async {
                    if ready, self?.player != nil { self?.thumbnailView.isHidden = true }
                }
            },
        ]
        NotificationCenter.default.addObserver(
            self, selector: #selector(playedToEnd), name: .AVPlayerItemDidPlayToEndTime, object: item)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10), queue: .main
        ) { [weak self] time in
            guard let self, !self.isSeeking, !self.playCompleted else { return }
            self.showProgress(time.seconds)
        }
        // 下载完成时已不在前台，不自动出声，回来后点击播放
        if UIApplication.shared.applicationState == .active {
            player.play()
        }
    }

    private func itemStatusChanged(_ item: AVPlayerItem) {
        guard item === player?.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            let duration = item.duration.seconds
            slider.maximumValue = duration.isFinite && duration > 0 ? Float(duration) : 0
            showProgress(item.currentTime().seconds)
            controlsView.isHidden = false
            updatePlayState()
        case .failed:
            releasePlayer()
            // 删掉放不了的缓存，重试时重新下载
            try? FileManager.default.removeItem(at: cacheURL)
            showFailure("视频播放失败，点击重试")
        default:
            break
        }
    }

    private func updatePlayState() {
        guard let player else { return }
        let playing = player.timeControlStatus != .paused
        playPauseButton.setSymbol(playing ? "pause.fill" : "play.fill")
        playPauseButton.accessibilityLabel = playing ? "暂停" : "播放"
        centerPlayButton.isHidden = playing || player.currentItem?.status != .readyToPlay
    }

    private func resume() {
        guard let player else { return }
        if playCompleted {
            playCompleted = false
            showProgress(0)
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
    }

    private func showProgress(_ seconds: Double) {
        let position = seconds.isFinite ? max(0, seconds) : 0
        slider.value = Float(position)
        showTime(position)
    }

    private func showTime(_ position: Double) {
        // 总时长四舍五入，与聊天气泡上的时长一致
        let duration = Double(slider.maximumValue)
        let total = Int(duration.rounded())
        let current = position >= duration ? total : min(Int(position), total)
        timeLabel.text = "\(Self.format(current)) / \(Self.format(total))"
    }

    private static func format(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @objc private func playedToEnd() {
        playCompleted = true
        if !isSeeking { showProgress(Double(slider.maximumValue)) }
        controlsView.isHidden = false
        updatePlayState()
    }

    @objc private func pauseForBackground() { player?.pause() }

    // MARK: - 操作

    /// 旁白用户用「Z」字手势关闭（下滑手势在旁白下不可用）
    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }

    @objc private func centerPlayTapped() {
        if player == nil { load() } else { resume() }
    }

    @objc private func playPauseTapped() {
        guard let player else { return }
        if player.timeControlStatus == .paused { resume() } else { player.pause() }
    }

    @objc private func toggleControls() {
        guard player?.currentItem?.status == .readyToPlay else { return }
        controlsView.isHidden.toggle()
    }

    @objc private func sliderTouchDown() { isSeeking = true }

    @objc private func sliderChanged() { showTime(Double(slider.value)) }

    @objc private func sliderTouchUp() {
        guard let player else { isSeeking = false; return }
        playCompleted = false
        let target = CMTime(seconds: Double(slider.value), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.slider.isTracking else { return }
                self.isSeeking = false
            }
        }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: view)
        let progress = max(0, translation.y) / max(1, view.bounds.height)
        switch pan.state {
        case .changed:
            let scale = max(0.5, 1 - progress * 0.5)
            contentView.transform = CGAffineTransform(translationX: translation.x, y: max(0, translation.y))
                .scaledBy(x: scale, y: scale)
            view.backgroundColor = UIColor.black.withAlphaComponent(max(0, 1 - progress * 1.5))
            overlayView.alpha = max(0, 1 - progress * 3)
        case .ended, .cancelled:
            if pan.state == .ended, translation.y > 100 || pan.velocity(in: view).y > 800 {
                player?.pause()
                UIView.animate(withDuration: 0.2, animations: {
                    self.contentView.transform = CGAffineTransform(
                        translationX: translation.x, y: self.view.bounds.height
                    ).scaledBy(x: 0.5, y: 0.5)
                    self.view.backgroundColor = .clear
                    self.overlayView.alpha = 0
                }, completion: { _ in
                    self.dismiss(animated: false)
                })
            } else {
                UIView.animate(withDuration: 0.25) {
                    self.contentView.transform = .identity
                    self.view.backgroundColor = .black
                    self.overlayView.alpha = 1
                }
            }
        default:
            break
        }
    }
}

extension VideoPlayerViewController: UIGestureRecognizerDelegate {
    /// 按钮和进度条上的触摸不参与点击隐藏控制条、下滑关闭
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: view)
        return velocity.y > abs(velocity.x)
    }
}

// MARK: - 子视图

private final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private final class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// 底部控制条的渐变背景
private final class ControlsBackgroundView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        (layer as! CAGradientLayer).colors = [
            UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.7).cgColor,
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// 深色半透明圆底 + 白色图标
private final class CircleIconButton: UIButton {
    private let pointSize: CGFloat

    init(symbol: String, pointSize: CGFloat) {
        self.pointSize = pointSize
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 0.13, alpha: 0.6)
        tintColor = .white
        setSymbol(symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setSymbol(_ name: String) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// 圆环 + 百分比的加载进度
private final class LoadingRingView: UIView {
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let label = UILabel()

    var progress: Double = 0 {
        didSet {
            let value = min(max(progress, 0), 1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.strokeEnd = CGFloat(value)
            CATransaction.commit()
            label.text = "\(Int(value * 100))%"
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.13, alpha: 0.6)
        isUserInteractionEnabled = false
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 3
            layer.addSublayer(shape)
        }
        track.strokeColor = UIColor.white.withAlphaComponent(0.3).cgColor
        ring.strokeColor = UIColor.white.cgColor
        ring.strokeEnd = 0
        label.textColor = .white
        label.textAlignment = .center
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        label.frame = bounds
        let path = UIBezierPath(
            arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 4,
            startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        track.path = path
        ring.path = path
    }
}
