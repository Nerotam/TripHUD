import Foundation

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
}

// MARK: - Catmull-Rom 插值

struct CatmullRom {

    static func interpolate(p0: Double, p1: Double,
                            p2: Double, p3: Double, t: Double) -> Double {
        let t2 = t * t, t3 = t2 * t
        return 0.5 * (
            (2 * p1) +
            (-p0 + p2) * t +
            (2*p0 - 5*p1 + 4*p2 - p3) * t2 +
            (-p0 + 3*p1 - 3*p2 + p3) * t3
        )
    }

    static func interpolateFrames(
        prev: TripFrame, from: TripFrame,
        to: TripFrame, next: TripFrame,
        count: Int
    ) -> [TripFrame] {
        guard count > 0 else { return [] }
        var result: [TripFrame] = []
        for i in 1...count {
            let t = Double(i) / Double(count + 1)
            let time = from.relativeTime + (to.relativeTime - from.relativeTime) * t
            result.append(TripFrame(
                relativeTime: time,
                speed: max(0, interpolate(p0: prev.speed, p1: from.speed,
                                          p2: to.speed, p3: next.speed, t: t)),
                accel: interpolate(p0: prev.accel, p1: from.accel,
                                   p2: to.accel, p3: next.accel, t: t),
                gForce: max(0, interpolate(p0: prev.gForce, p1: from.gForce,
                                           p2: to.gForce, p3: next.gForce, t: t)),
                lateralG: interpolate(p0: prev.lateralG, p1: from.lateralG,
                                      p2: to.lateralG, p3: next.lateralG, t: t),
                longitudinalG: interpolate(p0: prev.longitudinalG, p1: from.longitudinalG,
                                           p2: to.longitudinalG, p3: next.longitudinalG, t: t)
            ))
        }
        return result
    }
}

// MARK: - 数据处理

class TripDataModel: ObservableObject {
    @Published var trip: TripJSON? = nil
    @Published var frames: [TripFrame] = []
    @Published var errorMsg: String = ""
    @Published var isLoading: Bool = false

    let targetFPS: Double = 60.0

    // 静止时估算的重力向量（m/s²），用于从原始数据中去除重力分量
    private var gravityX: Double = 0
    private var gravityY: Double = 0
    private var gravityZ: Double = 0

    func load(from url: URL) {
        isLoading = true
        errorMsg = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let result: Result<(TripJSON, [TripFrame]), Error>
            do {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode(TripJSON.self, from: data)
                self.estimateGravity(from: decoded)
                let built = self.buildFramesWithInterpolation(from: decoded)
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

    // 用静止段的中位数估算重力向量
    private func estimateGravity(from trip: TripJSON) {
        let staticPts = trip.trajectory.filter {
            $0.speed * 3.6 < 0.5 && $0.ax != nil
        }
        guard staticPts.count >= 5 else { return }

        let axArr = staticPts.compactMap { $0.ax }.sorted()
        let ayArr = staticPts.compactMap { $0.ay }.sorted()
        let azArr = staticPts.compactMap { $0.az }.sorted()

        func median(_ a: [Double]) -> Double {
            let m = a.count / 2
            return a.count % 2 == 0 ? (a[m-1]+a[m])/2 : a[m]
        }

        gravityX = median(axArr)
        gravityY = median(ayArr)
        gravityZ = median(azArr)

        let mag = (gravityX*gravityX + gravityY*gravityY + gravityZ*gravityZ).squareRoot()
        print("重力向量: (\(String(format:"%.3f",gravityX)), \(String(format:"%.3f",gravityY)), \(String(format:"%.3f",gravityZ))) 模=\(String(format:"%.3f",mag))m/s²（理论9.8）")
    }

    // MARK: - 建立原始帧

    private func buildRawFrames(from trip: TripJSON) -> [TripFrame] {
        let pts = trip.trajectory
        guard pts.count > 1 else { return [] }
        let startTs = pts[0].ts
        var result: [TripFrame] = []

        for i in 1..<pts.count {
            let curr = pts[i], prev = pts[i-1]
            let dt = curr.ts - prev.ts
            guard dt > 0 else { continue }

            let rawAx = curr.ax ?? 0
            let rawAy = curr.ay ?? 0

            // 去除重力分量，得到纯运动加速度（m/s²）；垂直方向是颠簸不参与驾驶G
            let motAx = rawAx - gravityX
            let motAy = rawAy - gravityY

            // 转换为 g 单位
            let lateralG   = motAx / 9.8
            let longitudinalG = motAy / 9.8
            let gForce = sqrt(lateralG*lateralG + longitudinalG*longitudinalG)

            let gpsAccel = (curr.speed - prev.speed) / dt

            result.append(TripFrame(
                relativeTime: curr.ts - startTs,
                speed: curr.speed * 3.6,
                accel: gpsAccel,
                gForce: max(0, gForce),
                lateralG: lateralG,
                longitudinalG: longitudinalG
            ))
        }
        return result
    }

    // MARK: - Catmull-Rom 插值到 30fps

    private func buildFramesWithInterpolation(from trip: TripJSON) -> [TripFrame] {
        let raw = buildRawFrames(from: trip)
        guard raw.count >= 2 else { return raw }

        var result: [TripFrame] = []
        let frameInterval = 1.0 / targetFPS

        for i in 0..<raw.count - 1 {
            let from = raw[i], to = raw[i + 1]
            let prev = i > 0 ? raw[i - 1] : from
            let next = i < raw.count - 2 ? raw[i + 2] : to
            let gap = to.relativeTime - from.relativeTime
            let insertCount = max(0, Int(gap / frameInterval) - 1)

            result.append(from)
            if insertCount > 0 {
                result.append(contentsOf: CatmullRom.interpolateFrames(
                    prev: prev, from: from, to: to, next: next,
                    count: insertCount
                ))
            }
        }
        if let last = raw.last { result.append(last) }
        return result
    }
}
