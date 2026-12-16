// App/DecodedImageCache.swift
import UIKit
import ImageIO

/// 已解码位图的内存缓存 + ImageIO 降采样解码。
///
/// `UIImage(data:)` 是惰性解码：真正解 JPEG/PNG 发生在主线程提交首帧时，
/// 而且按原图尺寸解（一张 1080px 的头像只为画 40pt 的圆）。打开会话页时
/// 十几个头像、图片气泡一起在首帧解码，会把推入动画的起点往后拖 200ms 左右。
/// 这里按显示尺寸降采样并立即解码（`kCGImageSourceShouldCacheImmediately`），
/// 结果按 key 缓存，同一张图之后再出现直接复用位图，不再解码。
///
/// `NSCache` 本身线程安全，`decode` 无共享状态，可以在后台线程调用。
enum DecodedImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// 头像统一解到这个像素上限：覆盖 64pt@3x，列表与聊天页的头像都够用。
    static let avatarMaxPixelSize: CGFloat = 192

    /// 只想强制解码、不缩小时用的上限（缩略图本身就小，保持原始像素尺寸）。
    static let originalSize: CGFloat = 4096

    static func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    /// 命中缓存直接返回；否则降采样解码并写入缓存。
    static func image(from data: Data, key: String, maxPixelSize: CGFloat) -> UIImage? {
        if let cached = image(forKey: key) { return cached }
        guard let image = decode(data, maxPixelSize: maxPixelSize) else { return nil }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
        return image
    }

    /// 消息里内联的缩略图没有 URL，用内容哈希 + 长度作 key。
    /// 哈希覆盖全部字节（NSData.hash 只看前 80 字节，同尺寸 JPEG 头部相同会撞）。
    static func thumbnail(from data: Data) -> UIImage? {
        var hasher = Hasher()
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        return image(from: data, key: "thumb|\(data.count)|\(hasher.finalize())", maxPixelSize: originalSize)
    }

    /// 降采样到 `maxPixelSize`（长边像素），并立刻解码成位图。
    /// 原图比上限小时保持原尺寸。返回的 `UIImage` scale 为 1，`size` 即像素尺寸，
    /// 与 `UIImage(data:)` 一致，按 `size` 计算气泡尺寸的地方不受影响。
    static func decode(_ data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
