import AppKit
import UniformTypeIdentifiers

extension CGRect {
    init(between a: CGPoint, and b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    func outline(radius: CGFloat) -> NSBezierPath {
        let r = min(radius, min(width, height) / 2)
        if r <= 0 { return NSBezierPath(rect: self) }
        return NSBezierPath(roundedRect: self, xRadius: r, yRadius: r)
    }
}
extension CGPoint {
    func relative(to origin: CGPoint) -> CGPoint { CGPoint(x: x - origin.x, y: y - origin.y) }
    func limited(to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(x, r.minX), r.maxX), y: min(max(y, r.minY), r.maxY))
    }
}

struct Shot {
    let image: CGImage
    let scale: CGFloat
    var size: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
    var picture: NSImage { NSImage(cgImage: image, size: size) }
    var dimensions: String { "\(image.width) × \(image.height)" }

    // 所有画布均从左上角起算。只在裁剪和输出时换算一次 Retina 像素。
    func pixels(_ r: CGRect) -> CGRect {
        r.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    func crop(_ rect: CGRect) -> Shot? {
        let box = pixels(rect)
        guard !box.isEmpty, let part = image.cropping(to: box) else { return nil }
        return Shot(image: part, scale: scale)
    }
    func png() throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
    func copy(to board: NSPasteboard = .general) {
        board.clearContents()
        board.writeObjects([picture])
        if let data = try? png() { board.setData(data, forType: .png) }
    }
    @MainActor func save() -> Bool {
        let panel = NSSavePanel()
        let date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "截图 " + date.string(from: Date()) + ".png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.level = .screenSaver
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try png().write(to: url, options: .atomic)
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }
}

enum Tool: String, CaseIterable {
    case select = "移动选区"
    case box = "矩形"
    case oval = "椭圆"
    case arrow = "箭头"
    case pen = "画笔"
    case text = "文字"
    case mosaic = "马赛克"
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .box: return "rectangle"
        case .oval: return "oval"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .mosaic: return "squareshape.split.3x3"
        }
    }
}

struct Mark {
    let tool: Tool
    var points: [CGPoint]
    let color: NSColor
    let width: CGFloat
    var text = ""
    var radius: CGFloat = 0
    var rect: CGRect { CGRect(between: points[0], and: points.last!) }
    var font: NSFont { .systemFont(ofSize: width * 3 + 11, weight: .semibold) }

    func draw(on base: Shot) {
        let a = points[0]
        let b = points.last!
        var path = NSBezierPath()
        switch tool {
        case .select: return
        case .box: path = rect.outline(radius: radius)
        case .oval: path = NSBezierPath(ovalIn: rect)
        case .pen:
            path.move(to: a)
            for point in points.dropFirst() { path.line(to: point) }
            if points.count == 1 { path.line(to: CGPoint(x: a.x + 0.1, y: a.y)) }
        case .arrow:
            let angle = atan2(b.y - a.y, b.x - a.x)
            let radius = min(hypot(b.x - a.x, b.y - a.y) * 0.6, width * 4 + 5)
            path.move(to: a)
            path.line(to: b)
            for d in [-0.48, 0.48] {
                path.move(to: b)
                path.line(to: CGPoint(x: b.x - radius * cos(angle + d), y: b.y - radius * sin(angle + d)))
            }
        case .text:
            (text as NSString).draw(at: a, withAttributes: [.font: font, .foregroundColor: color])
            return
        case .mosaic:
            guard let part = base.crop(rect) else { return }
            let block = 5 + width * 2
            guard let context = bitmap(max(1, Int(rect.width / block)), max(1, Int(rect.height / block))) else {
                return
            }
            context.interpolationQuality = .high
            context.draw(part.image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            guard let sample = context.makeImage() else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: sample, size: rect.size).draw(
                in: rect, from: .zero, operation: .copy,
                fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

func bitmap(_ width: Int, _ height: Int) -> CGContext? {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
}

final class Artwork {
    let base: Shot
    private(set) var marks: [Mark] = []
    private(set) var future: [Mark] = []
    init(_ base: Shot) { self.base = base }

    func add(_ mark: Mark) {
        marks.append(mark)
        future.removeAll()
    }
    func undo() { if let last = marks.popLast() { future.append(last) } }
    func redo() { if let last = future.popLast() { marks.append(last) } }
    func roundLastBox(_ radius: CGFloat) {
        guard marks.last?.tool == .box else { return }
        marks[marks.count - 1].radius = radius
    }

    func drawMarks() {
        for mark in marks { mark.draw(on: base) }
    }

    func result(radius: CGFloat = 0) throws -> Shot {
        guard radius > 0 || !marks.isEmpty else { return base }
        let w = base.image.width
        let h = base.image.height
        guard let context = bitmap(w, h) else { throw CocoaError(.fileWriteUnknown) }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        if radius > 0 {
            context.addPath(bounds.outline(radius: radius * base.scale).cgPath)
            context.clip()
        }
        context.draw(base.image, in: bounds)
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: base.scale, y: -base.scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        drawMarks()
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return Shot(image: result, scale: base.scale)
    }
}
