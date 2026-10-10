import AppKit

/// 눈 아이콘을 코드로 그린다. openness 0 = 감은 눈, 1 = 뜬 눈.
/// 22×16 디자인 좌표로 그린 뒤 목표 영역에 맞게 확대/축소한다.
enum EyeIcon {
    static let designSize = NSSize(width: 22, height: 16)

    static func menuBarImage(openness: CGFloat) -> NSImage {
        let image = NSImage(size: designSize, flipped: false) { rect in
            draw(openness: openness, in: rect, color: .black)
            return true
        }
        // 템플릿 이미지라야 라이트/다크 메뉴 막대 색에 자동으로 맞춰진다
        image.isTemplate = true
        return image
    }

    static func draw(openness: CGFloat, in rect: NSRect, color: NSColor) {
        let o = max(0, min(1, openness))

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let transform = NSAffineTransform()
        transform.translateX(by: rect.minX, yBy: rect.minY)
        transform.scaleX(by: rect.width / designSize.width, yBy: rect.height / designSize.height)
        // 감은 눈은 아래로 처진 곡선이라 위로 살짝 올려 세로 중심을 맞춘다
        transform.translateX(by: 0, yBy: (1 - o) * 3)
        transform.concat()

        let left = NSPoint(x: 2, y: 8.5)
        let right = NSPoint(x: 20, y: 8.5)
        let lowerControl = NSPoint(x: 11, y: 1.5)
        let upperControl = NSPoint(x: 11, y: 1.5 + 14 * o)

        // 눈 모양: 아래 눈꺼풀(왼→오) + 위 눈꺼풀(오→왼)
        let shape = NSBezierPath()
        shape.move(to: left)
        shape.addQuadCurve(to: right, control: lowerControl)
        shape.addQuadCurve(to: left, control: upperControl)
        shape.close()

        color.setStroke()
        color.setFill()
        shape.lineWidth = 1.5
        shape.lineJoinStyle = .round
        shape.stroke()

        // 눈동자: 눈 모양 안쪽으로만 보이게 클리핑, 작은 하이라이트는 구멍으로 뚫는다
        if o > 0.05 {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            let pupil = NSBezierPath(ovalIn: NSRect(x: 11 - 3.2, y: 8.5 - 3.2, width: 6.4, height: 6.4))
            pupil.append(NSBezierPath(ovalIn: NSRect(x: 12.1 - 1, y: 9.6 - 1, width: 2, height: 2)))
            pupil.windingRule = .evenOdd
            pupil.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        // 속눈썹: 거의 감겼을 때만 아래 곡선의 바깥쪽(법선 방향)으로 그린다
        let lashAlpha = max(0, 1 - o / 0.3)
        if lashAlpha > 0 {
            let lashes = NSBezierPath()
            lashes.lineWidth = 1.3
            lashes.lineCapStyle = .round
            for t in [0.22, 0.5, 0.78] as [CGFloat] {
                let p = quadPoint(left, lowerControl, right, t)
                let d = quadTangent(left, lowerControl, right, t)
                let len = hypot(d.x, d.y)
                // 접선 (dx, dy)의 아래쪽 법선은 (dy, -dx)
                let n = NSPoint(x: d.y / len, y: -d.x / len)
                lashes.move(to: p)
                lashes.line(to: NSPoint(x: p.x + n.x * 2.6, y: p.y + n.y * 2.6))
            }
            color.withAlphaComponent(lashAlpha).setStroke()
            lashes.stroke()
        }
    }

    private static func quadPoint(_ p0: NSPoint, _ c: NSPoint, _ p2: NSPoint, _ t: CGFloat) -> NSPoint {
        let u = 1 - t
        return NSPoint(x: u * u * p0.x + 2 * u * t * c.x + t * t * p2.x,
                       y: u * u * p0.y + 2 * u * t * c.y + t * t * p2.y)
    }

    private static func quadTangent(_ p0: NSPoint, _ c: NSPoint, _ p2: NSPoint, _ t: CGFloat) -> NSPoint {
        let u = 1 - t
        return NSPoint(x: 2 * u * (c.x - p0.x) + 2 * t * (p2.x - c.x),
                       y: 2 * u * (c.y - p0.y) + 2 * t * (p2.y - c.y))
    }
}

private extension NSBezierPath {
    /// 2차 베지어를 3차로 변환해 추가한다 (macOS 13 호환).
    func addQuadCurve(to end: NSPoint, control: NSPoint) {
        let start = currentPoint
        let c1 = NSPoint(x: start.x + 2 / 3 * (control.x - start.x), y: start.y + 2 / 3 * (control.y - start.y))
        let c2 = NSPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y))
        curve(to: end, controlPoint1: c1, controlPoint2: c2)
    }
}

/// 상태가 바뀔 때 눈을 부드럽게 뜨고 감는 애니메이션.
final class EyeAnimator {
    var onFrame: ((NSImage) -> Void)?
    private(set) var openness: CGFloat = 0
    private var timer: Timer?

    func set(open: Bool, animated: Bool) {
        let target: CGFloat = open ? 1 : 0
        timer?.invalidate()

        guard animated, openness != target else {
            openness = target
            onFrame?(EyeIcon.menuBarImage(openness: target))
            return
        }

        let start = openness
        let begin = Date()
        let duration = 0.28
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let p = min(1, Date().timeIntervalSince(begin) / duration)
            let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
            self.openness = start + (target - start) * CGFloat(eased)
            self.onFrame?(EyeIcon.menuBarImage(openness: self.openness))
            if p >= 1 { t.invalidate() }
        }
        // .common 모드에 넣어야 메뉴가 열려 있는 동안에도 애니메이션이 돈다
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
