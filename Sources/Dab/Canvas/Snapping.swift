import CoreGraphics

struct SnapResult {
    var rect: CGRect
    /// Vertical guide X coordinates in top-left image space.
    var verticalGuides: [CGFloat]
    /// Horizontal guide Y coordinates in top-left image space.
    var horizontalGuides: [CGFloat]
}

/// Magnetic snapping to canvas edges, corners, and centerlines (Paint.NET / design-tool feel).
enum SnapEngine {
    /// Snaps a moving rect (preserving width & height) against canvas edges and centerlines.
    static func snapMove(
        rect: CGRect,
        canvasSize: CGSize,
        zoom: CGFloat,
        screenThreshold: CGFloat = 8.0
    ) -> SnapResult {
        let thresh = screenThreshold / max(0.05, zoom)
        var snapped = rect
        var vGuides: [CGFloat] = []
        var hGuides: [CGFloat] = []

        let xTargets: [CGFloat] = [0, canvasSize.width * 0.5, canvasSize.width]
        let yTargets: [CGFloat] = [0, canvasSize.height * 0.5, canvasSize.height]

        // Find best horizontal (X) snap across minX, midX, maxX
        var bestDX: CGFloat?
        var bestXDist = thresh
        var matchedX: CGFloat?
        for anchor in [rect.minX, rect.midX, rect.maxX] {
            for target in xTargets {
                let d = abs(target - anchor)
                if d <= bestXDist {
                    bestXDist = d
                    bestDX = target - anchor
                    matchedX = target
                }
            }
        }
        if let dx = bestDX, let mx = matchedX {
            snapped.origin.x += dx
            vGuides.append(mx)
            // Also show opposite/center guides if they happen to align now
            for t in xTargets where t != mx {
                if abs(snapped.minX - t) < 0.5 || abs(snapped.midX - t) < 0.5 || abs(snapped.maxX - t) < 0.5 {
                    vGuides.append(t)
                }
            }
        }

        // Find best vertical (Y) snap across minY, midY, maxY
        var bestDY: CGFloat?
        var bestYDist = thresh
        var matchedY: CGFloat?
        for anchor in [rect.minY, rect.midY, rect.maxY] {
            for target in yTargets {
                let d = abs(target - anchor)
                if d <= bestYDist {
                    bestYDist = d
                    bestDY = target - anchor
                    matchedY = target
                }
            }
        }
        if let dy = bestDY, let my = matchedY {
            snapped.origin.y += dy
            hGuides.append(my)
            for t in yTargets where t != my {
                if abs(snapped.minY - t) < 0.5 || abs(snapped.midY - t) < 0.5 || abs(snapped.maxY - t) < 0.5 {
                    hGuides.append(t)
                }
            }
        }

        return SnapResult(rect: snapped, verticalGuides: vGuides, horizontalGuides: hGuides)
    }

    /// Snaps a single dragged edge/corner point to canvas edges & centerlines during resize.
    static func snapPoint(
        _ point: CGPoint,
        canvasSize: CGSize,
        zoom: CGFloat,
        screenThreshold: CGFloat = 8.0
    ) -> (point: CGPoint, vGuide: CGFloat?, hGuide: CGFloat?) {
        let thresh = screenThreshold / max(0.05, zoom)
        var out = point
        var vg: CGFloat?
        var hg: CGFloat?

        for t in [0, canvasSize.width * 0.5, canvasSize.width] {
            if abs(point.x - t) <= thresh {
                out.x = t
                vg = t
                break
            }
        }
        for t in [0, canvasSize.height * 0.5, canvasSize.height] {
            if abs(point.y - t) <= thresh {
                out.y = t
                hg = t
                break
            }
        }
        return (out, vg, hg)
    }
}
