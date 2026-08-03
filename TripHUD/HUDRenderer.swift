import Foundation
import CoreGraphics
import AppKit
import AVFoundation

enum HUDVideoCodec: CaseIterable, Sendable {
    case hevcWithAlpha
    case proRes4444

    var avCodecType: AVVideoCodecType {
        switch self {
        case .hevcWithAlpha: return .hevcWithAlpha
        case .proRes4444: return .proRes4444
        }
    }
}

class HUDRenderer {

    private final class TextRun: NSObject {
        let line: CTLine
        let bounds: CGRect

        init(_ attributedString: NSAttributedString) {
            line = CTLineCreateWithAttributedString(attributedString)
            bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        }
    }

    let fps: Int
    let width: Int
    let height: Int
    let style: HUDStyle
    let codec: HUDVideoCodec
    private let cancellationLock = NSLock()
    private var cancellationRequested = false

    private static let rgbSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGBitmapInfo(rawValue:
        CGImageAlphaInfo.premultipliedFirst.rawValue |
        CGBitmapInfo.byteOrder32Little.rawValue)

    private let speedNumberFont: NSFont
    private let speedUnitRun: TextRun
    private let speedGradient: CGGradient?
    private let speedArcPath: CGPath
    private let accelValueFont: NSFont
    private let accelLabelRuns: [String: TextRun]
    private let gLabelFont: NSFont
    private let timerFont: NSFont
    private let graphLabelRuns: [TextRun]
    private let gMeterValueFont: NSFont
    private let gMeterDotGradient: CGGradient?
    private let gMeterComfortGradient: CGGradient?

    // NSCache 本身线程安全；限制条目数，避免长行程不断积累文本对象。
    private let speedNumberRuns = NSCache<NSString, TextRun>()
    private let lateralValueRuns = NSCache<NSString, TextRun>()
    private let longitudinalValueRuns = NSCache<NSString, TextRun>()
    private let gLabelRuns = NSCache<NSString, TextRun>()
    private let timerRuns = NSCache<NSString, TextRun>()
    private let gMeterValueRuns = NSCache<NSString, TextRun>()

    /// frames 按 relativeTime 严格递增：二分定位 ≥ time 的第一个下标
    static func lowerBound(_ frames: [TripFrame], time: Double) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].relativeTime < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    init(width: Int = 1920, height: Int = 1080, fps: Int = 30,
         style: HUDStyle = .default,
         codec: HUDVideoCodec = .hevcWithAlpha) {
        self.width = width
        self.height = height
        self.fps = fps
        self.style = style
        self.codec = codec

        let gMeterRadius = Double(height) * 0.15 * style.gMeter.scale
        gMeterValueFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(gMeterRadius * 0.27 * style.gMeter.valueSize),
            weight: .bold)
        func glowGradient(_ color: NSColor) -> CGGradient? {
            CGGradient(
                colorsSpace: Self.rgbSpace,
                colors: [
                    color.withAlphaComponent(0.38).cgColor,
                    color.withAlphaComponent(0.10).cgColor,
                    color.withAlphaComponent(0).cgColor
                ] as CFArray,
                locations: [0, 0.48, 1])
        }
        gMeterDotGradient = glowGradient(style.gMeter.dotColor)
        gMeterComfortGradient = glowGradient(style.gMeter.comfortZoneColor)

        let speedRadius = Double(height) * 0.18 * style.speedo.scale
        let speedR = speedRadius * 0.78
        speedNumberFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(speedR * 0.7), weight: .bold)
        let unitFont = NSFont.monospacedSystemFont(
            ofSize: CGFloat(speedR * 0.16), weight: .semibold)
        speedUnitRun = TextRun(NSMutableAttributedString(
            string: "KM/H",
            attributes: [
                .font: unitFont,
                .foregroundColor: style.speedo.unitColor.withAlphaComponent(0.65),
                .kern: CGFloat(speedR * 0.025)
            ]))
        speedGradient = CGGradient(
            colorsSpace: Self.rgbSpace,
            colors: [
                style.speedo.arcColor.withAlphaComponent(0.35).cgColor,
                style.speedo.arcColor.withAlphaComponent(0.85).cgColor,
                style.speedo.arcColor.cgColor
            ] as CFArray,
            locations: [0.0, 0.55, 1.0])
        let speedCenter = CGPoint(
            x: style.speedo.positionX * Double(width),
            y: (1.0 - style.speedo.positionY) * Double(height))
        let arc = CGMutablePath()
        arc.addArc(center: speedCenter, radius: CGFloat(speedR),
                   startAngle: .pi * 1.25, endAngle: -.pi * 0.25,
                   clockwise: true)
        speedArcPath = arc

        let barHeight = Double(height) * 0.022 * style.accelBar.scale
        let fixedAccelLabelFont = NSFont.monospacedSystemFont(
            ofSize: CGFloat(barHeight * 0.75), weight: .semibold)
        accelValueFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(barHeight * 0.75), weight: .semibold)
        let labelColor = NSColor.white.withAlphaComponent(0.85)
        accelLabelRuns = Dictionary(uniqueKeysWithValues: ["刹", "加", "左", "右"].map {
            ($0, TextRun(NSAttributedString(
                string: $0,
                attributes: [.font: fixedAccelLabelFont, .foregroundColor: labelColor])))
        })

        gLabelFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(Double(height) * 0.065 * style.gLabel.fontSize),
            weight: .bold)
        timerFont = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(Double(height) * 0.04 * style.timer.fontSize),
            weight: .semibold)
        let graphHeight = style.accelGraph.height * Double(height)
        let graphFont = NSFont.systemFont(
            ofSize: CGFloat(graphHeight * 0.13), weight: .medium)
        graphLabelRuns = [
            TextRun(NSAttributedString(
                string: "横向G",
                attributes: [
                    .font: graphFont,
                    .foregroundColor: style.accelGraph.lateralColor.withAlphaComponent(0.85)
                ])),
            TextRun(NSAttributedString(
                string: "纵向G",
                attributes: [
                    .font: graphFont,
                    .foregroundColor: style.accelGraph.longitudinalColor.withAlphaComponent(0.85)
                ]))
        ]

        speedNumberRuns.countLimit = 256
        lateralValueRuns.countLimit = 512
        longitudinalValueRuns.countLimit = 512
        gLabelRuns.countLimit = 512
        timerRuns.countLimit = 180
        gMeterValueRuns.countLimit = 512
    }

    private func cachedText(_ string: String, font: NSFont, color: NSColor,
                            cache: NSCache<NSString, TextRun>) -> TextRun {
        let key = string as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let run = TextRun(NSAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: color]))
        cache.setObject(run, forKey: key)
        return run
    }

    func cancel() {
        cancellationLock.lock()
        cancellationRequested = true
        cancellationLock.unlock()
    }

    private func resetCancellation() {
        cancellationLock.lock()
        cancellationRequested = false
        cancellationLock.unlock()
    }

    private func shouldCancel() -> Bool {
        cancellationLock.lock()
        defer { cancellationLock.unlock() }
        return cancellationRequested
    }

    // MARK: - 主渲染入口

    func renderFrame(frame: TripFrame, allFrames: [TripFrame] = [],
                     recordingStartSeconds: Double? = nil) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: Self.rgbSpace,
            bitmapInfo: Self.bitmapInfo.rawValue
        ) else { return nil }

        drawHUD(ctx: ctx, frame: frame, allFrames: allFrames,
                recordingStartSeconds: recordingStartSeconds)
        return ctx.makeImage()
    }

    /// 直接绘制到编码器提供的 PixelBuffer，避免创建 CGImage 后再整帧复制。
    private func renderFrame(frame: TripFrame, allFrames: [TripFrame],
                             recordingStartSeconds: Double?,
                             into pixelBuffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(pixelBuffer) == width,
              CVPixelBufferGetHeight(pixelBuffer) == height,
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let ctx = CGContext(
                data: baseAddress, width: width, height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: Self.rgbSpace,
                bitmapInfo: Self.bitmapInfo.rawValue
              ) else { return false }

        drawHUD(ctx: ctx, frame: frame, allFrames: allFrames,
                recordingStartSeconds: recordingStartSeconds)
        return true
    }

    private func drawHUD(ctx: CGContext, frame: TripFrame,
                         allFrames: [TripFrame],
                         recordingStartSeconds: Double?) {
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
            drawTimer(ctx: ctx, frame: frame, recordingStartSeconds: recordingStartSeconds,
                      cx: cx, cy: cy, st: style.timer)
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

    }

    // MARK: - G 雷达盘（同心圆 + 发光光点）

    private func drawGMeter(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, radius: Double,
                             st: GMeterStyle) {
        if st.backgroundAlpha > 0 {
            ctx.setFillColor(NSColor.black.withAlphaComponent(st.backgroundAlpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx-radius, y: cy-radius,
                                       width: radius*2, height: radius*2))
        }

        let innerLineWidth = max(1.25, radius * 0.012)

        // 完整十字坐标线
        ctx.setStrokeColor(st.ringColor.withAlphaComponent(st.ringAlpha * 0.55).cgColor)
        ctx.setLineWidth(innerLineWidth)
        ctx.move(to: CGPoint(x: cx-radius, y: cy))
        ctx.addLine(to: CGPoint(x: cx+radius, y: cy))
        ctx.move(to: CGPoint(x: cx, y: cy-radius))
        ctx.addLine(to: CGPoint(x: cx, y: cy+radius))
        ctx.strokePath()

        // 外环最亮，两层内环逐级变淡
        let rings: [(Double, Double, Double)] = [
            (1.0, 1.0, 1.65),
            (2.0 / 3.0, 0.60, 1.0),
            (1.0 / 3.0, 0.42, 1.0)
        ]
        for (ratio, alpha, widthScale) in rings {
            let r = radius * ratio
            ctx.setStrokeColor(st.ringColor.withAlphaComponent(st.ringAlpha * alpha).cgColor)
            ctx.setLineWidth(innerLineWidth * widthScale)
            ctx.strokeEllipse(in: CGRect(x: cx-r, y: cy-r, width: r*2, height: r*2))
        }

        // G 光点：绿色柔光 + 绿色边缘 + 白色核心
        let lateral = max(-st.maxG, min(st.maxG, frame.lateralG))
        let longitudinal = max(-st.maxG, min(st.maxG, frame.longitudinalG))
        let dotX = cx + (lateral / st.maxG) * radius * 0.92
        let dotY = cy - (longitudinal / st.maxG) * radius * 0.92
        let inComfort = st.showComfortZone && frame.gForce <= st.comfortZoneG
        let dotColor = inComfort ? st.comfortZoneColor : st.dotColor
        let dotRadius = radius * 0.09 * st.dotSize
        let haloRadius = dotRadius * 1.9
        let glowGradient = inComfort ? gMeterComfortGradient : gMeterDotGradient
        if let gradient = glowGradient {
            ctx.drawRadialGradient(
                gradient,
                startCenter: CGPoint(x: dotX, y: dotY), startRadius: 0,
                endCenter: CGPoint(x: dotX, y: dotY), endRadius: haloRadius,
                options: [])
        }
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: dotX-dotRadius, y: dotY-dotRadius,
                                   width: dotRadius*2, height: dotRadius*2))
        let coreRadius = dotRadius * 0.68
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: dotX-coreRadius, y: dotY-coreRadius,
                                   width: coreRadius*2, height: coreRadius*2))

        if st.showValue {
            let run = cachedText(String(format: "%.2f g", frame.gForce),
                                 font: gMeterValueFont,
                                 color: st.valueColor,
                                 cache: gMeterValueRuns)
            let labelY = cy - radius * 1.68
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: CGFloat(cx) - run.bounds.width/2,
                            y: CGFloat(labelY) - run.bounds.height/2)
            CTLineDraw(run.line, ctx); ctx.restoreGState()
        }
    }

    // MARK: - 圆形速度仪表（270° 弧，gap 在底部）

    private func drawSpeedo(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, radius: Double,
                             st: SpeedoStyle) {
        let r = radius * 0.78
        let strokeW = CGFloat(r * st.strokeWidthRatio)
        let ratio = min(frame.speed, st.maxSpeed) / st.maxSpeed

        // Core Graphics 是 y-up 坐标：从左下(225°)顺时针经过顶部到右下(-45°)，
        // 因而 90° 缺口稳定地位于仪表底部。
        let startAngle: CGFloat = .pi * 1.25

        // 1. 轨道
        ctx.saveGState()
        ctx.setStrokeColor(st.trackColor.withAlphaComponent(0.15).cgColor)
        ctx.setLineWidth(strokeW)
        ctx.setLineCap(.round)
        ctx.addPath(speedArcPath)
        ctx.strokePath()
        ctx.restoreGState()

        // 2. 速度弧：直接构造当前比例的连续路径。不要使用 line-dash 裁剪，
        // 否则跨越角度边界时 Core Graphics 可能把圆弧拆成两个孤立色块。
        if ratio > 0 {
            let progressPath = CGMutablePath()
            let endAngle = startAngle - .pi * 1.5 * CGFloat(ratio)
            progressPath.addArc(
                center: CGPoint(x: cx, y: cy),
                radius: CGFloat(r),
                startAngle: startAngle,
                endAngle: endAngle,
                clockwise: true
            )

            ctx.saveGState()
            ctx.setLineWidth(strokeW)
            ctx.setLineCap(.round)
            ctx.addPath(progressPath)
            ctx.replacePathWithStrokedPath()
            ctx.clip()

            if let g = speedGradient {
                ctx.drawLinearGradient(g,
                    start: CGPoint(x: cx - r, y: cy),
                    end:   CGPoint(x: cx + r, y: cy),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }

        // 3. 刻度（5 段，外侧短线）
        ctx.saveGState()
        ctx.setLineCap(.butt)
        for i in 0...4 {
            let frac = CGFloat(i) / 4.0
            let angle = startAngle - .pi * 1.5 * frac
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
        let numRun = cachedText(String(format: "%.0f", frame.speed),
                                font: speedNumberFont,
                                color: st.numberColor,
                                cache: speedNumberRuns)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - numRun.bounds.width / 2,
                        y: CGFloat(cy) - numRun.bounds.height * 0.25)
        CTLineDraw(numRun.line, ctx); ctx.restoreGState()

        // 5. 单位标签（数字下方）
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - speedUnitRun.bounds.width / 2,
                        y: CGFloat(cy) - r * 0.55)
        CTLineDraw(speedUnitRun.line, ctx); ctx.restoreGState()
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

        func drawText(_ run: TextRun,
                      x: CGFloat, centerY: CGFloat) {
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: x, y: centerY - run.bounds.height * 0.35)
            CTLineDraw(run.line, ctx); ctx.restoreGState()
        }

        func drawRow(value: Double, y: Double, color: NSColor,
                     leftLabel: String, rightLabel: String,
                     valueCache: NSCache<NSString, TextRun>) {
            let displayValue = abs(value) < 0.005 ? 0 : value
            // 轨道
            let trackRect = CGRect(x: cx - halfW, y: y - barH/2,
                                   width: halfW * 2, height: barH)
            ctx.setFillColor(st.trackColor.withAlphaComponent(st.trackAlpha).cgColor)
            ctx.addPath(CGPath(roundedRect: trackRect, cornerWidth: cornerR,
                               cornerHeight: cornerR, transform: nil))
            ctx.fillPath()

            // 双向填充
            let fillLen = halfW * (abs(displayValue) / st.maxG)
            if fillLen > 0 {
                let fillRect = displayValue >= 0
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
            guard let leftRun = accelLabelRuns[leftLabel],
                  let rightRun = accelLabelRuns[rightLabel] else { return }
            drawText(leftRun,
                     x: CGFloat(cx - halfW) - pad - leftRun.bounds.width,
                     centerY: CGFloat(y))
            drawText(rightRun, x: CGFloat(cx + halfW) + pad,
                     centerY: CGFloat(y))
            let sign = displayValue >= 0 ? "+" : "−"
            let valStr = String(format: "\(sign)%.2fg", abs(displayValue))
            let valueRun = cachedText(valStr, font: accelValueFont,
                                      color: color, cache: valueCache)
            drawText(valueRun,
                     x: CGFloat(cx + halfW) + pad + rightRun.bounds.width + pad * 1.2,
                     centerY: CGFloat(y))
        }

        // 纵向（forward/back）放上层；横向（left/right）放下层
        drawRow(value: lonG, y: cy + gap/2,
                color: st.longitudinalColor,
                leftLabel: "刹", rightLabel: "加",
                valueCache: longitudinalValueRuns)
        drawRow(value: latG, y: cy - gap/2,
                color: st.lateralColor,
                leftLabel: "左", rightLabel: "右",
                valueCache: lateralValueRuns)
    }

    // MARK: - G值数字标签

    private func drawGLabel(ctx: CGContext, frame: TripFrame,
                             cx: Double, cy: Double, st: GLabelStyle) {
        let run = cachedText(String(format: "%.2f g", frame.gForce),
                             font: gLabelFont,
                             color: st.color.withAlphaComponent(st.alpha),
                             cache: gLabelRuns)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - run.bounds.width/2,
                        y: CGFloat(cy) - run.bounds.height/2)
        CTLineDraw(run.line, ctx); ctx.restoreGState()
    }

    // MARK: - 时间标签

    private func drawTimer(ctx: CGContext, frame: TripFrame,
                            recordingStartSeconds: Double?,
                            cx: Double, cy: Double, st: TimerStyle) {
        let total = Int(frame.relativeTime)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let elapsedStr = String(format: "%02d:%02d:%02d", h, m, s)
        let timeStr: String
        if st.displayMode == .recording,
           let recordingStartSeconds {
            timeStr = RecordingTimeFormatter.string(
                startSeconds: recordingStartSeconds,
                elapsed: frame.relativeTime)
        } else {
            timeStr = elapsedStr
        }

        let run = cachedText(timeStr, font: timerFont,
                             color: st.color.withAlphaComponent(st.alpha),
                             cache: timerRuns)
        ctx.saveGState(); ctx.textMatrix = .identity
        ctx.translateBy(x: CGFloat(cx) - run.bounds.width/2,
                        y: CGFloat(cy) - run.bounds.height/2)
        CTLineDraw(run.line, ctx); ctx.restoreGState()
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
        let latPath = CGMutablePath()
        for (i, f) in historyFrames.enumerated() {
            let p = CGPoint(x: xPos(f.relativeTime), y: yPos(f.lateralG))
            if i == 0 { latPath.move(to: p) } else { latPath.addLine(to: p) }
        }
        ctx.addPath(latPath); ctx.strokePath()

        ctx.setStrokeColor(st.longitudinalColor.withAlphaComponent(0.9).cgColor)
        let lonPath = CGMutablePath()
        for (i, f) in historyFrames.enumerated() {
            let p = CGPoint(x: xPos(f.relativeTime), y: yPos(f.longitudinalG))
            if i == 0 { lonPath.move(to: p) } else { lonPath.addLine(to: p) }
        }
        ctx.addPath(lonPath); ctx.strokePath()
        ctx.restoreGState()

        func drawLabel(_ run: TextRun, x: Double, y: Double) {
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: CGFloat(x), y: CGFloat(y))
            CTLineDraw(run.line, ctx); ctx.restoreGState()
        }
        let labelY = cy - h/2 + h * 0.08
        drawLabel(graphLabelRuns[0], x: cx-w/2+12, y: labelY)
        drawLabel(graphLabelRuns[1], x: cx-w/2+12+w*0.2, y: labelY)
    }

    // MARK: - 导出视频

    func exportVideo(frames: [TripFrame], trip: TripJSON, outputURL: URL,
                     speedMultiplier: Double = 1.0,
                     progress: @escaping (Double) -> Void,
                     completion: @escaping (Bool, Bool) -> Void) {

        resetCancellation()
        try? FileManager.default.removeItem(at: outputURL)

        guard width > 0, height > 0, fps > 0, speedMultiplier > 0,
              !frames.isEmpty,
              let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mov) else {
            completion(false, false); return
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: codec.avCodecType,
            AVVideoWidthKey: width, AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard writer.canAdd(input) else {
            try? FileManager.default.removeItem(at: outputURL)
            completion(false, false)
            return
        }
        writer.add(input)
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: outputURL)
            completion(false, false)
            return
        }
        writer.startSession(atSourceTime: .zero)
        guard let pixelBufferPool = adaptor.pixelBufferPool else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            completion(false, false)
            return
        }

        let recordingStartSeconds = RecordingTimeFormatter.startSeconds(
            from: trip.metadata.start_time)
        let totalDuration = frames.last?.relativeTime ?? 0
        let totalOutputFrames = Int(totalDuration / speedMultiplier * Double(fps))
        guard totalOutputFrames > 0 else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            completion(false, false)
            return
        }
        let timescale: CMTimeScale = 600

        var frameIndex = 0
        var frameCursor = 0

        let queue = DispatchQueue(label: "hud.render", qos: .userInitiated)
        input.requestMediaDataWhenReady(on: queue) {
            while input.isReadyForMoreMediaData {
                if self.shouldCancel() {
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
                    frame = TripFrame.interpolated(from: a, to: b, at: tripTime)
                } else {
                    frame = frames[frameCursor]
                }

                let appended = autoreleasepool { () -> Bool in
                    var buffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(
                        kCFAllocatorDefault, pixelBufferPool, &buffer
                    ) == kCVReturnSuccess,
                    let buffer,
                    self.renderFrame(
                        frame: frame,
                        allFrames: frames,
                        recordingStartSeconds: recordingStartSeconds,
                        into: buffer
                    ) else { return false }

                    let ptsTime = CMTimeMake(
                        value: CMTimeValue(frameIndex) * CMTimeValue(timescale) / CMTimeValue(self.fps),
                        timescale: timescale)
                    return adaptor.append(buffer, withPresentationTime: ptsTime)
                }
                guard appended else {
                    if let err = writer.error {
                        print("帧 \(frameIndex) 写入失败: \(err.localizedDescription)")
                    }
                    input.markAsFinished()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    DispatchQueue.main.async { completion(false, false) }
                    return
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

}
