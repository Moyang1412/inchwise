import AppKit

// MARK: - 5. Dual-Mode Performance Chart + Insights & Rules Workspace (复盘)

final class FunnelChartView: NSView {
    struct BarPoint {
        let label: String
        let value: Double
        let displayText: String
        let color: NSColor
    }

    struct CurvePoint {
        let second: Double
        let ratio: Double
    }

    var chartTitle: String = "指标概览" { didSet { needsDisplay = true } }
    var bars: [BarPoint] = [] { didSet { needsDisplay = true } }
    var curvePoints: [CurvePoint] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let card = bounds.insetBy(dx: 1, dy: 1)
        let bgPath = NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12)
        NSColor.controlBackgroundColor.setFill()
        bgPath.fill()
        NSColor.separatorColor.withAlphaComponent(0.38).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let titleAttr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor]
        (chartTitle as NSString).draw(at: NSPoint(x: card.minX + 14, y: card.maxY - 22), withAttributes: titleAttr)

        if curvePoints.count >= 2 {
            drawCurve(in: card)
            return
        }

        guard !bars.isEmpty else { return }
        let maxVal = max(1.0, bars.map { $0.value }.max() ?? 1.0)
        let barArea = NSRect(x: card.minX + 16, y: card.minY + 10, width: card.width - 32, height: max(30, card.height - 40))
        let slotW = barArea.width / CGFloat(bars.count)
        let maxBarH = max(14, barArea.height - 34)

        for (i, b) in bars.enumerated() {
            let ratio = max(0, min(1, b.value / maxVal))
            let barW = min(56, max(20, slotW * 0.42))
            let x = barArea.minX + CGFloat(i) * slotW + (slotW - barW) / 2
            let h = b.value > 0 ? max(8, maxBarH * CGFloat(ratio)) : 4
            let barRect = NSRect(x: x, y: barArea.minY + 18, width: barW, height: h)
            b.color.withAlphaComponent(b.value > 0 ? 0.85 : 0.22).setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 5, yRadius: 5).fill()

            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let valAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            let lblAttr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
            (b.displayText as NSString).draw(in: NSRect(x: barArea.minX + CGFloat(i) * slotW, y: barRect.maxY + 3, width: slotW, height: 15), withAttributes: valAttr)
            (b.label as NSString).draw(in: NSRect(x: barArea.minX + CGFloat(i) * slotW, y: barArea.minY, width: slotW, height: 15), withAttributes: lblAttr)
        }
    }

    private func drawCurve(in card: NSRect) {
        let sorted = curvePoints.sorted { $0.second < $1.second }
        let maxSec = max(1.0, sorted.last?.second ?? 1.0)
        let usesUnitScale = sorted.allSatisfy { $0.ratio <= 1.0 }
        let area = NSRect(x: card.minX + 26, y: card.minY + 24, width: max(40, card.width - 48), height: max(30, card.height - 54))

        NSColor.separatorColor.withAlphaComponent(0.25).setStroke()
        for frac in [0.25, 0.5, 0.75, 1.0] {
            let y = area.minY + area.height * CGFloat(frac)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: area.minX, y: y))
            grid.line(to: NSPoint(x: area.maxX, y: y))
            grid.lineWidth = 0.6
            grid.stroke()
        }

        let pts: [NSPoint] = sorted.map { p in
            let pct = max(0.0, min(100.0, usesUnitScale ? p.ratio * 100.0 : p.ratio))
            let x = area.minX + area.width * CGFloat(p.second / maxSec)
            let y = area.minY + area.height * CGFloat(pct / 100.0)
            return NSPoint(x: x, y: y)
        }

        let fillPath = NSBezierPath()
        fillPath.move(to: NSPoint(x: pts.first!.x, y: area.minY))
        pts.forEach { fillPath.line(to: $0) }
        fillPath.line(to: NSPoint(x: pts.last!.x, y: area.minY))
        fillPath.close()
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        fillPath.fill()

        let strokePath = NSBezierPath()
        strokePath.move(to: pts[0])
        pts.dropFirst().forEach { strokePath.line(to: $0) }
        strokePath.lineWidth = 2.2
        NSColor.controlAccentColor.setStroke()
        strokePath.stroke()

        let lblAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
        var lastLabelMaxX: CGFloat = -CGFloat.greatestFiniteMagnitude
        for (idx, pt) in pts.enumerated() {
            let dot = NSBezierPath(ovalIn: NSRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6))
            NSColor.controlAccentColor.setFill()
            dot.fill()
            let p = sorted[idx]
            let pct = usesUnitScale ? p.ratio * 100.0 : p.ratio
            let lbl = String(format: "%ds %.0f%%", Int(p.second.rounded()), pct)
            let lblWidth = (lbl as NSString).size(withAttributes: lblAttr).width
            let desiredX = idx == 0 ? area.minX : (idx == sorted.count - 1 ? area.maxX - lblWidth : pt.x - lblWidth / 2)
            let clampedX = min(area.maxX - lblWidth, max(area.minX, desiredX))
            let shouldConsider = sorted.count <= 8 || idx == 0 || idx == sorted.count - 1 || idx % max(1, sorted.count / 5) == 0
            if shouldConsider && (clampedX >= lastLabelMaxX + 8 || idx == sorted.count - 1) {
                (lbl as NSString).draw(at: NSPoint(x: clampedX, y: area.minY - 16), withAttributes: lblAttr)
                lastLabelMaxX = clampedX + lblWidth
            }
        }
    }
}

