import ImageIO
import SwiftUI
import UIKit

/// Pictures that come with the app (first pages, floor plans), decoded off the
/// main thread and kept while there is memory for them.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()
    private let cache = NSCache<NSString, UIImage>()

    private init() { cache.countLimit = 800 }

    /// (a picture is kept under its address and the size it was asked for at,
    /// so that a small copy is never handed to someone who asked for a large one)
    private static func key(_ url: URL, _ size: String) -> NSString { "\(url.path)#\(size)" as NSString }

    /// The picture at whatever size it was last decoded, if it has been: for
    /// showing something at once, before the right size is known.
    func cached(_ url: URL) -> UIImage? { cache.object(forKey: Self.key(url, "any")) }

    /// The picture, decoded now if need be. `maxPixels`: scale it down so that
    /// its longer side is at most this (nil: full size).
    func image(_ url: URL, maxPixels: Int? = nil) async -> UIImage? {
        let key = Self.key(url, String(maxPixels ?? 0))
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { Self.decode(url, maxPixels: maxPixels) }.value
        if let image {
            cache.setObject(image, forKey: key)
            cache.setObject(image, forKey: Self.key(url, "any"))
        }
        return image
    }

    private static func decode(_ url: URL, maxPixels: Int?) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let cg: CGImage?
        if let maxPixels {
            cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ] as CFDictionary)
        } else {
            cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        return cg.map { UIImage(cgImage: $0) }
    }
}

/// A paper's first page, by the name in `Item.thumb`: the top of the page,
/// filling whatever frame it is given (17:22 on a card). Grey until it is there.
///
///     Thumbnail(name: item.thumb).aspectRatio(17.0 / 22.0, contentMode: .fit).frame(width: 84)
struct Thumbnail: View {
    let name: String
    @Environment(Program.self) private var program
    @State private var image: UIImage?

    var body: some View {
        Theme.chip
            .overlay(alignment: .top) {
                if let image = image ?? cached {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: name) {
                guard let url = program.thumbURL(name) else { return }
                image = await ImageStore.shared.image(url)
            }
            .accessibilityHidden(true)
    }

    private var cached: UIImage? { program.thumbURL(name).flatMap { ImageStore.shared.cached($0) } }
}

/// The symbol of an award: a gold trophy (best paper) or a silver rosette (honorable mention).
struct AwardIcon: View {
    let award: Award
    var size: CGFloat = 14

    var body: some View {
        Image(systemName: award == .best ? "trophy.fill" : "rosette")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(award == .best ? Theme.gold : Theme.silver)
            .accessibilityLabel(award.label)
    }
}

/// The award's symbol on a small white disc: on the corner of a first-page picture.
struct AwardBadge: View {
    let award: Award
    var diameter: CGFloat = 26

    var body: some View {
        AwardIcon(award: award, size: diameter * 0.5)
            .frame(width: diameter, height: diameter)
            .background(.white, in: Circle())
            .shadow(color: .black.opacity(0.28), radius: 1.5, x: 0, y: 1)
    }
}
