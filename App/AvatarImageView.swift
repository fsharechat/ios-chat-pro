// App/AvatarImageView.swift
import UIKit
import IMKit

/// Circular avatar view: shows a single-initial placeholder immediately,
/// then swaps in the real image once `AvatarLoader` resolves it.
/// Cell-reuse-safe: `setAvatar` generates a fresh token per call, and the
/// async load's completion checks the token is still current before
/// applying anything — a `UITableViewCell` can be reused for a different
/// row while a previous row's load is still in flight.
final class AvatarImageView: UIImageView {
    private let loader: AvatarLoading
    private var currentToken: UUID?
    private var currentURLString: String?
    private let initialsLabel = UILabel()

    init(loader: AvatarLoading) {
        self.loader = loader
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        backgroundColor = Theme.backgroundTertiary

        initialsLabel.textAlignment = .center
        initialsLabel.textColor = Theme.textPrimary
        initialsLabel.font = .rounded(ofSize: 17, weight: .heavy)
        initialsLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(initialsLabel)
        NSLayoutConstraint.activate([
            initialsLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            initialsLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 没有头像时的扁平色块（DESIGN.md：flat geometric cover art）：按昵称稳定地
    /// 取光谱中的一色；金 / 橙底上用暖黑字，其余用奶油白字。
    private func applyPlaceholderColor(for displayName: String) {
        let hash = displayName.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let index = Int(hash % UInt32(Ember.spectrum.count))
        backgroundColor = Ember.spectrum[index]
        initialsLabel.textColor = index >= 3 ? Ember.Night.canvas : Ember.Night.text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        initialsLabel.font = .rounded(ofSize: max(12, bounds.width * 0.38), weight: .heavy)
    }

    func setAvatar(urlString: String?, displayName: String) {
        initialsLabel.text = String(displayName.prefix(1)).uppercased()
        applyPlaceholderColor(for: displayName)

        // Reconfiguring with the same URL while the real image is already on
        // screen (e.g. a multi-select cell redrawn just to toggle its
        // checkmark) must not reset to the initials placeholder — that reset
        // is what flashes initials ↔ avatar.
        if urlString != nil, urlString == currentURLString, image != nil { return }

        let token = UUID()
        currentToken = token
        currentURLString = urlString

        // Cache hit must apply synchronously, in the same frame as this
        // configure. History-prepend reshuffles which cell serves which row,
        // so the same-URL guard above can't help; going through the async
        // path below would render ≥1 frame of initials before the Task
        // resumes — the whole-screen avatar flash after pull-to-load.
        // 用降采样后的已解码位图（DecodedImageCache），避免首帧在主线程按原图解码。
        if let urlString,
           let uiImage = DecodedImageCache.image(forKey: Self.decodedKey(urlString))
               ?? loader.cachedAvatarData(from: urlString).flatMap({
                   DecodedImageCache.image(from: $0, key: Self.decodedKey(urlString), maxPixelSize: DecodedImageCache.avatarMaxPixelSize)
               }) {
            image = uiImage
            initialsLabel.isHidden = true
            return
        }

        image = nil
        initialsLabel.isHidden = false

        guard let urlString else { return }
        Task {
            guard let data = await loader.loadAvatarData(from: urlString) else { return }
            // 解码放到后台，回主线程只赋值。
            let key = Self.decodedKey(urlString)
            let uiImage = await Task.detached(priority: .userInitiated) {
                DecodedImageCache.image(from: data, key: key, maxPixelSize: DecodedImageCache.avatarMaxPixelSize)
            }.value
            guard self.currentToken == token, let uiImage else { return }
            self.image = uiImage
            self.initialsLabel.isHidden = true
        }
    }

    private static func decodedKey(_ urlString: String) -> String { "avatar|\(urlString)" }
}
