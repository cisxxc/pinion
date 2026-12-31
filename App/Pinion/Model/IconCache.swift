import UIKit

/// Icons of apps in the library, so that they aren't read again each time a list draws them.
@MainActor
enum IconCache {
    private static let images = NSCache<NSString, UIImage>()
    /// As big as they're ever shown.
    private static let side = 240.0

    /// - Parameter version: Something that's different once the file is.
    static func image(at url: URL, version: Date) -> UIImage? {
        let key = "\(url.path)|\(version.timeIntervalSince1970)" as NSString
        if let known = images.object(forKey: key) { return known }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let isBig = max(image.size.width, image.size.height) * image.scale > side
        let shown = isBig ? image.preparingThumbnail(of: CGSize(width: side, height: side)) ?? image : image
        images.setObject(shown, forKey: key)
        return shown
    }
}
