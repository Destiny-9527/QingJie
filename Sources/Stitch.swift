import CoreGraphics
import Foundation

// 只压缩横向采样。保留每一行，保证位移以原图像素为单位。
private struct Rows {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ image: CGImage) {
        let w = min(80, image.width)
        let h = image.height
        guard
            let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { return nil }
        width = w
        height = h
        bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h))
    }

    func distance(_ y: Int, _ next: Rows, _ otherY: Int, step: Int = 1) -> Int {
        let inset = width / 16
        var sum = 0
        for x in stride(from: inset, to: width - inset, by: step) {
            let delta = abs(Int(bytes[y * width + x]) - Int(next.bytes[otherY * width + x]))
            sum += min(48, delta)
        }
        return sum
    }

    enum Match {
        case still
        case moved(Int, cut: Int)
        case uncertain
    }
    func match(_ next: Rows) -> Match {
        guard width == next.width, height == next.height else { return .uncertain }
        // 两侧忽略滚动条，上下忽略固定的标题栏和页脚。
        let changed = (0..<height).filter { distance($0, next, $0) > max(2, width / 2) }
        guard changed.count > max(2, height / 160), let first = changed.first, let last = changed.last else {
            return .still
        }
        let span = last - first + 1
        let overlap = max(12, span / 5)
        guard span > overlap else { return .uncertain }
        // 在确实发生变化的行上匹配，避免把大块白色空白当作重叠。
        var best = Double.infinity
        var shift = 0
        let increment = max(1, changed.count / 96)
        for offset in 1...(span - overlap) {
            var error = 0
            var reference = 0
            var count = 0
            for i in stride(from: 0, to: changed.count, by: increment) {
                let y = changed[i]
                if y + offset > last { break }
                error += distance(y + offset, next, y, step: 3)
                reference += distance(y, next, y, step: 3)
                count += 1
            }
            guard count >= min(6, changed.count), reference > 0 else { continue }
            let ratio = Double(error) / Double(reference)
            if ratio < best {
                best = ratio
                shift = offset
            }
            if error == 0 { break }
        }
        guard shift > 0, best < 0.32 else { return .uncertain }
        var error = 0
        var reference = 0
        var support = 0
        for y in first...(last - shift) {
            let delta = distance(y + shift, next, y)
            let baseline = distance(y, next, y)
            error += delta
            reference += baseline
            if delta * 4 < baseline { support += 1 }
        }
        guard support >= min(6, changed.count), error * 3 < reference else { return .uncertain }
        return .moved(shift, cut: (first + shift + last + 1) / 2)
    }
}

// 只存已经确定的条带和最近一帧，不保留每轮的整屏图片。
final class Stitcher {
    enum Update: Equatable {
        case still
        case added(Int)
        case retry, limit
    }
    private var strips: [CGImage] = []
    private var latest: CGImage
    private var rows: Rows
    private var start = 0
    private let scale: CGFloat
    private(set) var height: Int
    private(set) var count = 1

    init?(_ shot: Shot) {
        guard let pixels = Rows(shot.image) else { return nil }
        latest = shot.image
        height = latest.height
        scale = shot.scale
        rows = pixels
    }

    func append(_ shot: Shot) -> Update {
        let frame = shot.image
        guard frame.width == latest.width, frame.height == latest.height,
            let next = Rows(frame)
        else { return .retry }
        switch rows.match(next) {
        case .still: return .still
        case .uncertain: return .retry
        case .moved(let delta, let seam):
            // 合成和标注还需完整位图，达到内存预算后保留已拼好的部分。
            guard (height + delta) * frame.width <= 96_000_000 else { return .limit }
            let cut = max(seam, start)
            if cut > start {
                let rect = CGRect(x: 0, y: start, width: frame.width, height: cut - start)
                guard let crop = latest.cropping(to: rect), let c = bitmap(crop.width, crop.height) else {
                    return .limit
                }
                c.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                guard let part = c.makeImage() else { return .limit }
                strips.append(part)
            }
            start = cut - delta
            latest = frame
            rows = next
            count += 1
            height += delta
            return .added(delta)
        }
    }

    // 缩略图直接绘制到小画布，不为每次滚动分配整张长图。
    func preview(fitting size: CGSize) -> Shot? {
        let ratio = min(1, size.width * scale / CGFloat(latest.width), size.height * scale / CGFloat(height))
        guard ratio > 0 else { return nil }
        return render(
            width: max(1, Int(CGFloat(latest.width) * ratio)), rows: max(1, Int(CGFloat(height) * ratio)))
    }

    func finish() -> Shot? {
        if strips.isEmpty { return Shot(image: latest, scale: scale) }
        return render(width: latest.width, rows: height)
    }

    private func render(width: Int, rows: Int) -> Shot? {
        guard let c = bitmap(width, rows) else { return nil }
        if rows != height { c.interpolationQuality = .medium }
        // 每条接缝只换算一次，避免小步滚动时各段单独取整导致累积误差。
        func scaled(_ value: Int) -> Int { (value * rows + height / 2) / height }
        var remaining = height
        var y = rows
        for image in strips {
            remaining -= image.height
            let next = scaled(remaining)
            if next < y { c.draw(image, in: CGRect(x: 0, y: next, width: width, height: y - next)) }
            y = next
        }
        // CGContext 原点在左下角，最新帧覆盖底部，接缝上方由旧帧负责。
        c.clip(to: CGRect(x: 0, y: 0, width: width, height: y))
        c.draw(latest, in: CGRect(x: 0, y: 0, width: width, height: scaled(latest.height)))
        guard let image = c.makeImage() else { return nil }
        return Shot(image: image, scale: scale)
    }
}
