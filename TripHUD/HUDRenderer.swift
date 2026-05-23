import Foundation
import CoreGraphics
import AppKit
import AVFoundation

class HUDRenderer {

    let fps: Int
    let width: Int
    let height: Int
    let style: HUDStyle
    private var isCancelled = false

    private static let rgbSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGBitmapInfo(rawValue:
        CGImageAlphaInfo.premultipliedFirst.rawValue |
        CGBitmapInfo.byteOrder32Little.rawValue)

    /// frames 按 relativeTime 严格递增：二分定位 ≥ time 的第一个下标
    static func lowerBound(_ frames: [TripFrame], time: Double) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].relativeTime < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    init(width: Int = 1920, height: Int = 1080, fps: Int = 30, style: HUDStyle = .default) {
        self.width = width
        self.height = height
        self.fps = fps
        self.style = style
    }

    func cancel() { isCancelled = true }

    // MARK: - 主渲染入口

    func renderFrame(frame: TripFrame, allFrames: [TripFrame] = []) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: Self.rgbSpace,
            bitmapInfo: Self.bitmapInfo.rawValue
        ) else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        if style.gMeter.show {
            let cx = style.gMeter.positionX * Double(width)
            let cy = (1.0 - style.gMeter.positionY) * Double(height)
            drawGMeter(ctx: ctx, frame: frame, cx: cx, cy: cy,
                       radius: Double(height) * 0.15 * style.gMeter.scale,
                       st: style.gMeter)
        }
        if style.speedo.show {
            let cx = style.speedo.positionX * Double(width)
            let cy = (1.0 - style.speedo.positionY) * Double(height)
            drawSpeedo(ctx: ctx, frame: frame, cx: cx, cy: cy,
                       radius: Double(height) * 0.18 * style.speedo.scale,
                       st: style.speedo)
        }
        if style.accelBar.show {
            let cx = style.accelBar.positionX * Double(width)
            let cy = (1.0 - style.accelBar.positionY) * Double(height)
            drawAccelBars(ctx: ctx, frame: frame, cx: cx, cy: cy,
                          armLen: Double(width) * 0.10 * style.accelBar.scale,
                          thickness: Double(height) * 0.022 * style.accelBar.scale,
                          st: style.accelBar)
        }
        if style.gLabel.show {
            let cx = style.gLabel.positionX * Double(width)
            let cy = (1.0 - style.gLabel.positionY) * Double(height)
            drawGLabel(ctx: ctx, frame: frame, cx: cx, cy: cy, st: style.gLabel)
        }
        if style.timer.show {
            let cx = style.timer.positionX * Double(width)
            let cy = (1.0 - style.timer.positionY) * Double(height)
            drawTimer(ctx: ctx, frame: frame, cx: cx, cy: cy, st: style.timer)
        }
        if style.accelGraph.show && !allFrames.isEmpty {
            let st = style.accelGraph
            let cx = st.positionX * Double(width)
            let cy = (1.0 - st.positionY) * Double(height)
            drawAccelGraph(ctx: ctx, frame: frame, allFrames: allFrames,
                           cx: cx, cy: cy,
                           w: st.width * Double(width),
                           h: st.height * Double(height), st: st)
        }

        return ctx.makeImage()
    }

    // MARK: - G 雷达盘（瞄准镜风格：外环 + 舒适区 + 十字刻度 + 光点）

    private func drawGMeter(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, radius: Double,
                             st: GMeterStyle) {
        if st.backgroundAlpha > 0 {
            ctx.setFillColor(NSColor.black.withAlphaComponent(st.backgroundAlpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx-radius, y: cy-radius,
                                       width: radius*2, height: radius*2))
        }

        let inComfort = st.showComfortZone && frame.gForce <= st.comfortZoneG

        // 1. 舒适区（半透明填充）
        if st.showComfortZone {
            let cr = radius * (st.comfortZoneG / st.maxG)
            ctx.setFillColor(st.comfortZoneColor.withAlphaComponent(
                inComfort ? st.comfortZoneAlpha : st.comfortZoneAlpha * 0.3).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx-cr, y: cy-cr, width: cr*2, height: cr*2))
            ctx.setStrokeColor(st.comfortZoneColor.withAlphaComponent(
                inComfort ? 0.55 : 0.2).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: cx-cr, y: cy-cr, width: cr*2, height: cr*2))
        }

        // 2. 外环（单条主环）
        ctx.setStrokeColor(st.ringColor.withAlphaComponent(st.ringAlpha).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: cx-radius, y: cy-radius,
                                     width: radius*2, height: radius*2))

        // 3. 4 方向边缘短刻度（去掉穿过中心的十字，给针让位）
        ctx.setStrokeColor(st.ringColor.withAlphaComponent(st.ringAlpha * 0.85).cgColor)
        ctx.setLineWidth(2)
        let tickInset = radius * 0.88
        let tickOuter = radius * 1.0
        for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
            ctx.move(to: CGPoint(x: cx + dx * tickInset, y: cy + dy * tickInset))
            ctx.addLine(to: CGPoint(x: cx + dx * tickOuter, y: cy + dy * tickOuter))
            ctx.strokePath()
        }
        // 对角线半G参考短刻度
        ctx.setStrokeColor(st.ringColor.withAlphaComponent(st.ringAlpha * 0.35).cgColor)
        ctx.setLineWidth(1)
        let diagR = 0.7071
        for (dx, dy) in [(diagR, diagR), (-diagR, diagR), (diagR, -diagR), (-diagR, -diagR)] {
            ctx.move(to: CGPoint(x: cx + dx * radius * 0.92, y: cy + dy * radius * 0.92))
            ctx.addLine(to: CGPoint(x: cx + dx * radius * 1.0, y: cy + dy * radius * 1.0))
            ctx.strokePath()
        }

        // 4. G 向量指针（needle）
        let clampLat = max(-st.maxG, min(st.maxG, frame.lateralG))
        let clampLon = max(-st.maxG, min(st.maxG, frame.longitudinalG))
        let tipX = cx + (clampLat / st.maxG) * radius * 0.92
        let tipY = cy - (clampLon / st.maxG) * radius * 0.92
        let needleColor = inComfort ? st.comfortZoneColor : st.dotColor
        let needleWidth = radius * 0.035 * st.dotSize

        let dx = tipX - cx, dy = tipY - cy
        let length = sqrt(dx*dx + dy*dy)

        // 针身柔晕（更宽更淡）
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(needleColor.withAlphaComponent(0.2).cgColor)
        ctx.setLineWidth(needleWidth * 2.8)
        ctx.move(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: tipX, y: tipY))
        ctx.strokePath()

        // 针身实线
        ctx.setStrokeColor(needleColor.cgColor)
        ctx.setLineWidth(needleWidth)
        ctx.move(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: tipX, y: tipY))
        ctx.strokePath()
        ctx.restoreGState()

        // 箭头（仅在 G 足够大时画）
        if length > radius * 0.08 {
            let ux = dx / length, uy = dy / length
            let px = -uy, py = ux
            let tipSize = radius * 0.085 * st.dotSize
            let halfW = tipSize * 0.55
            let baseX = tipX - ux * tipSize
            let baseY = tipY - uy * tipSize
            let arrow = CGMutablePath()
            arrow.move(to: CGPoint(x: tipX, y: tipY))
            arrow.addLine(to: CGPoint(x: baseX + px * halfW, y: baseY + py * halfW))
            arrow.addLine(to: CGPoint(x: baseX - px * halfW, y: baseY - py * halfW))
            arrow.closeSubpath()
            ctx.setFillColor(needleColor.cgColor)
            ctx.addPath(arrow)
            ctx.fillPath()
        }

        // 中心轴 hub（环 + 实心点 + 高光）
        let hubR = radius * 0.055 * st.dotSize
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(hubR * 0.4)
        ctx.strokeEllipse(in: CGRect(x: cx - hubR*1.3, y: cy - hubR*1.3,
                                     width: hubR*2.6, height: hubR*2.6))
        ctx.setFillColor(needleColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - hubR, y: cy - hubR,
                                   width: hubR*2, height: hubR*2))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        let hiR = hubR * 0.4
        ctx.fillEllipse(in: CGRect(x: cx - hiR - hubR*0.15,
                                   y: cy - hiR - hubR*0.15,
                                   width: hiR*2, height: hiR*2))
    }

    // MARK: - 圆形速度仪表（270° 弧，gap 在底部）

    private func drawSpeedo(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, radius: Double,
                             st: SpeedoStyle) {
        let r = radius * 0.78
        let strokeW = CGFloat(r * st.strokeWidthRatio)
        let ratio = min(frame.speed, st.maxSpeed) / st.maxSpeed

        // 270° 弧：从左下顺时针经顶部到右下；y-down 系，clockwise:false 视觉为顺时针
        let startAngle: CGFloat = .pi * 0.75    // 135°（左下）
        let endAngle: CGFloat   = .pi * 0.25    // 45°（右下）
        let arcLength = CGFloat.pi * 1.5 * CGFloat(r)

        func arcPath() -> CGPath {
            let p = CGMutablePath()
            p.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(r),
                     startAngle: startAngle, endAngle: endAngle,
                     clockwise: false)
            return p
        }

        // 1. 轨道
        ctx.saveGState()
        ctx.setStrokeColor(st.trackColor.withAlphaComponent(0.15).cgColor)
        ctx.setLineWidth(strokeW)
        ctx.setLineCap(.round)
        ctx.addPath(arcPath())
        ctx.strokePath()
        ctx.restoreGState()

        // 2. 速度弧（用 dash 控制百分比，gradient 渐变填色）
        if ratio > 0 {
            ctx.saveGState()
            ctx.setLineWidth(strokeW)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0,
                            lengths: [arcLength * CGFloat(ratio),
                                      arcLength * 2])
            ctx.addPath(arcPath())
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            ctx.setLineDash(phase: 0, lengths: [])

            let colors = [
                st.arcColor.withAlphaComponent(0.35).cgColor,
                st.arcColor.withAlphaComponent(0.85).cgColor,
                st.arcColor.cgColor
            ] as CFArray
            let locs: [CGFloat] = [0.0, 0.55, 1.0]
            if let g = CGGradient(colorsSpace: Self.rgbSpace,
                                  colors: colors, locations: locs) {
                ctx.drawLinearGradient(g,
                    start: CGPoint(x: cx - r * 0.7, y: cy + r * 0.7),
                    end:   CGPoint(x: cx + r * 0.7, y: cy + r * 0.7),
                    options: [])
            }
            ctx.restoreGState()
        }

        // 3. 刻度（5 段，外侧短线）
        ctx.saveGState()
        ctx.setLineCap(.butt)
        for i in 0...4 {
            let frac = CGFloat(i) / 4.0
            let angle = startAngle + .pi * 1.5 * frac
            let isMajor = (i == 0 || i == 4 || i == 2)
            let outR = Double(r) + Double(strokeW) * (isMajor ? 0.95 : 0.8)
            let inR  = Double(r) + Double(strokeW) * 0.55
            let cosA = Double(cos(angle)), sinA = Double(sin(angle))
            ctx.setStrokeColor(st.trackColor.withAlphaComponent(isMajor ? 0.55 : 0.3).cgColor)
            ctx.setLineWidth(isMajor ? 1.6 : 1.0)
            ctx.move(to: CGPoint(x: cx + cosA * inR, y: cy + sinA * inR))
            ctx.addLine(to: CGPoint(x: cx + cosA * outR, y: cy + sinA * outR))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 4. 中央大数字
        let numFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(r * 0.7), weight: .bold)
        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: numFont, .foregroundColor: st.numberColor]
        let numLine = CTLineCreateWithAttributedString(
            NSAttributedString(string: String(format: "%.0f", frame.speed),
                               attributes: numAttrs))
        let numBounds = CTLineGetBoundsWithOptions(numLine, .useOpticalBounds)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - numBounds.width / 2,
                        y: CGFloat(cy) - numBounds.height * 0.25)
        CTLineDraw(numLine, ctx); ctx.restoreGState()

        // 5. 单位标签（数字下方）
        let unitFont = NSFont.monospacedSystemFont(
            ofSize: CGFloat(r * 0.16), weight: .semibold)
        let unitStr = NSMutableAttributedString(
            string: "KM/H",
            attributes: [
                .font: unitFont,
                .foregroundColor: st.unitColor.withAlphaComponent(0.65),
                .kern: CGFloat(r * 0.025)
            ])
        let unitLine = CTLineCreateWithAttributedString(unitStr)
        let unitBounds = CTLineGetBoundsWithOptions(unitLine, .useOpticalBounds)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - unitBounds.width / 2,
                        y: CGFloat(cy) - r * 0.55)
        CTLineDraw(unitLine, ctx); ctx.restoreGState()
    }

    // MARK: - 双向加速度条（两条横向 bar，端点标签 + 当前数值）

    private func drawAccelBars(ctx: CGContext, frame: TripFrame,
                                cx: Double, cy: Double,
                                armLen: Double, thickness: Double,
                                st: AccelBarStyle) {
        let halfW = armLen
        let barH = thickness
        let gap = barH * 1.8 * st.barGap
        let cornerR = barH / 2
        let lonG = max(-st.maxG, min(st.maxG, frame.longitudinalG))
        let latG = max(-st.maxG, min(st.maxG, frame.lateralG))

        let labelFont = NSFont.monospacedSystemFont(
            ofSize: CGFloat(barH * 0.75), weight: .semibold)
        let valFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(barH * 0.75), weight: .semibold)
        let labelColor = NSColor.white.withAlphaComponent(0.85)

        func textWidth(_ s: String, font: NSFont) -> CGFloat {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: s, attributes: [.font: font]))
            return CTLineGetBoundsWithOptions(line, .useOpticalBounds).width
        }

        func drawText(_ s: String, font: NSFont, color: NSColor,
                      x: CGFloat, centerY: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: s, attributes: [.font: font, .foregroundColor: color]))
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: x, y: centerY - bounds.height * 0.35)
            CTLineDraw(line, ctx); ctx.restoreGState()
        }

        func drawRow(value: Double, y: Double, color: NSColor,
                     leftLabel: String, rightLabel: String) {
            // 轨道
            let trackRect = CGRect(x: cx - halfW, y: y - barH/2,
                                   width: halfW * 2, height: barH)
            ctx.setFillColor(st.trackColor.withAlphaComponent(st.trackAlpha).cgColor)
            ctx.addPath(CGPath(roundedRect: trackRect, cornerWidth: cornerR,
                               cornerHeight: cornerR, transform: nil))
            ctx.fillPath()

            // 双向填充
            let fillLen = halfW * (abs(value) / st.maxG)
            if fillLen > 0 {
                let fillRect = value >= 0
                    ? CGRect(x: cx, y: y - barH/2, width: fillLen, height: barH)
                    : CGRect(x: cx - fillLen, y: y - barH/2, width: fillLen, height: barH)
                ctx.setFillColor(color.cgColor)
                ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: cornerR,
                                   cornerHeight: cornerR, transform: nil))
                ctx.fillPath()
            }

            // 中心零点
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            let centerW = max(2.0, barH * 0.1)
            ctx.fill(CGRect(x: cx - centerW/2, y: y - barH * 0.65,
                            width: centerW, height: barH * 1.3))

            // 标签和数值横向铺开：左标签 [bar] 右标签 数值
            let pad: CGFloat = CGFloat(barH * 0.45)
            let leftW = textWidth(leftLabel, font: labelFont)
            let rightW = textWidth(rightLabel, font: labelFont)
            drawText(leftLabel, font: labelFont, color: labelColor,
                     x: CGFloat(cx - halfW) - pad - leftW,
                     centerY: CGFloat(y))
            drawText(rightLabel, font: labelFont, color: labelColor,
                     x: CGFloat(cx + halfW) + pad,
                     centerY: CGFloat(y))
            let sign = value >= 0 ? "+" : "−"
            let valStr = String(format: "\(sign)%.2fg", abs(value))
            drawText(valStr, font: valFont, color: color,
                     x: CGFloat(cx + halfW) + pad + rightW + pad * 1.2,
                     centerY: CGFloat(y))
        }

        // 纵向（forward/back）放上层；横向（left/right）放下层
        drawRow(value: lonG, y: cy + gap/2,
                color: st.longitudinalColor,
                leftLabel: "刹", rightLabel: "加")
        drawRow(value: latG, y: cy - gap/2,
                color: st.lateralColor,
                leftLabel: "左", rightLabel: "右")
    }

    // MARK: - G值数字标签

    private func drawGLabel(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, st: GLabelStyle) {
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(Double(height) * 0.065 * st.fontSize), weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: st.color.withAlphaComponent(st.alpha)]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: String(format: "%.2f g", frame.gForce),
                               attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - bounds.width/2,
                        y: CGFloat(cy) - bounds.height/2)
        CTLineDraw(line, ctx); ctx.restoreGState()
    }

    // MARK: - 时间标签

    private func drawTimer(ctx: CGContext, frame: TripFrame,
                            cx: Double, cy: Double, st: TimerStyle) {
        let total = Int(frame.relativeTime)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let timeStr = String(format: "%02d:%02d:%02d", h, m, s)

        let font = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(Double(height) * 0.04 * st.fontSize), weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: st.color.withAlphaComponent(st.alpha)]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: timeStr, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - bounds.width/2,
                        y: CGFloat(cy) - bounds.height/2)
        CTLineDraw(line, ctx); ctx.restoreGState()
    }

    // MARK: - 加速度趋势图

    private func drawAccelGraph(ctx: CGContext, frame: TripFrame,
                                 allFrames: [TripFrame],
                                 cx: Double, cy: Double,
                                 w: Double, h: Double,
                                 st: AccelGraphStyle) {
        let rect = CGRect(x: cx-w/2, y: cy-h/2, width: w, height: h)
        let cornerR = h * 0.12

        ctx.setFillColor(NSColor.black.withAlphaComponent(st.backgroundAlpha).cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cornerR,
                           cornerHeight: cornerR, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.15).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cornerR,
                           cornerHeight: cornerR, transform: nil))
        ctx.strokePath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: cx-w/2+8, y: cy))
        ctx.addLine(to: CGPoint(x: cx+w/2-8, y: cy)); ctx.strokePath()

        let startTime = frame.relativeTime - st.historySeconds
        // allFrames 按 relativeTime 严格递增，用二分截区间
        let lo = HUDRenderer.lowerBound(allFrames, time: startTime)
        var hi = HUDRenderer.lowerBound(allFrames, time: frame.relativeTime)
        if hi < allFrames.count && allFrames[hi].relativeTime <= frame.relativeTime { hi += 1 }
        let historyFrames = allFrames[lo..<hi]
        guard historyFrames.count >= 2 else { return }

        let padding = h * 0.08
        let drawW = w - padding * 2
        let drawH = h - padding * 2
        let drawX = cx - w/2 + padding
        let drawY = cy - h/2 + padding

        func xPos(_ t: Double) -> Double {
            drawX + (t - startTime) / st.historySeconds * drawW
        }
        func yPos(_ g: Double) -> Double {
            drawY + drawH/2 - (max(-st.maxG, min(st.maxG, g)) / st.maxG) * (drawH/2)
        }

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 2, dy: 2),
                           cornerWidth: cornerR, cornerHeight: cornerR, transform: nil))
        ctx.clip()

        ctx.setStrokeColor(st.lateralColor.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(CGFloat(st.lineWidth))
        ctx.setLineJoin(.round); ctx.setLineCap(.round)
        var latPath = CGMutablePath()
        for (i, f) in historyFrames.enumerated() {
            let p = CGPoint(x: xPos(f.relativeTime), y: yPos(f.lateralG))
            if i == 0 { latPath.move(to: p) } else { latPath.addLine(to: p) }
        }
        ctx.addPath(latPath); ctx.strokePath()

        ctx.setStrokeColor(st.longitudinalColor.withAlphaComponent(0.9).cgColor)
        var lonPath = CGMutablePath()
        for (i, f) in historyFrames.enumerated() {
            let p = CGPoint(x: xPos(f.relativeTime), y: yPos(f.longitudinalG))
            if i == 0 { lonPath.move(to: p) } else { lonPath.addLine(to: p) }
        }
        ctx.addPath(lonPath); ctx.strokePath()
        ctx.restoreGState()

        let labelFont = NSFont.systemFont(ofSize: CGFloat(h * 0.13), weight: .medium)
        func drawLabel(_ text: String, color: NSColor, x: Double, y: Double) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: labelFont,
                .foregroundColor: color.withAlphaComponent(0.85)]
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: attrs))
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: CGFloat(x), y: CGFloat(y))
            CTLineDraw(line, ctx); ctx.restoreGState()
        }
        let labelY = cy - h/2 + h * 0.08
        drawLabel("横向G", color: st.lateralColor, x: cx-w/2+12, y: labelY)
        drawLabel("纵向G", color: st.longitudinalColor, x: cx-w/2+12+w*0.2, y: labelY)
    }

    // MARK: - 导出视频

    func exportVideo(frames: [TripFrame], trip: TripJSON, outputURL: URL,
                     speedMultiplier: Double = 1.0,
                     progress: @escaping (Double) -> Void,
                     completion: @escaping (Bool, Bool) -> Void) {

        isCancelled = false
        try? FileManager.default.removeItem(at: outputURL)

        guard !frames.isEmpty,
              let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mov) else {
            completion(false, false); return
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha,
            AVVideoWidthKey: width, AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(input)
        guard writer.startWriting() else { completion(false, false); return }
        writer.startSession(atSourceTime: .zero)

        let startTs = trip.trajectory.first?.ts ?? 0
        let totalDuration = frames.last?.relativeTime ?? 0
        let totalOutputFrames = Int(totalDuration / speedMultiplier * Double(fps))
        let timescale: CMTimeScale = 600

        // 事件按时间排序，配合游标 O(1) 推进
        let sortedEvents = trip.events.sorted { $0.timestamp < $1.timestamp }
        var frameIndex = 0
        var frameCursor = 0
        var eventCursor = 0

        let queue = DispatchQueue(label: "hud.render", qos: .userInitiated)
        input.requestMediaDataWhenReady(on: queue) {
            while input.isReadyForMoreMediaData {
                if self.isCancelled {
                    input.markAsFinished(); writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    DispatchQueue.main.async { completion(false, true) }
                    return
                }
                guard frameIndex < totalOutputFrames else {
                    input.markAsFinished()
                    writer.finishWriting { completion(writer.status == .completed, false) }
                    return
                }
                let outputTime = Double(frameIndex) / Double(self.fps)
                let tripTime = outputTime * speedMultiplier

                // 游标推进到 ≥ tripTime 的第一个下标，O(1) 摊销
                while frameCursor + 1 < frames.count
                    && frames[frameCursor + 1].relativeTime <= tripTime {
                    frameCursor += 1
                }
                let frame: TripFrame
                if frameCursor + 1 < frames.count {
                    let a = frames[frameCursor], b = frames[frameCursor + 1]
                    frame = abs(a.relativeTime - tripTime) <= abs(b.relativeTime - tripTime) ? a : b
                } else {
                    frame = frames[frameCursor]
                }

                // 事件游标同步推进
                while eventCursor < sortedEvents.count
                    && (sortedEvents[eventCursor].timestamp - startTs) < tripTime - speedMultiplier {
                    eventCursor += 1
                }

                if let cgImage = self.renderFrame(frame: frame, allFrames: frames),
                   let buffer = self.imageToPixelBuffer(cgImage) {
                    let ptsTime = CMTimeMake(
                        value: CMTimeValue(frameIndex) * CMTimeValue(timescale) / CMTimeValue(self.fps),
                        timescale: timescale)
                    if !adaptor.append(buffer, withPresentationTime: ptsTime) {
                        // 写入失败，记录但继续（避免单帧错误拖垮整个导出）
                        if let err = writer.error {
                            print("帧 \(frameIndex) 写入失败: \(err.localizedDescription)")
                        }
                    }
                }
                if frameIndex % 30 == 0 {
                    DispatchQueue.main.async {
                        progress(Double(frameIndex) / Double(totalOutputFrames))
                    }
                }
                frameIndex += 1
            }
        }
    }

    private func imageToPixelBuffer(_ image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                            kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buf = buffer else { return nil }
        CVPixelBufferLockBaseAddress(buf, [])
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buf),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
            space: Self.rgbSpace,
            bitmapInfo: Self.bitmapInfo.rawValue
        ) else { CVPixelBufferUnlockBaseAddress(buf, []); return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }
}
