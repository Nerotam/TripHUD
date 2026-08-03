import Foundation

// MARK: - 拍摄时间

enum RecordingTimeFormatter {
    /// start_time 不带时区；只解析记录中的墙钟时间，避免随电脑时区变化。
    static func startSeconds(from startTime: String) -> Double? {
        guard let timePart = startTime.split(separator: "T", maxSplits: 1).last else {
            return nil
        }
        let parts = timePart.split(separator: ":", maxSplits: 2)
        guard parts.count == 3,
              let hour = Double(parts[0]),
              let minute = Double(parts[1]) else { return nil }

        // 兼容小数秒，以及未来可能追加的 Z 或时区后缀。
        let secondText = parts[2].prefix { $0.isNumber || $0 == "." }
        guard let second = Double(secondText) else { return nil }
        return hour * 3600 + minute * 60 + second
    }

    static func string(startSeconds: Double, elapsed: Double) -> String {
        let secondsPerDay = 24 * 60 * 60
        let total = Int(floor(startSeconds + max(0, elapsed))) % secondsPerDay
        return String(format: "%02d:%02d:%02d",
                      total / 3600, (total % 3600) / 60, total % 60)
    }

    static func string(startTime: String, elapsed: Double) -> String? {
        guard let startSeconds = startSeconds(from: startTime) else { return nil }
        return string(startSeconds: startSeconds, elapsed: elapsed)
    }
}

// MARK: - JSON 数据结构

struct TripJSON: Codable {
    let trip_id: String
    let metadata: Metadata
    let trajectory: [TrajectoryPoint]
    let events: [Event]
}

struct Metadata: Codable {
    let start_time: String
    let distance_km: String
    let duration_min: Int
    let avg_speed_kmh: String
    let event_count: Int
}

struct TrajectoryPoint: Codable {
    let ts: Double
    let speed: Double
    let low_conf: Bool
    let ax: Double?  // 单位 m/s²，含重力分量，未补偿
    let ay: Double?
    let az: Double?
}

struct EventLocation: Codable {
    let lat: Double
    let lng: Double
    let speed: Double
}

struct Event: Codable {
    let event_id: String
    let timestamp: Double
    let type: String
    let source: String
    let location: EventLocation
}

// MARK: - 处理后的帧数据

struct TripFrame: Identifiable {
    let id = UUID()
    let relativeTime: Double
    let speed: Double
    let accel: Double
    let gForce: Double
    let lateralG: Double
    let longitudinalG: Double

    /// 在两帧之间按时间线性插值。用于预览拖动和高帧率导出，避免 30 Hz
    /// 数据在 50/60 fps 视频中被简单重复而产生可见顿挫。
    static func interpolated(from a: TripFrame, to b: TripFrame,
                             at time: Double) -> TripFrame {
        let span = b.relativeTime - a.relativeTime
        guard span > 0 else { return a }
        let t = max(0, min(1, (time - a.relativeTime) / span))
        func lerp(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        let lateral = lerp(a.lateralG, b.lateralG)
        let longitudinal = lerp(a.longitudinalG, b.longitudinalG)
        return TripFrame(
            relativeTime: lerp(a.relativeTime, b.relativeTime),
            speed: lerp(a.speed, b.speed),
            accel: lerp(a.accel, b.accel),
            gForce: hypot(lateral, longitudinal),
            lateralG: lateral,
            longitudinalG: longitudinal
        )
    }
}

// MARK: - 数据处理

class TripDataModel: ObservableObject {
    @Published var trip: TripJSON? = nil
    @Published var frames: [TripFrame] = []
    @Published var errorMsg: String = ""
    @Published var isLoading: Bool = false

    /// HUD 数据统一到 30 Hz；预览和高帧率导出在相邻帧间插值。
    let targetFPS: Double = 30.0

    func load(from url: URL) {
        isLoading = true
        errorMsg = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let result: Result<(TripJSON, [TripFrame]), Error>
            do {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode(TripJSON.self, from: data)
                let built = TripFrameProcessor(targetFPS: self.targetFPS)
                    .process(decoded)
                result = .success((decoded, built))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                self.isLoading = false
                switch result {
                case .success(let (decoded, built)):
                    self.trip = decoded
                    self.frames = built
                    self.errorMsg = ""
                case .failure(let err):
                    self.errorMsg = "加载失败：\(err.localizedDescription)"
                }
            }
        }
    }

    func loadFromBundle() {
        let allJSON = Bundle.main.urls(forResourcesWithExtension: "json",
                                       subdirectory: nil) ?? []
        guard let url = allJSON.first else {
            errorMsg = "找不到 JSON 文件"; return
        }
        load(from: url)
    }

    // MARK: - 二分查找（frames 按 relativeTime 严格递增）

    /// 在排序数组中二分定位 ≥ time 的第一个下标
    func lowerBound(time: Double) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].relativeTime < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// O(log n) 找最接近 time 的帧
    func nearestFrame(at time: Double) -> TripFrame? {
        guard !frames.isEmpty else { return nil }
        let idx = lowerBound(time: time)
        if idx == 0 { return frames[0] }
        if idx == frames.count { return frames.last }
        let prev = frames[idx - 1], next = frames[idx]
        return abs(prev.relativeTime - time) <= abs(next.relativeTime - time) ? prev : next
    }

    /// O(log n) 返回 [startTime, endTime] 闭区间内的帧切片
    func historySlice(from startTime: Double, to endTime: Double) -> ArraySlice<TripFrame> {
        guard !frames.isEmpty else { return [] }
        let lo = lowerBound(time: startTime)
        var hi = lowerBound(time: endTime)
        if hi < frames.count && frames[hi].relativeTime <= endTime { hi += 1 }
        return frames[lo..<hi]
    }

}

// MARK: - 轨迹清洗、校准与重采样

/// 纯数据处理器，避免异步加载期间把校准状态留在 ObservableObject 上，也方便回归测试。
struct TripFrameProcessor {
    let targetFPS: Double
    let smoothingTimeConstant: Double

    init(targetFPS: Double = 30, smoothingTimeConstant: Double = 0.20) {
        self.targetFPS = targetFPS
        self.smoothingTimeConstant = smoothingTimeConstant
    }

    func process(_ trip: TripJSON) -> [TripFrame] {
        let points = normalized(trip.trajectory)
        guard points.count >= 2, targetFPS > 0 else { return [] }

        let startTs = points[0].ts
        let duration = points[points.count - 1].ts - startTs
        guard duration > 0 else { return [] }

        let interval = 1 / targetFPS
        let frameCount = Int(floor(duration * targetFPS)) + 1
        let frameTimes = (0..<frameCount).map { Double($0) * interval }

        let xPoints = points.filter { $0.ax != nil }
        let yPoints = points.filter { $0.ay != nil }
        let zPoints = points.filter { $0.az != nil }
        let rawX = interpolate(
            times: xPoints.map { $0.ts - startTs },
            values: xPoints.compactMap(\.ax),
            at: frameTimes
        )
        let rawY = interpolate(
            times: yPoints.map { $0.ts - startTs },
            values: yPoints.compactMap(\.ay),
            at: frameTimes
        )
        let rawZ = interpolate(
            times: zPoints.map { $0.ts - startTs },
            values: zPoints.compactMap(\.az),
            at: frameTimes
        )

        // 手机在行程中可能被移动。按每一段稳定停车状态建立动态基线，避免把设备
        // 姿态变化后的重力分量误显示成持续加速或 0.8g 以上的假 G 值。
        let zeroBias = estimateDynamicZeroBias(
            points, startTs: startTs, frameTimes: frameTimes
        )
        let filteredX = zeroPhaseLowPass(
            zip(rawX, zeroBias.x).map { $0.0 - $0.1 }, dt: interval
        )
        let filteredY = zeroPhaseLowPass(
            zip(rawY, zeroBias.y).map { $0.0 - $0.1 }, dt: interval
        )
        let filteredZ = zeroPhaseLowPass(
            zip(rawZ, zeroBias.z).map { $0.0 - $0.1 }, dt: interval
        )

        // GPS 速度通常约 1 Hz 更新。只保留发生变化的锚点后线性连接，避免用 15 ms
        // 的传感器时间间隔对阶跃速度求导，产生几十到上千 m/s² 的假尖峰。
        let speedAnchors = distinctSpeedAnchors(points, startTs: startTs)
        let speeds = interpolate(
            times: speedAnchors.map { $0.time },
            values: speedAnchors.map { $0.speed },
            at: frameTimes
        ).map { max(0, $0) }
        let gpsAcceleration = derivative(of: speeds, dt: interval)
            .map { max(-12, min(12, $0)) }

        let calibratedLateral = calibrateLateralAxis(
            x: filteredX,
            y: filteredY,
            z: filteredZ,
            gpsAcceleration: gpsAcceleration,
            speeds: speeds
        )

        return frameTimes.indices.map { index in
            // “刹/加”语义必须与车速变化一致。IMU 只用于识别横向轴；纵向 G 使用
            // 已去尖峰的 GPS 速度导数，因此不会再出现加速时亮起“刹”的情况。
            let longitudinal = gpsAcceleration[index] / 9.80665
            let lateral = calibratedLateral[index] / 9.80665
            return TripFrame(
                relativeTime: frameTimes[index],
                speed: speeds[index] * 3.6,
                accel: gpsAcceleration[index],
                gForce: hypot(lateral, longitudinal),
                lateralG: lateral,
                longitudinalG: longitudinal
            )
        }
    }

    /// 丢弃倒序点；相同时间戳保留最后一条，确保后续二分查找严格递增。
    private func normalized(_ input: [TrajectoryPoint]) -> [TrajectoryPoint] {
        var result: [TrajectoryPoint] = []
        result.reserveCapacity(input.count)
        for point in input {
            guard point.ts.isFinite, point.speed.isFinite else { continue }
            guard let last = result.last else {
                result.append(point)
                continue
            }
            if point.ts > last.ts {
                result.append(point)
            } else if point.ts == last.ts {
                result[result.count - 1] = point
            }
        }
        return result
    }

    private struct BiasAnchor {
        let time: Double
        let x: Double
        let y: Double
        let z: Double
    }

    private func estimateDynamicZeroBias(
        _ points: [TrajectoryPoint],
        startTs: Double,
        frameTimes: [Double]
    ) -> (x: [Double], y: [Double], z: [Double]) {
        var anchors: [BiasAnchor] = []
        var segment: [TrajectoryPoint] = []

        func appendAnchor(from stablePoints: [TrajectoryPoint], to output: inout [BiasAnchor]) {
            guard stablePoints.count >= 5,
                  let first = stablePoints.first,
                  let last = stablePoints.last,
                  last.ts - first.ts >= 4 else { return }
            let xs = stablePoints.compactMap(\.ax)
            let ys = stablePoints.compactMap(\.ay)
            let zs = stablePoints.compactMap(\.az)
            guard xs.count == stablePoints.count,
                  ys.count == stablePoints.count,
                  zs.count == stablePoints.count else { return }
            let x = median(xs), y = median(ys), z = median(zs)
            let maxMAD = max(
                median(xs.map { abs($0 - x) }),
                max(
                    median(ys.map { abs($0 - y) }),
                    median(zs.map { abs($0 - z) })
                )
            )
            guard maxMAD <= 0.75 else { return }
            output.append(BiasAnchor(
                time: ((first.ts + last.ts) / 2) - startTs,
                x: x, y: y, z: z
            ))
        }

        for point in points {
            let isStableCandidate = !point.low_conf
                && point.speed * 3.6 < 0.5
                && point.ax != nil && point.ay != nil && point.az != nil
            if isStableCandidate {
                segment.append(point)
            } else if !segment.isEmpty {
                appendAnchor(from: segment, to: &anchors)
                segment.removeAll(keepingCapacity: true)
            }
        }
        if !segment.isEmpty { appendAnchor(from: segment, to: &anchors) }

        if anchors.isEmpty {
            let staticPoints = points.filter {
                !$0.low_conf && $0.speed * 3.6 < 0.5
                    && $0.ax != nil && $0.ay != nil && $0.az != nil
            }
            let fallback = BiasAnchor(
                time: 0,
                x: median(staticPoints.compactMap(\.ax)),
                y: median(staticPoints.compactMap(\.ay)),
                z: median(staticPoints.compactMap(\.az))
            )
            anchors = [fallback]
        }

        return (
            nearestAnchorValues(anchors, values: anchors.map(\.x), at: frameTimes),
            nearestAnchorValues(anchors, values: anchors.map(\.y), at: frameTimes),
            nearestAnchorValues(anchors, values: anchors.map(\.z), at: frameTimes)
        )
    }

    /// 姿态变化通常是手机被突然移动，使用相邻停车校准点的中点切换基线，
    /// 避免线性插值把一次突变错误摊成数分钟的持续加速度。
    private func nearestAnchorValues(
        _ anchors: [BiasAnchor],
        values: [Double],
        at targets: [Double]
    ) -> [Double] {
        guard !anchors.isEmpty, anchors.count == values.count else {
            return Array(repeating: 0, count: targets.count)
        }
        var index = 0
        return targets.map { target in
            while index + 1 < anchors.count {
                let midpoint = (anchors[index].time + anchors[index + 1].time) / 2
                if target < midpoint { break }
                index += 1
            }
            return values[index]
        }
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }

    private func distinctSpeedAnchors(
        _ points: [TrajectoryPoint],
        startTs: Double
    ) -> [(time: Double, speed: Double)] {
        guard let first = points.first else { return [] }
        var result = [(time: 0.0, speed: first.speed)]
        var lastSpeed = first.speed
        for point in points.dropFirst() where !point.low_conf {
            if abs(point.speed - lastSpeed) > 0.000_001 {
                result.append((point.ts - startTs, point.speed))
                lastSpeed = point.speed
            }
        }
        if let last = points.last,
           let lastAnchor = result.last,
           last.ts - startTs > lastAnchor.time {
            result.append((last.ts - startTs, lastSpeed))
        }
        return result
    }

    private func interpolate(
        times: [Double],
        values: [Double],
        at targets: [Double]
    ) -> [Double] {
        guard !times.isEmpty, times.count == values.count else {
            return Array(repeating: 0, count: targets.count)
        }
        var sourceIndex = 0
        return targets.map { target in
            while sourceIndex + 1 < times.count && times[sourceIndex + 1] < target {
                sourceIndex += 1
            }
            guard sourceIndex + 1 < times.count else { return values[values.count - 1] }
            let t0 = times[sourceIndex], t1 = times[sourceIndex + 1]
            guard t1 > t0, target > t0 else { return values[sourceIndex] }
            let fraction = min(1, (target - t0) / (t1 - t0))
            return values[sourceIndex] + (values[sourceIndex + 1] - values[sourceIndex]) * fraction
        }
    }

    /// 前后各做一次一阶低通，消除相位延迟，适合离线视频数据。
    private func zeroPhaseLowPass(_ values: [Double], dt: Double) -> [Double] {
        guard values.count > 1, smoothingTimeConstant > 0 else { return values }
        let alpha = 1 - exp(-dt / smoothingTimeConstant)
        func pass(_ input: [Double]) -> [Double] {
            var output = input
            for index in 1..<output.count {
                output[index] = output[index - 1] + alpha * (input[index] - output[index - 1])
            }
            return output
        }
        return Array(pass(Array(pass(values).reversed())).reversed())
    }

    private func derivative(of values: [Double], dt: Double) -> [Double] {
        guard values.count > 1 else { return Array(repeating: 0, count: values.count) }
        var result = Array(repeating: 0.0, count: values.count)
        result[0] = (values[1] - values[0]) / dt
        for index in 1..<(values.count - 1) {
            result[index] = (values[index + 1] - values[index - 1]) / (2 * dt)
        }
        result[values.count - 1] = (values[values.count - 1] - values[values.count - 2]) / dt
        return result
    }

    private func calibrateLateralAxis(
        x: [Double],
        y: [Double],
        z: [Double],
        gpsAcceleration: [Double],
        speeds: [Double]
    ) -> [Double] {
        let valid = gpsAcceleration.indices.filter {
            speeds[$0] > 1.4 && abs(gpsAcceleration[$0]) > 0.15 && abs(gpsAcceleration[$0]) < 6
        }
        let correlationX = correlation(x, gpsAcceleration, indices: valid)
        let correlationY = correlation(y, gpsAcceleration, indices: valid)
        let correlationZ = correlation(z, gpsAcceleration, indices: valid)

        // 与 GPS 纵向变化最相关的轴是车辆纵向；从其余轴中选择更稳定的横向轴。
        // 当前新版 JSON 默认 ax 为纵向、ay 为横向，因此数据不足时仍回退到该约定。
        let correlations = [correlationX, correlationY, correlationZ]
        let axes = [x, y, z]
        let longitudinalIndex: Int
        if valid.count >= 30,
           let strongest = correlations.indices.max(by: {
               abs(correlations[$0]) < abs(correlations[$1])
           }), abs(correlations[strongest]) >= 0.15 {
            longitudinalIndex = strongest
        } else {
            longitudinalIndex = 0
        }
        let lateralIndex: Int
        switch longitudinalIndex {
        case 0: lateralIndex = 1
        case 1: lateralIndex = 0
        default:
            lateralIndex = abs(correlationX) <= abs(correlationY) ? 0 : 1
        }
        return axes[lateralIndex]
    }

    private func correlation(
        _ lhs: [Double],
        _ rhs: [Double],
        indices: [Int]
    ) -> Double {
        guard indices.count >= 2 else { return 0 }
        let lhsMean = indices.reduce(0) { $0 + lhs[$1] } / Double(indices.count)
        let rhsMean = indices.reduce(0) { $0 + rhs[$1] } / Double(indices.count)
        var numerator = 0.0, lhsSum = 0.0, rhsSum = 0.0
        for index in indices {
            let l = lhs[index] - lhsMean
            let r = rhs[index] - rhsMean
            numerator += l * r
            lhsSum += l * l
            rhsSum += r * r
        }
        let denominator = sqrt(lhsSum * rhsSum)
        return denominator > 0 ? numerator / denominator : 0
    }
}
