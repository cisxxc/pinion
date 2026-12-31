import PinionSigner
import UIKit

extension UIImage {
    /// The icon with a number in its corner, to tell copies of an app apart.
    func badged(_ number: Int) -> Data? {
        let side = 512.0
        guard let icon = UIImage(data: self.icon(Int(side))) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque, format.preferredRange) = (1, true, .standard)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            icon.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            // Far enough in to stay clear of the rounded corner.
            let circle = CGRect(x: side * 0.54, y: side * 0.54, width: side * 0.36, height: side * 0.36)
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: circle.insetBy(dx: -side * 0.02, dy: -side * 0.02))
            UIColor(red: 0.57, green: 0.41, blue: 0.8, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: circle)
            let text = NSAttributedString(string: "\(number)", attributes: [.font: UIFont.systemFont(ofSize: side * 0.24, weight: .bold), .foregroundColor: UIColor.white])
            let size = text.size()
            text.draw(at: CGPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2))
        }
    }

    /// The middle of the picture as a square, without see-through parts, which iOS would show as black.
    func icon(_ pixels: Int) -> Data {
        let side = CGFloat(pixels)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let scale = max(side / max(size.width, 1), side / max(size.height, 1))
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
}
