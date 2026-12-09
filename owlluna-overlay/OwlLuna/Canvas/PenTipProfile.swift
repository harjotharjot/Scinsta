import PencilKit
enum PenTipProfile {
    static func apply(to stroke: PKStroke, preset: ToolPreset) -> PKStroke? {
        guard stroke.mask == nil, [.pen, .monoline, .fountainPen].contains(stroke.ink.inkType) else { return nil }
        let sharp = min(1, max(0, preset.tipSharpness ?? 0)), flat = min(1, max(0, preset.tipFlatness ?? 0))
        guard sharp > 0 || flat > 0 else { return nil }
        let points = Array(stroke.path)
        guard points.count > 2 else { return nil }
        var distances = [CGFloat](repeating: 0, count: points.count)
        for i in 1..<points.count {
            let a = points[i - 1].location, b = points[i].location
            distances[i] = distances[i - 1] + hypot(b.x - a.x, b.y - a.y)
        }
        let length = distances.last ?? 0
        guard length > 0.1 else { return nil }
        let reach = min(length / 3, max(CGFloat(preset.width) * 2, 2))
        let updated = points.enumerated().map { i, point -> PKStrokePoint in
            let t = min(1, min(distances[i], length - distances[i]) / reach)
            let taper = 1 - CGFloat(sharp) * 0.78 * (1 - t * t * (3 - 2 * t))
            let size = CGSize(width: max(0.2, point.size.width * taper), height: max(0.2, point.size.height * taper * (1 - CGFloat(flat) * 0.65)))
            return PKStrokePoint(location: point.location, timeOffset: point.timeOffset, size: size, opacity: point.opacity, force: point.force, azimuth: point.azimuth, altitude: point.altitude)
        }
        var changed = stroke
        changed.path = PKStrokePath(controlPoints: updated, creationDate: stroke.path.creationDate)
        return changed
    }
}
