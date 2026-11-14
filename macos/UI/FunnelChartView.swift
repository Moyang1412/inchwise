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
    var emptyNoticeText: String = "暂无复盘数据 · 导入平台后台 CSV 或在下方补录快照后自动绘图" { didSet { needsDisplay = true } }
    var bars: [BarPoint] = [] { didSet { hoveredIndex = nil; needsDisplay = true } }
    var curvePoints: [CurvePoint] = [] { didSet { hoveredIndex = nil; needsDisplay = true } }

    private(set) var hoveredIndex: Int? { didSet { if oldValue != hoveredIndex { needsDisplay = true } } }
    private var hitTargets: [(rect: NSRect, index: Int, label: String)] = []
    private var chartTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let chartTrackingArea { removeTrackingArea(chartTrackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        chartTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !curvePoints.isEmpty {
            let best = hitTargets.min(by: { abs($0.rect.midX - pt.x) < abs($1.rect.midX - pt.x) })
            hoveredIndex = (best != nil && abs(best!.rect.midX - pt.x) <= 44) ? best!.index : nil
        } else {
            hoveredIndex = hitTargets.first(where: { $0.rect.contains(pt) })?.index
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        hitTargets.removeAll()
        let card = bounds.insetBy(dx: 1, dy: 1)
        let bgPath = NSBezierPath(roundedRect: card, xRadius: ThemeTokens.Radius.lg, yRadius: ThemeTokens.Radius.lg)
        ThemeTokens.cardSurface.setFill()
        bgPath.fill()
        ThemeTokens.hairlineBorder.setStroke()
        bgPath.lineWidth = 0.75
        bgPath.stroke()

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        (chartTitle as NSString).draw(at: NSPoint(x: card.minX + 14, y: card.maxY - 24), withAttributes: titleAttr)

        if curvePoints.count >= 2 {
            drawCurve(in: card)
            return
        }

        guard !bars.isEmpty else {
            drawEmptyCenter(in: card)
            return
        }
        drawBars(in: card)
    }

    private func drawEmptyCenter(in card: NSRect) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: para,
        ]
        let rect = NSRect(x: card.minX + 24, y: card.midY - 14, width: max(80, card.width - 48), height: 22)
        (emptyNoticeText as NSString).draw(in: rect, withAttributes: attr)
    }

    private func drawBars(in card: NSRect) {
        let maxVal = max(1.0, bars.map(\.value).max() ?? 1.0)
        let barArea = NSRect(x: card.minX + 54, y: card.minY + 14, width: max(80, card.width - 72), height: max(30, card.height - 46))
        let tickAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        let baseY = barArea.minY + 18
        let plotH = max(14, barArea.height - 32)
        for step in [0.0, 0.5, 1.0] {
            let y = baseY + plotH * CGFloat(step)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: barArea.minX, y: y))
            grid.line(to: NSPoint(x: barArea.maxX, y: y))
            ThemeTokens.hairlineBorder.setStroke()
            grid.lineWidth = 0.65
            grid.stroke()

            let tickText = PanelUI.formatMetricNumber(Int((maxVal * step).rounded()), compact: true) as NSString
            let size = tickText.size(withAttributes: tickAttr)
            tickText.draw(at: NSPoint(x: barArea.minX - size.width - 6, y: y - size.height / 2), withAttributes: tickAttr)
        }

        let slotW = barArea.width / CGFloat(bars.count)
        for (i, b) in bars.enumerated() {
            let ratio = max(0, min(1, b.value / maxVal))
            let barW = min(52, max(20, slotW * 0.42))
            let x = barArea.minX + CGFloat(i) * slotW + (slotW - barW) / 2
            let h = b.value > 0 ? max(8, plotH * CGFloat(ratio)) : 4
            let barRect = NSRect(x: x, y: baseY, width: barW, height: h)
            let isHovered = (hoveredIndex == i)
            b.color.withAlphaComponent(b.value > 0 ? (isHovered ? 1.0 : 0.85) : 0.22).setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 5, yRadius: 5).fill()
            if isHovered {
                b.color.setStroke()
                let border = NSBezierPath(roundedRect: barRect, xRadius: 5, yRadius: 5)
                border.lineWidth = 1.5
                border.stroke()
            }

            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let valAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            let lblAttr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
            (b.displayText as NSString).draw(in: NSRect(x: barArea.minX + CGFloat(i) * slotW, y: barRect.maxY + 3, width: slotW, height: 15), withAttributes: valAttr)
            (b.label as NSString).draw(in: NSRect(x: barArea.minX + CGFloat(i) * slotW, y: barArea.minY, width: slotW, height: 15), withAttributes: lblAttr)

            let hitRect = NSRect(x: barArea.minX + CGFloat(i) * slotW, y: barArea.minY, width: slotW, height: barArea.height)
            hitTargets.append((hitRect, i, "\(b.label)：\(b.displayText)"))
        }

        if let hi = hoveredIndex, let target = hitTargets.first(where: { $0.index == hi }) {
            drawTooltip(target.label, near: NSPoint(x: target.rect.midX, y: barArea.maxY - 6), inside: card)
        }
    }

    private func drawCurve(in card: NSRect) {
        let sorted = curvePoints.sorted { $0.second < $1.second }
        let maxSec = max(1.0, sorted.last?.second ?? 1.0)
        let usesUnitScale = sorted.allSatisfy { $0.ratio <= 1.0 }
        let area = NSRect(x: card.minX + 44, y: card.minY + 24, width: max(40, card.width - 64), height: max(30, card.height - 54))
        let tickAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        for frac in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let y = area.minY + area.height * CGFloat(frac)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: area.minX, y: y))
            grid.line(to: NSPoint(x: area.maxX, y: y))
            ThemeTokens.hairlineBorder.setStroke()
            grid.lineWidth = 0.6
            grid.stroke()
            if frac == 0.0 || frac == 0.5 || frac == 1.0 {
                let lbl = "\(Int(frac * 100))%" as NSString
                let sz = lbl.size(withAttributes: tickAttr)
                lbl.draw(at: NSPoint(x: area.minX - sz.width - 6, y: y - sz.height / 2), withAttributes: tickAttr)
            }
        }

        let pts: [NSPoint] = sorted.map { p in
            let pct = max(0.0, min(100.0, usesUnitScale ? p.ratio * 100.0 : p.ratio))
            let x = area.minX + area.width * CGFloat(p.second / maxSec)
            let y = area.minY + area.height * CGFloat(pct / 100.0)
            return NSPoint(x: x, y: y)
        }

        let fillPath = NSBezierPath()
        fillPath.move(to: NSPoint(x: pts[0].x, y: area.minY))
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
            let p = sorted[idx]
            let pct = usesUnitScale ? p.ratio * 100.0 : p.ratio
            let isHovered = (hoveredIndex == idx)
            if isHovered {
                let guide = NSBezierPath()
                guide.move(to: NSPoint(x: pt.x, y: area.minY))
                guide.line(to: NSPoint(x: pt.x, y: area.maxY))
                NSColor.controlAccentColor.withAlphaComponent(0.45).setStroke()
                guide.lineWidth = 1
                guide.stroke()
            }
            let r: CGFloat = isHovered ? 4.5 : 3.0
            let dot = NSBezierPath(ovalIn: NSRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            NSColor.controlAccentColor.setFill()
            dot.fill()
            let lbl = String(format: "%ds %.0f%%", Int(p.second.rounded()), pct)
            hitTargets.append((NSRect(x: pt.x - 10, y: area.minY, width: 20, height: area.height), idx, lbl))
            let lblWidth = (lbl as NSString).size(withAttributes: lblAttr).width
            let desiredX = idx == 0 ? area.minX : (idx == sorted.count - 1 ? area.maxX - lblWidth : pt.x - lblWidth / 2)
            let clampedX = min(area.maxX - lblWidth, max(area.minX, desiredX))
            let shouldConsider = sorted.count <= 8 || idx == 0 || idx == sorted.count - 1 || idx % max(1, sorted.count / 5) == 0
            if shouldConsider && (clampedX >= lastLabelMaxX + 8 || idx == sorted.count - 1) {
                (lbl as NSString).draw(at: NSPoint(x: clampedX, y: area.minY - 16), withAttributes: lblAttr)
                lastLabelMaxX = clampedX + lblWidth
            }
        }
        if let hi = hoveredIndex, hi < pts.count, let target = hitTargets.first(where: { $0.index == hi }) {
            drawTooltip(target.label, near: NSPoint(x: pts[hi].x, y: pts[hi].y + 12), inside: card)
        }
    }

    private func drawTooltip(_ text: String, near anchor: NSPoint, inside card: NSRect) {
        let attr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        let sz = (text as NSString).size(withAttributes: attr)
        let boxW = sz.width + 14
        let boxH = sz.height + 8
        let x = min(max(card.minX + 10, anchor.x - boxW / 2), card.maxX - boxW - 10)
        let y = min(max(card.minY + 10, anchor.y), card.maxY - boxH - 8)
        let box = NSRect(x: x, y: y, width: boxW, height: boxH)
        let path = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        ThemeTokens.elevatedSurface.setFill()
        path.fill()
        ThemeTokens.hairlineBorder.setStroke()
        path.lineWidth = 0.8
        path.stroke()
        (text as NSString).draw(at: NSPoint(x: box.minX + 7, y: box.minY + 4), withAttributes: attr)
    }
}
