import SwiftUI
import Charts
import UniformTypeIdentifiers

// MARK: - 设计常量（驾驶舱仪表盘美学）

enum Theme {
    static let accent       = Color(red: 0.20, green: 0.78, blue: 1.00)   // 电青
    static let accentMuted  = Color(red: 0.20, green: 0.78, blue: 1.00).opacity(0.55)
    static let chrome       = Color(white: 0.085)
    static let chromeHi     = Color(white: 0.14)
    static let stroke       = Color.white.opacity(0.06)
    static let strokeStrong = Color.white.opacity(0.12)
    static let textPrimary  = Color(white: 0.95)
    static let textSecondary = Color(white: 0.55)
    static let textTertiary = Color(white: 0.35)
    static let warn         = Color(red: 1.00, green: 0.60, blue: 0.20)
    static let danger       = Color(red: 1.00, green: 0.35, blue: 0.35)
}

// MARK: - 图表视图

struct ChartsView: View {
    let frames: [TripFrame]
    let trip: TripJSON
    let selectedTime: Double?
    let onScrub: (Double) -> Void

    var totalDuration: Double {
        // The JSON trajectory is the source of truth.  Using the rounded metadata
        // minutes (or the final generated frame) can make the chart appear to end
        // on an artificial whole-minute boundary.
        if let first = trip.trajectory.first?.ts,
           let last = trip.trajectory.last?.ts,
           last > first {
            return last - first
        }
        return max(1, frames.last?.relativeTime ?? Double(trip.metadata.duration_min * 60))
    }

    var timeAxisValues: [Double] {
        let targetStep = totalDuration / 8
        let candidates: [Double] = [10, 15, 30, 60, 120, 300, 600, 900, 1_800, 3_600]
        let step = candidates.first { $0 >= targetStep } ?? 3_600
        var values = Array(stride(from: 0.0, through: totalDuration, by: step))
        if let last = values.last, totalDuration - last < step * 0.35, values.count > 1 {
            values.removeLast()
        }
        if values.last != totalDuration { values.append(totalDuration) }
        return values
    }

    var sampledFrames: [TripFrame] {
        Self.downsample(frames)
    }

    /// 图表始终从当前文件的数据确定性抽样，避免更换 JSON 时沿用上一份文件的
    /// `@State` 缓存。末帧单独补入，保证长行程的尾部一定显示。
    static func downsample(_ frames: [TripFrame], limit: Int = 800) -> [TripFrame] {
        guard !frames.isEmpty, limit > 0 else { return [] }
        let step = max(1, (frames.count + limit - 1) / limit)
        var result = stride(from: 0, to: frames.count, by: step).map { frames[$0] }
        if let finalFrame = frames.last,
           result.last?.relativeTime != finalFrame.relativeTime {
            result.append(finalFrame)
        }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                chartSection(title: "SPEED", unit: "km/h") {
                    Chart {
                        ForEach(sampledFrames) { f in
                            LineMark(x: .value("时间", f.relativeTime),
                                     y: .value("速度", f.speed))
                                .foregroundStyle(Theme.accent)
                                .lineStyle(StrokeStyle(lineWidth: 1.2))
                        }
                        eventMarks(trip: trip); scrubLine()
                    }
                    .chartOverlay { proxy in chartOverlay(proxy: proxy) }
                }
                chartSection(title: "ACCELERATION", unit: "m/s²") {
                    Chart {
                        ForEach(sampledFrames.filter { abs($0.accel) <= 10 }) { f in
                            LineMark(x: .value("时间", f.relativeTime),
                                     y: .value("加速度", f.accel))
                                .foregroundStyle(f.accel >= 0 ? Theme.accent : Theme.danger)
                                .lineStyle(StrokeStyle(lineWidth: 1.2))
                        }
                        RuleMark(y: .value("零", 0))
                            .foregroundStyle(Theme.strokeStrong)
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3]))
                        eventMarks(trip: trip); scrubLine()
                    }
                    .chartOverlay { proxy in chartOverlay(proxy: proxy) }
                }
                chartSection(title: "G-FORCE", unit: "g") {
                    Chart {
                        ForEach(sampledFrames.filter { $0.gForce > 0 && $0.gForce < 3 }) { f in
                            LineMark(x: .value("时间", f.relativeTime),
                                     y: .value("G值", f.gForce))
                                .foregroundStyle(Theme.warn)
                                .lineStyle(StrokeStyle(lineWidth: 1.2))
                        }
                        RuleMark(y: .value("警戒", 0.8))
                            .foregroundStyle(Theme.danger.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3]))
                        eventMarks(trip: trip); scrubLine()
                    }
                    .chartOverlay { proxy in chartOverlay(proxy: proxy) }
                }
            }
        }
        .background(Color.black)
    }

    @ChartContentBuilder
    func eventMarks(trip: TripJSON) -> some ChartContent {
        let startTs = trip.trajectory.first?.ts ?? 0
        ForEach(trip.events, id: \.event_id) { e in
            RuleMark(x: .value("事件", e.timestamp - startTs))
                .foregroundStyle(e.type == "bump"
                                 ? Theme.danger.opacity(0.25)
                                 : Theme.accent.opacity(0.25))
                .lineStyle(StrokeStyle(lineWidth: 0.8))
        }
    }

    @ChartContentBuilder
    func scrubLine() -> some ChartContent {
        if let t = selectedTime {
            RuleMark(x: .value("选中", t))
                .foregroundStyle(Theme.textPrimary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
        }
    }

    func chartOverlay(proxy: ChartProxy) -> some View {
        GeometryReader { _ in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                    if let time: Double = proxy.value(atX: val.location.x) {
                        onScrub(max(0, time))
                    }
                })
        }
    }

    func chartSection<C: View>(title: String, unit: String,
                               @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold, design: .default))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
                Rectangle().fill(Theme.stroke).frame(height: 0.5)
                Text(unit)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 16)

            content()
                // Keep a little plot padding so the exact final timestamp label is
                // visible instead of being clipped at the trailing chart edge.
                .chartXScale(
                    domain: 0...totalDuration,
                    range: .plotDimension(startPadding: 2, endPadding: 34)
                )
                .chartXAxis {
                    AxisMarks(values: timeAxisValues) { v in
                        AxisGridLine().foregroundStyle(Theme.stroke)
                        AxisValueLabel(collisionResolution: .disabled) {
                            if let t = v.as(Double.self) {
                                Text(axisTimeLabel(t))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine().foregroundStyle(Theme.stroke)
                        AxisValueLabel().font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .frame(height: 110)
                .padding(.horizontal, 16)
        }
        .padding(.vertical, 14)
    }

    func axisTimeLabel(_ seconds: Double) -> String {
        let rounded = Int(seconds.rounded())
        let minutes = rounded / 60
        let remainder = rounded % 60
        if remainder == 0 { return "\(minutes)m" }
        return String(format: "%d:%02d", minutes, remainder)
    }
}

// MARK: - Inspector 面板（折叠式）

struct InspectorPanel: View {
    @Binding var committedStyle: HUDStyle
    @Binding var speedMultiplier: Double
    @Binding var exportResolution: Int
    @Binding var exportFPS: Int
    @Binding var exportCodec: HUDVideoCodec
    @Binding var isExporting: Bool
    @Binding var exportProgress: Double
    @Binding var exportDone: Bool

    @State private var localStyle: HUDStyle = .default
    @State private var pendingCommit: DispatchWorkItem? = nil
    @State private var expanded: Set<String> = []

    let onPickFile: () -> Void
    let onExport: () -> Void
    let onCancel: () -> Void

    let speedOptions: [(String, Double)] = [
        ("½", 0.5), ("1×", 1.0), ("2×", 2.0), ("4×", 4.0), ("10×", 10.0)
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text("INSPECTOR")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Button(action: onPickFile) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(Theme.chromeHi)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().background(Theme.stroke)

            ScrollView {
                VStack(spacing: 1) {
                    componentSection(id: "g_meter", title: "G 雷达盘",
                                     icon: "scope",
                                     show: $localStyle.gMeter.show) {
                        gMeterControls
                    }
                    componentSection(id: "speedo", title: "速度表",
                                     icon: "speedometer",
                                     show: $localStyle.speedo.show) {
                        speedoControls
                    }
                    componentSection(id: "accel_bar", title: "加速度条",
                                     icon: "slider.horizontal.below.rectangle",
                                     show: $localStyle.accelBar.show) {
                        accelBarControls
                    }
                    componentSection(id: "g_label", title: "G 数字",
                                     icon: "textformat.123",
                                     show: $localStyle.gLabel.show) {
                        textControls(font: $localStyle.gLabel.fontSize,
                                     alpha: $localStyle.gLabel.alpha,
                                     color: $localStyle.gLabel.color,
                                     px: $localStyle.gLabel.positionX,
                                     py: $localStyle.gLabel.positionY)
                    }
                    componentSection(id: "timer", title: "时间",
                                     icon: "clock",
                                     show: $localStyle.timer.show) {
                        timerControls
                    }
                    componentSection(id: "accel_graph", title: "加速度趋势",
                                     icon: "waveform.path.ecg",
                                     show: $localStyle.accelGraph.show) {
                        accelGraphControls
                    }
                }
                .padding(.vertical, 4)
            }

            Divider().background(Theme.stroke)

            // Export controls
            exportBlock
                .padding(14)
        }
        .background(Theme.chrome)
        .onAppear { localStyle = committedStyle }
    }

    // MARK: - Component sections

    func componentSection<C: View>(id: String, title: String, icon: String,
                                    show: Binding<Bool>,
                                    @ViewBuilder content: () -> C) -> some View {
        let isOpen = expanded.contains(id)
        return VStack(spacing: 0) {
            Button(action: {
                if isOpen { expanded.remove(id) } else { expanded.insert(id) }
            }) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(show.wrappedValue ? Theme.accent : Theme.textTertiary)
                        .frame(width: 14)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(show.wrappedValue ? Theme.textPrimary : Theme.textSecondary)
                    Spacer()
                    Toggle("", isOn: show)
                        .toggleStyle(MinimalToggleStyle())
                        .onChange(of: show.wrappedValue) { _ in commitNow() }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen && show.wrappedValue {
                VStack(spacing: 6) {
                    content()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.25))
            }
        }
        .animation(.easeOut(duration: 0.12), value: isOpen)
    }

    var gMeterControls: some View {
        Group {
            colorRow("光点", color: Binding(
                get: { Color(localStyle.gMeter.dotColor) },
                set: { localStyle.gMeter.dotColor = NSColor($0); commitDebounced() }))
            colorRow("圆环", color: Binding(
                get: { Color(localStyle.gMeter.ringColor) },
                set: { localStyle.gMeter.ringColor = NSColor($0); commitDebounced() }))
            slider("大小", value: $localStyle.gMeter.scale, range: 0.4...2.0, format: "%.1f×")
            slider("光点", value: $localStyle.gMeter.dotSize, range: 0.3...3.0, format: "%.1f×")
            slider("满偏", value: $localStyle.gMeter.maxG, range: 0.5...3.0, format: "%.1fg")
            toggleRow("G 数值", isOn: $localStyle.gMeter.showValue)
            if localStyle.gMeter.showValue {
                colorRow("数值色", color: Binding(
                    get: { Color(localStyle.gMeter.valueColor) },
                    set: { localStyle.gMeter.valueColor = NSColor($0); commitDebounced() }))
                slider("数字", value: $localStyle.gMeter.valueSize,
                       range: 0.5...2.0, format: "%.1f×")
            }
            positionSliders(px: $localStyle.gMeter.positionX, py: $localStyle.gMeter.positionY)
            Divider().background(Theme.stroke).padding(.vertical, 2)
            toggleRow("舒适区", isOn: $localStyle.gMeter.showComfortZone)
            if localStyle.gMeter.showComfortZone {
                colorRow("舒适色", color: Binding(
                    get: { Color(localStyle.gMeter.comfortZoneColor) },
                    set: { localStyle.gMeter.comfortZoneColor = NSColor($0); commitDebounced() }))
                slider("舒适G", value: $localStyle.gMeter.comfortZoneG, range: 0.1...1.0, format: "%.2fg")
            }
        }
    }

    var speedoControls: some View {
        Group {
            colorRow("弧线", color: Binding(
                get: { Color(localStyle.speedo.arcColor) },
                set: { localStyle.speedo.arcColor = NSColor($0); commitDebounced() }))
            colorRow("数字", color: Binding(
                get: { Color(localStyle.speedo.numberColor) },
                set: { localStyle.speedo.numberColor = NSColor($0); commitDebounced() }))
            slider("大小", value: $localStyle.speedo.scale, range: 0.4...2.0, format: "%.1f×")
            slider("满速", value: $localStyle.speedo.maxSpeed, range: 60...200, format: "%.0f")
            positionSliders(px: $localStyle.speedo.positionX, py: $localStyle.speedo.positionY)
            slider("圆角", value: $localStyle.speedo.cornerRatio, range: 0.05...1.0, format: "%.2f")
            slider("粗细", value: $localStyle.speedo.strokeWidthRatio, range: 0.05...0.6, format: "%.2f")
        }
    }

    var accelBarControls: some View {
        Group {
            colorRow("纵向", color: Binding(
                get: { Color(localStyle.accelBar.longitudinalColor) },
                set: { localStyle.accelBar.longitudinalColor = NSColor($0); commitDebounced() }))
            colorRow("横向", color: Binding(
                get: { Color(localStyle.accelBar.lateralColor) },
                set: { localStyle.accelBar.lateralColor = NSColor($0); commitDebounced() }))
            slider("大小", value: $localStyle.accelBar.scale, range: 0.4...2.0, format: "%.1f×")
            slider("满偏", value: $localStyle.accelBar.maxG, range: 0.3...2.0, format: "%.1fg")
            positionSliders(px: $localStyle.accelBar.positionX, py: $localStyle.accelBar.positionY)
        }
    }

    var timerControls: some View {
        Group {
            HStack(spacing: 4) {
                Text("内容")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("已用") {
                    localStyle.timer.displayMode = .elapsed
                    commitNow()
                }
                .buttonStyle(SegmentButtonStyle(
                    selected: localStyle.timer.displayMode == .elapsed))
                Button("拍摄") {
                    localStyle.timer.displayMode = .recording
                    commitNow()
                }
                .buttonStyle(SegmentButtonStyle(
                    selected: localStyle.timer.displayMode == .recording))
            }
            textControls(font: $localStyle.timer.fontSize,
                         alpha: $localStyle.timer.alpha,
                         color: $localStyle.timer.color,
                         px: $localStyle.timer.positionX,
                         py: $localStyle.timer.positionY)
        }
    }

    func textControls(font: Binding<Double>, alpha: Binding<Double>,
                      color: Binding<NSColor>,
                      px: Binding<Double>, py: Binding<Double>) -> some View {
        Group {
            colorRow("颜色", color: Binding(
                get: { Color(color.wrappedValue) },
                set: { color.wrappedValue = NSColor($0); commitDebounced() }))
            slider("字号", value: font, range: 0.4...2.0, format: "%.1f×")
            slider("透明", value: alpha, range: 0.1...1.0, format: "%.0f%%", scale: 100)
            positionSliders(px: px, py: py)
        }
    }

    var accelGraphControls: some View {
        Group {
            colorRow("横向", color: Binding(
                get: { Color(localStyle.accelGraph.lateralColor) },
                set: { localStyle.accelGraph.lateralColor = NSColor($0); commitDebounced() }))
            colorRow("纵向", color: Binding(
                get: { Color(localStyle.accelGraph.longitudinalColor) },
                set: { localStyle.accelGraph.longitudinalColor = NSColor($0); commitDebounced() }))
            slider("背景", value: $localStyle.accelGraph.backgroundAlpha, range: 0.1...0.9, format: "%.0f%%", scale: 100)
            slider("线宽", value: $localStyle.accelGraph.lineWidth, range: 1.0...4.0, format: "%.1f")
            slider("满偏", value: $localStyle.accelGraph.maxG, range: 0.5...5.0, format: "%.1fg")
            slider("时长", value: $localStyle.accelGraph.historySeconds, range: 2.0...10.0, format: "%.0fs")
            slider("宽度", value: $localStyle.accelGraph.width, range: 0.15...0.6, format: "%.0f%%", scale: 100)
            slider("高度", value: $localStyle.accelGraph.height, range: 0.08...0.35, format: "%.0f%%", scale: 100)
            positionSliders(px: $localStyle.accelGraph.positionX, py: $localStyle.accelGraph.positionY)
        }
    }

    // MARK: - Export block

    var exportBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Speed
            HStack(spacing: 4) {
                ForEach(speedOptions, id: \.0) { label, value in
                    Button(label) { speedMultiplier = value }
                        .buttonStyle(SegmentButtonStyle(selected: speedMultiplier == value))
                }
            }

            // 分辨率
            VStack(alignment: .leading, spacing: 4) {
                Text("分辨率")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
                HStack(spacing: 4) {
                    let titles = ["540p", "720p", "1080p", "4K"]
                    ForEach(0..<4) { i in
                        Button(titles[i]) { exportResolution = i }
                            .buttonStyle(SegmentButtonStyle(selected: exportResolution == i))
                    }
                }
            }

            // 帧率
            VStack(alignment: .leading, spacing: 4) {
                Text("帧率")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
                HStack(spacing: 4) {
                    let titles = ["25", "30", "50", "60"]
                    ForEach(0..<4) { i in
                        Button(titles[i]) { exportFPS = i }
                            .buttonStyle(SegmentButtonStyle(selected: exportFPS == i))
                    }
                }
            }

            // 编码格式
            VStack(alignment: .leading, spacing: 4) {
                Text("编码")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
                HStack(spacing: 4) {
                    Button("HEVC · 小文件") { exportCodec = .hevcWithAlpha }
                        .buttonStyle(SegmentButtonStyle(
                            selected: exportCodec == .hevcWithAlpha))
                    Button("ProRes · 快速") { exportCodec = .proRes4444 }
                        .buttonStyle(SegmentButtonStyle(
                            selected: exportCodec == .proRes4444))
                }
            }

            if isExporting {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.chromeHi).frame(height: 3)
                    RoundedRectangle(cornerRadius: 2).fill(Theme.accent)
                        .frame(width: max(0, CGFloat(exportProgress) * 220), height: 3)
                }
                Text(String(format: "EXPORTING %.0f%%", exportProgress * 100))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Theme.accent)
            } else if exportDone {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                    Text("DONE")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(Theme.accent)
                }
            }

            if isExporting {
                Button(action: onCancel) {
                    HStack { Image(systemName: "stop.fill"); Text("停止") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
            } else {
                Button(action: onExport) {
                    HStack { Image(systemName: "square.and.arrow.up"); Text("导出 HUD") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(tint: Theme.accent))
            }
        }
    }

    // MARK: - Atoms

    func commitNow() { committedStyle = localStyle }

    func commitDebounced() {
        pendingCommit?.cancel()
        let work = DispatchWorkItem { committedStyle = localStyle }
        pendingCommit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(MinimalToggleStyle())
                .onChange(of: isOn.wrappedValue) { _ in commitNow() }
        }
    }

    func colorRow(_ label: String, color: Binding<Color>) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            ColorPicker("", selection: color).labelsHidden().frame(width: 28, height: 18)
        }
    }

    func slider(_ label: String, value: Binding<Double>,
                range: ClosedRange<Double>, format: String,
                scale: Double = 1.0) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 38, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.mini)
                .tint(Theme.accent)
                .onChange(of: value.wrappedValue) { _ in commitDebounced() }
            Text(String(format: format, value.wrappedValue * scale))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    func positionSliders(px: Binding<Double>, py: Binding<Double>) -> some View {
        Group {
            slider("X", value: px, range: 0.05...0.95, format: "%.0f%%", scale: 100)
            slider("Y", value: py, range: 0.05...0.95, format: "%.0f%%", scale: 100)
        }
    }
}

// MARK: - 自定义控件样式

struct MinimalToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(action: { configuration.isOn.toggle() }) {
            RoundedRectangle(cornerRadius: 7)
                .fill(configuration.isOn ? Theme.accent : Theme.chromeHi)
                .frame(width: 24, height: 14)
                .overlay(
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                        .offset(x: configuration.isOn ? 5 : -5)
                )
                .animation(.easeOut(duration: 0.12), value: configuration.isOn)
        }
        .buttonStyle(.plain)
    }
}

struct SegmentButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(selected ? Theme.accent.opacity(0.12) : Theme.chromeHi)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(selected ? Theme.accent.opacity(0.4) : Color.clear, lineWidth: 0.5)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(tint)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

// MARK: - 主视图

struct ContentView: View {
    @StateObject private var model = TripDataModel()
    @State private var selectedTime: Double? = nil
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var exportDone = false
    @State private var speedMultiplier: Double = 1.0
    @State private var exportResolution: Int = 2   // 0=540p 1=720p 2=1080p 3=4K
    @State private var exportFPS: Int = 1           // 0=25 1=30 2=50 3=60
    @State private var exportCodec: HUDVideoCodec = .hevcWithAlpha
    @State private var hudStyle: HUDStyle = .default
    @State private var isDragOver = false
    @State private var currentRenderer: HUDRenderer? = nil

    var nearbyEvent: Event? {
        guard let t = selectedTime, let trip = model.trip else { return nil }
        let startTs = trip.trajectory.first?.ts ?? 0
        return trip.events.first { abs(($0.timestamp - startTs) - t) < 15 }
    }

    var currentFrame: TripFrame? {
        guard let t = selectedTime else { return nil }
        return model.nearestFrame(at: t)
    }

    func durationLabel(for trip: TripJSON) -> String {
        guard let first = trip.trajectory.first?.ts,
              let last = trip.trajectory.last?.ts,
              last > first else {
            return "\(trip.metadata.duration_min)m"
        }
        let seconds = Int((last - first).rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        HStack(spacing: 0) {
            mainArea
            Divider().background(Theme.stroke)
            InspectorPanel(
                committedStyle: $hudStyle,
                speedMultiplier: $speedMultiplier,
                exportResolution: $exportResolution,
                exportFPS: $exportFPS,
                exportCodec: $exportCodec,
                isExporting: $isExporting,
                exportProgress: $exportProgress,
                exportDone: $exportDone,
                onPickFile: pickFile,
                onExport: startExport,
                onCancel: cancelExport
            )
            .frame(width: 260)
        }
        .frame(minWidth: 1_200, minHeight: 750)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onDrop(of: [UTType.json], isTargeted: $isDragOver) { providers in
            providers.first?.loadItem(forTypeIdentifier: UTType.json.identifier) { item, _ in
                if let url = item as? URL {
                    DispatchQueue.main.async { model.load(from: url) }
                } else if let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) {
                    DispatchQueue.main.async { model.load(from: url) }
                }
            }
            return true
        }
    }

    @ViewBuilder
    var mainArea: some View {
        VStack(spacing: 0) {
            topBar
            Divider().background(Theme.stroke)
            if model.frames.isEmpty {
                emptyState
            } else {
                VSplitView {
                    HUDPreviewView(
                        frames: model.frames,
                        trip: model.trip,
                        style: hudStyle,
                        selectedTime: $selectedTime
                    )
                    .frame(minHeight: 200, idealHeight: 260, maxHeight: 360)
                    if let trip = model.trip {
                        ChartsView(
                            frames: model.frames,
                            trip: trip,
                            selectedTime: selectedTime,
                            onScrub: { selectedTime = $0 }
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }

    // MARK: - Top bar

    var topBar: some View {
        HStack(spacing: 0) {
            // 标题
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 16)
                Text("TRIP·HUD")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.trailing, 20)

            if let trip = model.trip {
                statChip("DIST", value: trip.metadata.distance_km, unit: "km")
                statChip("TIME", value: durationLabel(for: trip), unit: "")
                statChip("AVG", value: trip.metadata.avg_speed_kmh, unit: "km/h")
                let bumps = trip.events.filter { $0.type == "bump" }.count
                let wobbles = trip.events.filter { $0.type == "wobble" }.count
                statChip("BUMP", value: "\(bumps)", unit: "", color: bumps > 0 ? Theme.danger : Theme.textPrimary)
                statChip("WOBB", value: "\(wobbles)", unit: "", color: wobbles > 0 ? Theme.warn : Theme.textPrimary)
            } else if model.isLoading {
                ProgressView().scaleEffect(0.5).controlSize(.small)
                Text("LOADING")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.leading, 6)
            }

            Spacer()

            if let t = selectedTime, let f = currentFrame {
                liveReadout(time: t, frame: f)
            }

            Button(action: pickFile) {
                Label("导入 JSON", systemImage: "doc.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .help("选择 Trip_*.json 行程数据")
            .padding(.leading, 12)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    func statChip(_ label: String, value: String, unit: String,
                  color: Color = Theme.textPrimary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .tracking(1)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
            if !unit.isEmpty {
                Text(unit)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.trailing, 16)
    }

    func liveReadout(time: Double, frame: TripFrame) -> some View {
        HStack(spacing: 12) {
            Text(String(format: "%02d:%02d", Int(time)/60, Int(time)%60))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
            Text(String(format: "%.1f km/h", frame.speed))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.accent)
            Text(String(format: "%.2fg", frame.gForce))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(frame.gForce > 0.5 ? Theme.warn : Theme.textPrimary)
            if let e = nearbyEvent {
                Text(e.type == "bump" ? "BUMP" : "WOBB")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3)
                        .fill(e.type == "bump" ? Theme.danger : Theme.accent))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.chrome))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.stroke, lineWidth: 0.5))
    }

    // MARK: - Empty state

    var emptyState: some View {
        ZStack {
            Color.black

            // 网格背景
            Canvas { ctx, size in
                let step = 32.0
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
                }, with: .color(Theme.stroke), lineWidth: 0.5)
            }

            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .stroke(Theme.stroke, lineWidth: 1)
                        .frame(width: 120, height: 120)
                    Circle()
                        .stroke(isDragOver ? Theme.accent : Theme.strokeStrong, lineWidth: 1)
                        .frame(width: 80, height: 80)
                    Image(systemName: isDragOver ? "arrow.down" : "tray.and.arrow.down")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(isDragOver ? Theme.accent : Theme.textSecondary)
                }
                .animation(.easeOut(duration: 0.15), value: isDragOver)

                VStack(spacing: 8) {
                    Text("拖入行程数据")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Trip_*.json")
                        .font(.system(size: 11, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(Theme.textTertiary)
                }

                if !model.errorMsg.isEmpty {
                    Text(model.errorMsg)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.load(from: url) }
    }

    func startExport() {
        guard let trip = model.trip else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "mov")!]
        panel.nameFieldStringValue = "TripHUD.mov"
        panel.message = "选择导出位置"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let (w, h): (Int, Int)
        switch exportResolution {
        case 0:  (w, h) = (960,  540)
        case 1:  (w, h) = (1280, 720)
        case 2:  (w, h) = (1920, 1080)
        default: (w, h) = (3840, 2160)
        }
        let fpsOptions = [25, 30, 50, 60]
        let f = fpsOptions[min(max(exportFPS, 0), 3)]

        isExporting = true; exportDone = false; exportProgress = 0

        let renderer = HUDRenderer(width: w, height: h, fps: f,
                                   style: hudStyle, codec: exportCodec)
        currentRenderer = renderer
        renderer.exportVideo(
            frames: model.frames, trip: trip, outputURL: outputURL,
            speedMultiplier: speedMultiplier,
            progress: { p in DispatchQueue.main.async { self.exportProgress = p } },
            completion: { success, cancelled in
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.currentRenderer = nil
                    self.exportDone = success && !cancelled
                }
            }
        )
    }

    func cancelExport() { currentRenderer?.cancel() }
}

#Preview { ContentView() }
