import CoreGraphics

/// Places the Mac screen inside the iPhone view and keeps the pointer visible.
public struct Viewport: Equatable {
    public static let maxZoom: CGFloat = 6

    /// Mac display size in points.
    public var contentSize: CGSize { didSet { clamp() } }
    /// Area that the whole Mac screen fits into at zoom 1.
    public var fitArea: CGRect { didSet { clamp() } }
    /// Area not covered by the keyboard or toolbar.
    public var visibleArea: CGRect { didSet { clamp() } }

    public private(set) var zoom: CGFloat = 1
    public private(set) var origin: CGPoint = .zero

    public init(contentSize: CGSize, fitArea: CGRect, visibleArea: CGRect) {
        self.contentSize = contentSize
        self.fitArea = fitArea
        self.visibleArea = visibleArea
        clamp()
    }

    /// iPhone points per Mac point.
    public var scale: CGFloat {
        guard contentSize.width > 0, contentSize.height > 0 else { return 1 }
        let fit = min(fitArea.width / contentSize.width, fitArea.height / contentSize.height)
        return max(fit, 0.01) * zoom
    }

    public var contentFrame: CGRect {
        CGRect(origin: origin, size: CGSize(width: contentSize.width * scale, height: contentSize.height * scale))
    }

    /// Changes the zoom while the pointer stays at the same place on the iPhone.
    public mutating func setZoom(_ newZoom: CGFloat, pointer: CGPoint) {
        setZoom(newZoom, anchor: position(of: pointer))
        follow(pointer: pointer)
    }

    /// Changes the zoom while the content under `anchor`, a point in the iPhone view, stays in place.
    public mutating func setZoom(_ newZoom: CGFloat, anchor: CGPoint) {
        let content = contentPoint(at: anchor)
        zoom = min(max(newZoom, 1), Self.maxZoom)
        let moved = position(of: content)
        pan(by: CGPoint(x: anchor.x - moved.x, y: anchor.y - moved.y))
    }

    public mutating func pan(by distance: CGPoint) {
        origin.x += distance.x
        origin.y += distance.y
        clamp()
    }

    /// Scrolls just enough to keep the pointer away from the edges of the visible area.
    public mutating func follow(pointer: CGPoint) {
        let safe = visibleArea.insetBy(dx: visibleArea.width * 0.15, dy: visibleArea.height * 0.15)
        let position = position(of: pointer)
        origin.x += min(max(position.x, safe.minX), safe.maxX) - position.x
        origin.y += min(max(position.y, safe.minY), safe.maxY) - position.y
        clamp()
    }

    /// Converts a normalized pointer position to iPhone view coordinates.
    public func position(of pointer: CGPoint) -> CGPoint {
        let frame = contentFrame
        return CGPoint(x: frame.minX + pointer.x * frame.width, y: frame.minY + pointer.y * frame.height)
    }

    /// Converts a point in the iPhone view to a normalized position. The result can lie outside 0...1.
    public func contentPoint(at point: CGPoint) -> CGPoint {
        let frame = contentFrame
        guard frame.width > 0, frame.height > 0 else { return .zero }
        return CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    private mutating func clamp() {
        let size = contentFrame.size
        origin.x = Self.clamp(origin.x, extent: size.width, from: visibleArea.minX, to: visibleArea.maxX)
        origin.y = Self.clamp(origin.y, extent: size.height, from: visibleArea.minY, to: visibleArea.maxY)
    }

    private static func clamp(_ value: CGFloat, extent: CGFloat, from low: CGFloat, to high: CGFloat) -> CGFloat {
        if extent <= high - low { return low + (high - low - extent) / 2 }
        return min(max(value, high - extent), low)
    }
}
