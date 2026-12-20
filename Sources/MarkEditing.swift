import AppKit

struct MarkHandle {
    let point: CGPoint
    let position: NSCursor.FrameResizePosition?

    @MainActor var cursor: NSCursor {
        guard let position else { return .crosshair }
        return .frameResize(position: position, directions: .all)
    }
}

extension Mark {
    private var contentBounds: CGRect {
        switch tool {
        case .text:
            return CGRect(origin: points[0], size: (text as NSString).size(withAttributes: [.font: font]))
        case .pen, .arrow: return strokePath.bounds
        default: return rect
        }
    }

    func hit(_ p: CGPoint, tolerance: CGFloat, includeInterior: Bool) -> Bool {
        switch tool {
        case .text, .mosaic:
            return contentBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .select: return false
        default:
            let path = strokePath.cgPath
            let reach = width / 2 + tolerance
            guard path.boundingBox.insetBy(dx: -reach, dy: -reach).contains(p) else { return false }
            if includeInterior && (tool == .box || tool == .oval) && path.contains(p) { return true }
            return path.copy(strokingWithWidth: reach * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
                .contains(p)
        }
    }

    func handles(unit: CGFloat) -> [MarkHandle] {
        switch tool {
        case .arrow:
            if hypot(rect.width, rect.height) <= 14 * unit { return [] }
            return points.map { MarkHandle(point: $0, position: nil) }
        case .box, .oval, .mosaic:
            let r = rect
            func handle(_ x: CGFloat, _ y: CGFloat, _ position: NSCursor.FrameResizePosition) -> MarkHandle {
                MarkHandle(point: CGPoint(x: x, y: y), position: position)
            }
            // 小标注保留可直接抓取的边线，避免控制点挤在一起。
            if min(r.width, r.height) <= 12 * unit {
                return max(r.width, r.height) > 16 * unit ? [handle(r.maxX, r.maxY, .bottomRight)] : []
            }
            var result = [
                handle(r.minX, r.minY, .topLeft), handle(r.maxX, r.minY, .topRight),
                handle(r.minX, r.maxY, .bottomLeft), handle(r.maxX, r.maxY, .bottomRight),
            ]
            if r.width > 36 * unit {
                result += [handle(r.midX, r.minY, .top), handle(r.midX, r.maxY, .bottom)]
            }
            if r.height > 36 * unit {
                result += [handle(r.minX, r.midY, .left), handle(r.maxX, r.midY, .right)]
            }
            return result
        default: return []
        }
    }

    // 每帧都相对按下时的原图形计算，不累加偏移，越界后移回也不会跳动。
    func dragged(by delta: CGPoint, handle: MarkHandle?, within size: CGSize) -> Mark {
        guard delta != .zero else { return self }
        var copy = self
        if let handle {
            let start = handle.point
            let end = CGPoint(x: start.x + delta.x, y: start.y + delta.y)
                .limited(to: CGRect(origin: .zero, size: size))
            if tool == .arrow {
                let i = start == points[0] ? 0 : 1
                if end != points[1 - i] { copy.points[i] = end }
            } else {
                // 按原始端点顺序改动对应的边，支持从右下向左上画出的矩形。
                let r = rect
                for i in points.indices {
                    if points[i].x == start.x {
                        copy.points[i].x = start.x == r.minX ? min(end.x, r.maxX - 1) : max(end.x, r.minX + 1)
                    }
                    if points[i].y == start.y {
                        copy.points[i].y = start.y == r.minY ? min(end.y, r.maxY - 1) : max(end.y, r.minY + 1)
                    }
                }
            }
        } else {
            let pad = tool == .mosaic || tool == .text ? 0 : width / 2
            let r = contentBounds.insetBy(dx: -pad, dy: -pad)
            let dx = min(max(delta.x, min(0, -r.minX)), max(0, size.width - r.maxX))
            let dy = min(max(delta.y, min(0, -r.minY)), max(0, size.height - r.maxY))
            copy.points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
        return copy
    }

    // 只由交互画布调用，导出、贴图和文字识别不绘制这些控件。
    @MainActor func drawSelection(unit: CGFloat) {
        let blue = NSColor(srgbRed: 0.06, green: 0.46, blue: 0.92, alpha: 1)
        let controls = handles(unit: unit)
        if tool == .oval || tool == .mosaic || controls.count < 2 {
            let inset: CGFloat = controls.isEmpty ? -(width / 2 + 3 * unit) : 0
            let outline = NSBezierPath(rect: contentBounds.insetBy(dx: inset, dy: inset))
            outline.lineWidth = unit
            NSColor.white.withAlphaComponent(0.85).setStroke()
            outline.stroke()
            outline.setLineDash([4 * unit, 3 * unit], count: 2, phase: 0)
            blue.setStroke()
            outline.stroke()
        }
        for handle in controls {
            let dot = NSBezierPath(
                ovalIn: CGRect(origin: handle.point, size: .zero)
                    .insetBy(dx: -3.5 * unit, dy: -3.5 * unit))
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 1.25 * unit
            blue.setStroke()
            dot.stroke()
        }
    }
}
