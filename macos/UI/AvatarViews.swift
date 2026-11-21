import AppKit

/// The 账号 avatar. With a cached profile photo it shows the photo in a circle; without one, the account's first
/// character on a colour fixed by the name (葵心 ramp). An optional platform badge sits at the lower right.
final class BrandAvatarView: NSView {
    static let palette: [UInt32] = [0xF5A524, 0xF97316, 0xEF5B5B, 0xE0457B, 0xA855F7, 0x6366F1]
    let name: String
    private let diameter: CGFloat
    private let platform: String?
    var imageURL: URL? { didSet { if imageURL != oldValue { image = imageURL.flatMap(Self.cachedImage); needsDisplay = true } } }
    private var image: NSImage?

    init(name: String, diameter: CGFloat, imageURL: URL? = nil, platform: String? = nil) {
        self.name = name
        self.diameter = diameter
        self.platform = platform
        self.imageURL = imageURL
        self.image = imageURL.flatMap(Self.cachedImage)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: diameter).isActive = true
        heightAnchor.constraint(equalToConstant: diameter).isActive = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var showsPhotoForTest: Bool { image != nil }

    private static let cache = NSCache<NSString, NSImage>()

    /// Keyed by path + modification date so a refreshed avatar replaces the old one without a relaunch.
    static func cachedImage(_ url: URL) -> NSImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let modified else { return nil }
        let key = "\(url.path)|\(modified.timeIntervalSince1970)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Stable across launches (Swift's `hashValue` is seeded per process, so it can't be used here).
    static func colour(for name: String) -> NSColor {
        let sum = name.unicodeScalars.reduce(UInt32(0)) { ($0 &* 31) &+ $1.value }
        let hex = palette[Int(sum % UInt32(palette.count))]
        return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds)
        if let image {
            NSGraphicsContext.saveGraphicsState()
            circle.addClip()
            // Aspect-fill: crop the longer side so a non-square photo never squashes.
            let size = image.size
            let scale = max(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
            let drawn = NSSize(width: size.width * scale, height: size.height * scale)
            image.draw(in: NSRect(x: bounds.midX - drawn.width / 2, y: bounds.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(0.08).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
            ring.lineWidth = 0.5
            ring.stroke()
        } else {
            let colour = Self.colour(for: name)
            NSGradient(starting: colour.blended(withFraction: 0.18, of: .white) ?? colour, ending: colour)?.draw(in: circle, angle: -90)
            let initial = String(name.trimmingCharacters(in: .whitespaces).prefix(1))
            let text = NSAttributedString(string: initial, attributes: [
                .font: NSFont.systemFont(ofSize: diameter * 0.44, weight: .semibold), .foregroundColor: NSColor.white,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }
        if let platform {
            // The platform's own tile, cut out of the photo by a thin ring of the page colour.
            let badge = max(11, (diameter * 0.46).rounded())
            let rect = NSRect(x: bounds.maxX - badge + 2, y: bounds.minY - 1, width: badge, height: badge)
            NSColor.windowBackgroundColor.setFill()
            let ring = rect.insetBy(dx: -1.5, dy: -1.5)
            NSBezierPath(roundedRect: ring, xRadius: ring.width * 0.3, yRadius: ring.width * 0.3).fill()
            PlatformLogo.image(for: platform, size: badge).draw(in: rect)
        }
    }

    override var isFlipped: Bool { false }
}

extension BrandAvatarView {
    /// One platform account: its own photo, else the 账号 initial, with the platform badge.
    @MainActor
    static func forAccount(_ account: AccountRecord, store: WorkspaceStore, diameter: CGFloat, badge: Bool = true) -> BrandAvatarView {
        let view = BrandAvatarView(name: account.brand.isEmpty ? account.displayName : account.brand, diameter: diameter,
                                   imageURL: store.avatarFileURL(accountID: account.id), platform: badge ? account.platform : nil)
        view.toolTip = "\(PanelUI.displayPlatformName(account.platform)) · \(account.displayName)"
        return view
    }

    /// A whole 账号: the photo of its first platform that has one.
    @MainActor
    static func forBrand(_ brand: String, store: WorkspaceStore, diameter: CGFloat) -> BrandAvatarView {
        BrandAvatarView(name: brand, diameter: diameter, imageURL: store.brandAvatarFileURL(brand: brand))
    }
}
