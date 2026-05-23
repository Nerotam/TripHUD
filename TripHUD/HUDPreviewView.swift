import SwiftUI
import AppKit

struct HUDPreviewView: View {
    let frames: [TripFrame]
    let trip: TripJSON?
    let style: HUDStyle
    @Binding var selectedTime: Double?

    var currentFrame: TripFrame? {
        guard let t = selectedTime else { return frames.first }
        return Self.nearestFrame(in: frames, at: t)
    }

    static func nearestFrame(in frames: [TripFrame], at time: Double) -> TripFrame? {
        guard !frames.isEmpty else { return nil }
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].relativeTime < time { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return frames[0] }
        if lo == frames.count { return frames.last }
        let prev = frames[lo - 1], next = frames[lo]
        return abs(prev.relativeTime - time) <= abs(next.relativeTime - time) ? prev : next
    }

    var currentEvent: String? {
        guard let t = selectedTime, let trip = trip else { return nil }
        let startTs = trip.trajectory.first?.ts ?? 0
        return trip.events.first { abs(($0.timestamp - startTs) - t) < 2 }
            .map { $0.type == "bump" ? "颠簸" : "晃动" }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let scale = w / 1920.0

            ZStack {
                Rectangle().fill(Color.black)
                GridBackground()

                if let frame = currentFrame {
                    HUDOverlayView(
                        frame: frame,
                        allFrames: frames,
                        style: style,
                        eventLabel: currentEvent,
                        canvasW: w,
                        canvasH: h,
                        scale: scale
                    )
                }

                if let t = selectedTime {
                    VStack {
                        Spacer()
                        Text(String(format: "%.0f:%02.0f",
                                    t/60, t.truncatingRemainder(dividingBy: 60)))
                            .font(.system(size: max(8, 18 * scale), design: .monospaced))
                            .foregroundStyle(.white.opacity(0.4))
                            .padding(.bottom, max(4, 16 * scale))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .aspectRatio(16.0/9.0, contentMode: .fit)
    }
}

struct GridBackground: View {
    var body: some View {
        Canvas { ctx, size in
            let step = 40.0
            ctx.stroke(Path { p in
                var x = 0.0
                while x <= size.width {
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y = 0.0
                while y <= size.height {
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
            }, with: .color(.white.opacity(0.04)), lineWidth: 0.5)
        }
    }
}

struct HUDOverlayView: View {
    let frame: TripFrame
    let allFrames: [TripFrame]
    let style: HUDStyle
    let eventLabel: String?
    let canvasW: Double
    let canvasH: Double
    let scale: Double

    var body: some View {
        ZStack {
            if style.gMeter.show {
                GMeterPreview(
                    frame: frame, style: style.gMeter,
                    cx: style.gMeter.positionX * canvasW,
                    cy: style.gMeter.positionY * canvasH,
                    radius: canvasH * 0.15 * style.gMeter.scale
                )
            }
            if style.speedo.show {
                SpeedoPreview(
                    frame: frame, style: style.speedo,
                    cx: style.speedo.positionX * canvasW,
                    cy: style.speedo.positionY * canvasH,
                    radius: canvasH * 0.18 * style.speedo.scale,
                    canvasW: canvasW, canvasH: canvasH
                )
            }
            if style.accelBar.show {
                AccelBarPreview(
                    frame: frame, style: style.accelBar,
                    cx: style.accelBar.positionX * canvasW,
                    cy: style.accelBar.positionY * canvasH,
                    armLen: canvasW * 0.10 * style.accelBar.scale,
                    thickness: canvasH * 0.022 * style.accelBar.scale
                )
            }
            if style.gLabel.show {
                GLabelPreview(
                    frame: frame, style: style.gLabel,
                    cx: style.gLabel.positionX * canvasW,
                    cy: style.gLabel.positionY * canvasH,
                    containerH: canvasH
                )
            }
            if style.timer.show {
                TimerPreview(
                    frame: frame, style: style.timer,
                    cx: style.timer.positionX * canvasW,
                    cy: style.timer.positionY * canvasH,
                    containerH: canvasH
                )
            }
            if style.accelGraph.show {
                AccelGraphPreview(
                    frame: frame, allFrames: allFrames,
                    style: style.accelGraph,
                    cx: style.accelGraph.positionX * canvasW,
                    cy: style.accelGraph.positionY * canvasH,
                    w: style.accelGraph.width * canvasW,
                    h: style.accelGraph.height * canvasH
                )
            }
        }
        .frame(width: canvasW, height: canvasH)
    }
}

// MARK: - G 雷达盘（瞄准镜风格）

struct GMeterPreview: View {
    let frame: TripFrame
    let style: GMeterStyle
    let cx, cy, radius: Double

    var body: some View {
        Canvas { ctx, _ in
            let inComfort = style.showComfortZone && frame.gForce <= style.comfortZoneG

            // 1. 舒适区
            if style.showComfortZone {
                let cr = radius * (style.comfortZoneG / style.maxG)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: cx-cr, y: cy-cr, width: cr*2, height: cr*2)),
                    with: .color(Color(style.comfortZoneColor).opacity(
                        inComfort ? style.comfortZoneAlpha : style.comfortZoneAlpha * 0.3))
                )
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: cx-cr, y: cy-cr, width: cr*2, height: cr*2)),
                    with: .color(Color(style.comfortZoneColor).opacity(inComfort ? 0.55 : 0.2)),
                    lineWidth: 1
                )
            }

            // 2. 外环
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx-radius, y: cy-radius,
                                       width: radius*2, height: radius*2)),
                with: .color(Color(style.ringColor).opacity(style.ringAlpha)),
                lineWidth: 1.5
            )

            // 3. 4 方向边缘刻度（去掉穿心十字给 needle 让位）
            let tickInset = radius * 0.88
            let tickOuter = radius * 1.0
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                var tick = Path()
                tick.move(to: CGPoint(x: cx + dx * tickInset, y: cy + dy * tickInset))
                tick.addLine(to: CGPoint(x: cx + dx * tickOuter, y: cy + dy * tickOuter))
                ctx.stroke(tick,
                           with: .color(Color(style.ringColor).opacity(style.ringAlpha * 0.85)),
                           lineWidth: 2)
            }
            // 对角短刻度
            let diagR = 0.7071
            for (dx, dy) in [(diagR, diagR), (-diagR, diagR), (diagR, -diagR), (-diagR, -diagR)] {
                var tick = Path()
                tick.move(to: CGPoint(x: cx + dx * radius * 0.92, y: cy + dy * radius * 0.92))
                tick.addLine(to: CGPoint(x: cx + dx * radius * 1.0, y: cy + dy * radius * 1.0))
                ctx.stroke(tick,
                           with: .color(Color(style.ringColor).opacity(style.ringAlpha * 0.35)),
                           lineWidth: 1)
            }

            // 4. G 向量指针
            let clampLat = max(-style.maxG, min(style.maxG, frame.lateralG))
            let clampLon = max(-style.maxG, min(style.maxG, frame.longitudinalG))
            let tipX = cx + (clampLat / style.maxG) * radius * 0.92
            let tipY = cy - (clampLon / style.maxG) * radius * 0.92
            let needleColor = inComfort
                ? Color(style.comfortZoneColor) : Color(style.dotColor)
            let needleWidth = radius * 0.035 * style.dotSize
            let dx = tipX - cx, dy = tipY - cy
            let length = sqrt(dx*dx + dy*dy)

            // 针身柔晕
            var halo = Path()
            halo.move(to: CGPoint(x: cx, y: cy))
            halo.addLine(to: CGPoint(x: tipX, y: tipY))
            ctx.stroke(halo,
                       with: .color(needleColor.opacity(0.2)),
                       style: StrokeStyle(lineWidth: needleWidth * 2.8, lineCap: .round))

            // 针身实线
            var stem = Path()
            stem.move(to: CGPoint(x: cx, y: cy))
            stem.addLine(to: CGPoint(x: tipX, y: tipY))
            ctx.stroke(stem,
                       with: .color(needleColor),
                       style: StrokeStyle(lineWidth: needleWidth, lineCap: .round))

            // 箭头
            if length > radius * 0.08 {
                let ux = dx / length, uy = dy / length
                let px = -uy, py = ux
                let tipSize = radius * 0.085 * style.dotSize
                let halfW = tipSize * 0.55
                let baseX = tipX - ux * tipSize
                let baseY = tipY - uy * tipSize
                var arrow = Path()
                arrow.move(to: CGPoint(x: tipX, y: tipY))
                arrow.addLine(to: CGPoint(x: baseX + px * halfW, y: baseY + py * halfW))
                arrow.addLine(to: CGPoint(x: baseX - px * halfW, y: baseY - py * halfW))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(needleColor))
            }

            // 中心 hub
            let hubR = radius * 0.055 * style.dotSize
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - hubR*1.3, y: cy - hubR*1.3,
                                       width: hubR*2.6, height: hubR*2.6)),
                with: .color(.black.opacity(0.5)),
                lineWidth: hubR * 0.4
            )
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - hubR, y: cy - hubR,
                                       width: hubR*2, height: hubR*2)),
                with: .color(needleColor)
            )
            let hiR = hubR * 0.4
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - hiR - hubR*0.15,
                                       y: cy - hiR - hubR*0.15,
                                       width: hiR*2, height: hiR*2)),
                with: .color(.white.opacity(0.75))
            )
        }
    }
}

// MARK: - 圆形速度仪表（270° 弧）

struct SpeedoPreview: View {
    let frame: TripFrame
    let style: SpeedoStyle
    let cx, cy, radius: Double
    let canvasW: Double
    let canvasH: Double

    var body: some View {
        let r = radius * 0.78
        let strokeW = CGFloat(r * style.strokeWidthRatio)
        let ratio = min(frame.speed, style.maxSpeed) / style.maxSpeed

        Canvas { ctx, _ in
            // 270° 弧：SwiftUI Canvas 的 Path.addArc 与 CGContext 同源；
            // y 向下，使用 clockwise: false 视觉为顺时针经过顶部
            let center = CGPoint(x: cx, y: cy)
            let startAngle = Angle.degrees(135)
            let endAngle = Angle.degrees(45)

            // 1. 轨道
            var trackPath = Path()
            trackPath.addArc(center: center, radius: r,
                             startAngle: startAngle, endAngle: endAngle,
                             clockwise: false)
            ctx.stroke(trackPath,
                       with: .color(Color(style.trackColor).opacity(0.15)),
                       style: StrokeStyle(lineWidth: strokeW, lineCap: .round))

            // 2. 速度弧（trim 控制百分比）
            if ratio > 0 {
                let arcPath = trackPath.trimmedPath(from: 0, to: ratio)
                let gradient = Gradient(stops: [
                    .init(color: Color(style.arcColor).opacity(0.35), location: 0.0),
                    .init(color: Color(style.arcColor).opacity(0.85), location: 0.55),
                    .init(color: Color(style.arcColor),               location: 1.0),
                ])
                ctx.stroke(arcPath,
                           with: .linearGradient(
                               gradient,
                               startPoint: CGPoint(x: cx - r * 0.7, y: cy + r * 0.7),
                               endPoint:   CGPoint(x: cx + r * 0.7, y: cy + r * 0.7)),
                           style: StrokeStyle(lineWidth: strokeW, lineCap: .round))
            }

            // 3. 刻度
            for i in 0...4 {
                let frac = Double(i) / 4.0
                let angle = .pi * 0.75 + .pi * 1.5 * frac
                let isMajor = (i == 0 || i == 4 || i == 2)
                let outR = r + Double(strokeW) * (isMajor ? 0.95 : 0.8)
                let inR  = r + Double(strokeW) * 0.55
                let cosA = cos(angle), sinA = sin(angle)
                var tick = Path()
                tick.move(to: CGPoint(x: cx + cosA * inR,  y: cy + sinA * inR))
                tick.addLine(to: CGPoint(x: cx + cosA * outR, y: cy + sinA * outR))
                ctx.stroke(tick,
                           with: .color(Color(style.trackColor).opacity(isMajor ? 0.55 : 0.3)),
                           lineWidth: isMajor ? 1.6 : 1.0)
            }
        }
        .overlay(
            VStack(spacing: 0) {
                Text(String(format: "%.0f", frame.speed))
                    .font(.system(size: CGFloat(r * 0.7),
                                  weight: .bold, design: .rounded))
                    .foregroundStyle(Color(style.numberColor))
                    .monospacedDigit()
                Text("KM/H")
                    .font(.system(size: CGFloat(r * 0.16),
                                  weight: .semibold, design: .monospaced))
                    .tracking(CGFloat(r * 0.04))
                    .foregroundStyle(Color(style.unitColor).opacity(0.65))
                    .padding(.top, CGFloat(r * 0.05))
            }
            .position(x: cx, y: cy)
        )
    }
}

// MARK: - 双向加速度条（两条横向 bar + 方向标签 + 数值）

struct AccelBarPreview: View {
    let frame: TripFrame
    let style: AccelBarStyle
    let cx, cy, armLen, thickness: Double

    var body: some View {
        Canvas { ctx, _ in
            let halfW = armLen
            let barH = thickness
            let gap = barH * 1.8 * style.barGap
            let cornerR = barH / 2
            let clampLon = max(-style.maxG, min(style.maxG, frame.longitudinalG))
            let clampLat = max(-style.maxG, min(style.maxG, frame.lateralG))

            let labelFont = Font.system(size: CGFloat(barH * 0.75),
                                        weight: .semibold,
                                        design: .monospaced)
            let valFont = Font.system(size: CGFloat(barH * 0.75),
                                      weight: .semibold,
                                      design: .monospaced)
                .monospacedDigit()
            let labelColor = Color.white.opacity(0.85)

            func resolved(_ s: String, font: Font, color: Color) -> GraphicsContext.ResolvedText {
                ctx.resolve(Text(s).font(font).foregroundStyle(color))
            }

            func drawText(_ s: String, font: Font, color: Color,
                          rightX: CGFloat? = nil, leftX: CGFloat? = nil,
                          centerY: CGFloat) {
                let r = resolved(s, font: font, color: color)
                let size = r.measure(in: CGSize(width: 500, height: 100))
                let x = rightX != nil ? rightX! - size.width : (leftX ?? 0)
                ctx.draw(r, in: CGRect(x: x, y: centerY - size.height/2,
                                       width: size.width, height: size.height))
            }

            func drawRow(value: Double, y: Double, color: Color,
                         leftLabel: String, rightLabel: String) {
                let trackRect = CGRect(x: cx - halfW, y: y - barH/2,
                                       width: halfW * 2, height: barH)
                ctx.fill(Path(roundedRect: trackRect, cornerRadius: cornerR),
                         with: .color(Color(style.trackColor).opacity(style.trackAlpha)))

                let fillLen = halfW * (abs(value) / style.maxG)
                if fillLen > 0 {
                    let fillRect = value >= 0
                        ? CGRect(x: cx, y: y - barH/2, width: fillLen, height: barH)
                        : CGRect(x: cx - fillLen, y: y - barH/2,
                                 width: fillLen, height: barH)
                    ctx.fill(Path(roundedRect: fillRect, cornerRadius: cornerR),
                             with: .color(color))
                }

                let centerW = max(2.0, barH * 0.1)
                ctx.fill(
                    Path(CGRect(x: cx - centerW/2, y: y - barH * 0.65,
                                width: centerW, height: barH * 1.3)),
                    with: .color(.white.opacity(0.75))
                )

                let pad = barH * 0.45
                drawText(leftLabel, font: labelFont, color: labelColor,
                         rightX: CGFloat(cx - halfW) - pad,
                         centerY: CGFloat(y))
                drawText(rightLabel, font: labelFont, color: labelColor,
                         leftX: CGFloat(cx + halfW) + pad,
                         centerY: CGFloat(y))

                let rLabel = resolved(rightLabel, font: labelFont, color: labelColor)
                let rW = rLabel.measure(in: CGSize(width: 500, height: 100)).width
                let sign = value >= 0 ? "+" : "−"
                let valStr = String(format: "\(sign)%.2fg", abs(value))
                drawText(valStr, font: valFont, color: color,
                         leftX: CGFloat(cx + halfW) + pad + rW + pad * 1.2,
                         centerY: CGFloat(y))
            }

            // SwiftUI Canvas: y 轴向下，所以"上层"(纵向) y 更小，"下层"(横向) y 更大
            drawRow(value: clampLon, y: cy - gap/2,
                    color: Color(style.longitudinalColor),
                    leftLabel: "刹", rightLabel: "加")
            drawRow(value: clampLat, y: cy + gap/2,
                    color: Color(style.lateralColor),
                    leftLabel: "左", rightLabel: "右")
        }
    }
}

// MARK: - G值数字标签

struct GLabelPreview: View {
    let frame: TripFrame
    let style: GLabelStyle
    let cx, cy, containerH: Double

    var body: some View {
        Text(String(format: "%.2f g", frame.gForce))
            .font(.system(size: CGFloat(containerH * 0.065 * style.fontSize),
                          weight: .bold, design: .monospaced))
            .foregroundStyle(Color(style.color).opacity(style.alpha))
            .position(x: cx, y: cy)
    }
}

// MARK: - 时间标签

struct TimerPreview: View {
    let frame: TripFrame
    let style: TimerStyle
    let cx, cy, containerH: Double

    var timeString: String {
        let total = Int(frame.relativeTime)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    var body: some View {
        Text(timeString)
            .font(.system(size: CGFloat(containerH * 0.04 * style.fontSize),
                          weight: .semibold, design: .monospaced))
            .foregroundStyle(Color(style.color).opacity(style.alpha))
            .position(x: cx, y: cy)
    }
}

// MARK: - 加速度趋势图

struct AccelGraphPreview: View {
    let frame: TripFrame
    let allFrames: [TripFrame]
    let style: AccelGraphStyle
    let cx, cy, w, h: Double

    var historyFrames: ArraySlice<TripFrame> {
        let startTime = frame.relativeTime - style.historySeconds
        // allFrames 严格递增，二分截区间
        var lo = 0, hi = allFrames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if allFrames[mid].relativeTime < startTime { lo = mid + 1 } else { hi = mid }
        }
        var rLo = 0, rHi = allFrames.count
        while rLo < rHi {
            let mid = (rLo + rHi) / 2
            if allFrames[mid].relativeTime < frame.relativeTime { rLo = mid + 1 } else { rHi = mid }
        }
        if rLo < allFrames.count && allFrames[rLo].relativeTime <= frame.relativeTime { rLo += 1 }
        return allFrames[lo..<rLo]
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: h * 0.12)
                .fill(Color.black.opacity(style.backgroundAlpha))
            RoundedRectangle(cornerRadius: h * 0.12)
                .stroke(Color.white.opacity(0.15), lineWidth: 1)

            Canvas { ctx, size in
                let legendH = size.height * 0.22
                let padX    = size.width  * 0.02
                let drawX   = padX
                let drawY   = size.height * 0.04
                let drawW   = size.width  - padX * 2
                let drawH   = size.height - drawY - legendH
                let zeroY   = drawY + drawH / 2

                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: drawX, y: zeroY))
                    p.addLine(to: CGPoint(x: drawX + drawW, y: zeroY))
                }, with: .color(.white.opacity(0.15)), lineWidth: 1)

                for yFrac in [0.0, 1.0] {
                    let y = drawY + drawH * yFrac
                    ctx.stroke(Path { p in
                        p.move(to: CGPoint(x: drawX, y: y))
                        p.addLine(to: CGPoint(x: drawX + drawW, y: y))
                    }, with: .color(.white.opacity(0.06)), lineWidth: 0.5)
                }

                let frames = historyFrames
                guard frames.count >= 2 else { return }
                let startTime = frame.relativeTime - style.historySeconds

                func xPos(_ t: Double) -> Double {
                    drawX + (t - startTime) / style.historySeconds * drawW
                }
                func yPos(_ g: Double) -> Double {
                    let c = max(-style.maxG, min(style.maxG, g))
                    return drawY + drawH/2 - (c / style.maxG) * (drawH/2)
                }

                guard let firstF = frames.first, let lastF = frames.last else { return }

                var latFill = Path()
                latFill.move(to: CGPoint(x: xPos(firstF.relativeTime), y: zeroY))
                for f in frames {
                    latFill.addLine(to: CGPoint(x: xPos(f.relativeTime), y: yPos(f.lateralG)))
                }
                latFill.addLine(to: CGPoint(x: xPos(lastF.relativeTime), y: zeroY))
                latFill.closeSubpath()
                ctx.fill(latFill, with: .color(Color(style.lateralColor).opacity(0.08)))

                var lonFill = Path()
                lonFill.move(to: CGPoint(x: xPos(firstF.relativeTime), y: zeroY))
                for f in frames {
                    lonFill.addLine(to: CGPoint(x: xPos(f.relativeTime), y: yPos(f.longitudinalG)))
                }
                lonFill.addLine(to: CGPoint(x: xPos(lastF.relativeTime), y: zeroY))
                lonFill.closeSubpath()
                ctx.fill(lonFill, with: .color(Color(style.longitudinalColor).opacity(0.08)))

                var latPath = Path()
                var first = true
                for f in frames {
                    let pt = CGPoint(x: xPos(f.relativeTime), y: yPos(f.lateralG))
                    if first { latPath.move(to: pt); first = false } else { latPath.addLine(to: pt) }
                }
                ctx.stroke(latPath,
                           with: .color(Color(style.lateralColor).opacity(0.95)),
                           style: StrokeStyle(lineWidth: CGFloat(style.lineWidth),
                                              lineCap: .round, lineJoin: .round))

                var lonPath = Path()
                first = true
                for f in frames {
                    let pt = CGPoint(x: xPos(f.relativeTime), y: yPos(f.longitudinalG))
                    if first { lonPath.move(to: pt); first = false } else { lonPath.addLine(to: pt) }
                }
                ctx.stroke(lonPath,
                           with: .color(Color(style.longitudinalColor).opacity(0.95)),
                           style: StrokeStyle(lineWidth: CGFloat(style.lineWidth),
                                              lineCap: .round, lineJoin: .round))

                let nowX = xPos(frame.relativeTime)
                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: nowX, y: drawY))
                    p.addLine(to: CGPoint(x: nowX, y: drawY + drawH))
                }, with: .color(.white.opacity(0.35)), lineWidth: 1.5)

                let dotR = size.height * 0.04
                let latNow = yPos(frames.last?.lateralG ?? 0)
                let lonNow = yPos(frames.last?.longitudinalG ?? 0)
                ctx.fill(Path(ellipseIn: CGRect(x: nowX-dotR, y: latNow-dotR,
                                                width: dotR*2, height: dotR*2)),
                         with: .color(Color(style.lateralColor)))
                ctx.fill(Path(ellipseIn: CGRect(x: nowX-dotR, y: lonNow-dotR,
                                                width: dotR*2, height: dotR*2)),
                         with: .color(Color(style.longitudinalColor)))
            }
            .clipShape(RoundedRectangle(cornerRadius: h * 0.10))

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(style.lateralColor))
                        .frame(width: 18, height: CGFloat(style.lineWidth + 1))
                    Text("横向G")
                        .font(.system(size: max(10, CGFloat(h * 0.1)), weight: .medium))
                        .foregroundStyle(Color(style.lateralColor).opacity(0.9))
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(style.longitudinalColor))
                        .frame(width: 18, height: CGFloat(style.lineWidth + 1))
                    Text("纵向G")
                        .font(.system(size: max(10, CGFloat(h * 0.1)), weight: .medium))
                        .foregroundStyle(Color(style.longitudinalColor).opacity(0.9))
                }
            }
            .padding(.leading, CGFloat(w * 0.04))
            .padding(.bottom, CGFloat(h * 0.06))
        }
        .frame(width: CGFloat(w), height: CGFloat(h))
        .position(x: cx, y: cy)
    }
}
