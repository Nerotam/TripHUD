//
//  TripHUDTests.swift
//  TripHUDTests
//
//  Created by Nerotam on 2026/4/4.
//

import Testing
import AVFoundation
@testable import TripHUD

struct TripHUDTests {

    @Test func recordingTimeUsesJSONWallClock() {
        let value = RecordingTimeFormatter.string(
            startTime: "2026-04-11T15:58:21.826971",
            elapsed: 61.2
        )
        #expect(value == "15:59:23")
    }

    @Test func recordingTimeWrapsAtMidnight() {
        let value = RecordingTimeFormatter.string(
            startTime: "2026-04-11T23:59:59",
            elapsed: 2
        )
        #expect(value == "00:00:01")
    }

    @Test func trajectoryIsDeduplicatedAndResampledAtThirtyHertz() {
        var trajectory: [TrajectoryPoint] = []
        for index in 0...200 {
            let time = Double(index) / 100
            trajectory.append(TrajectoryPoint(
                ts: 1_000 + time,
                speed: 10 - time,
                low_conf: false,
                ax: -1 + (index.isMultiple(of: 2) ? 0.5 : -0.5),
                ay: 0.4,
                az: 0
            ))
            if index == 100 {
                trajectory.append(TrajectoryPoint(
                    ts: 1_000 + time,
                    speed: 9,
                    low_conf: false,
                    ax: -1,
                    ay: 0.4,
                    az: 0
                ))
            }
        }

        let frames = TripFrameProcessor().process(makeTrip(trajectory: trajectory))

        #expect(frames.count == 61)
        #expect(zip(frames, frames.dropFirst()).allSatisfy {
            $1.relativeTime > $0.relativeTime
        })
        #expect(abs((frames[1].relativeTime - frames[0].relativeTime) - 1.0 / 30) < 0.000_001)
        #expect(frames[30].longitudinalG < 0) // 刹车必须落在“刹”侧

        let maxStep = zip(frames, frames.dropFirst())
            .map { abs($1.longitudinalG - $0.longitudinalG) }
            .max() ?? 0
        #expect(maxStep < 0.02) // 高频正负噪声已经被低通，不再逐帧跳动
    }

    @Test func hudFramesInterpolateSmoothlyBetweenSamples() {
        let a = TripFrame(relativeTime: 0, speed: 20, accel: -2,
                          gForce: 0.2, lateralG: 0, longitudinalG: -0.2)
        let b = TripFrame(relativeTime: 1, speed: 40, accel: 2,
                          gForce: 0.4, lateralG: 0.4, longitudinalG: 0)

        let middle = TripFrame.interpolated(from: a, to: b, at: 0.5)

        #expect(middle.relativeTime == 0.5)
        #expect(middle.speed == 30)
        #expect(middle.accel == 0)
        #expect(middle.lateralG == 0.2)
        #expect(middle.longitudinalG == -0.1)
        #expect(abs(middle.gForce - hypot(0.2, -0.1)) < 0.000_001)
    }

    @Test func sparseGPSSpeedDoesNotCreateAccelerationSpikes() {
        var trajectory: [TrajectoryPoint] = []
        for index in 0...300 {
            let time = Double(index) / 100
            let reportedSpeed = 10 - floor(time)
            trajectory.append(TrajectoryPoint(
                ts: 2_000 + time,
                speed: reportedSpeed,
                low_conf: false,
                ax: -1,
                ay: 0,
                az: 0
            ))
        }

        let frames = TripFrameProcessor().process(makeTrip(trajectory: trajectory))
        let interior = frames.filter { $0.relativeTime > 0.1 && $0.relativeTime < 2.9 }

        #expect(interior.allSatisfy { $0.accel.isFinite })
        #expect(interior.map { abs($0.accel) }.max() ?? 0 < 2)
        #expect(interior.map(\.accel).reduce(0, +) / Double(interior.count) < -0.8)
    }

    @Test func longitudinalSignMatchesGPSAcceleration() {
        var trajectory: [TrajectoryPoint] = []
        var speed = 10.0
        let sampleRate = 50.0
        for index in 0...500 {
            let time = Double(index) / sampleRate
            let acceleration = sin(time * 1.7)
            speed += acceleration / sampleRate
            trajectory.append(TrajectoryPoint(
                ts: 3_000 + time,
                speed: speed,
                low_conf: false,
                ax: -acceleration, // 模拟设备安装方向与车辆正方向相反
                ay: acceleration * 0.08,
                az: 0
            ))
        }

        let frames = TripFrameProcessor().process(makeTrip(trajectory: trajectory))
        let usable = frames.filter { abs($0.accel) > 0.2 }
        let matchingSigns = usable.filter { $0.accel * $0.longitudinalG > 0 }

        #expect(usable.count > 30)
        #expect(Double(matchingSigns.count) / Double(usable.count) > 0.9)
    }

    @Test func dynamicCalibrationRemovesMidTripDeviceReorientation() {
        var trajectory: [TrajectoryPoint] = []
        for index in 0...200 {
            let time = Double(index) / 10
            let isMoving = time >= 5 && time < 15
            let wasReoriented = time >= 10
            trajectory.append(TrajectoryPoint(
                ts: 4_000 + time,
                speed: isMoving ? 5 : 0,
                low_conf: false,
                ax: wasReoriented ? 5 : 0,
                ay: wasReoriented ? -6 : 0,
                az: wasReoriented ? -17 : 0
            ))
        }

        let frames = TripFrameProcessor().process(makeTrip(trajectory: trajectory))
        let afterReorientation = frames.filter {
            $0.relativeTime >= 11 && $0.relativeTime <= 14
        }

        #expect(!afterReorientation.isEmpty)
        #expect(afterReorientation.map(\.gForce).max() ?? 1 < 0.15)
    }

    @Test @MainActor func chartScaleUsesExactTrajectoryDuration() {
        let frames = [
            TripFrame(relativeTime: 0, speed: 0, accel: 0,
                      gForce: 0, lateralG: 0, longitudinalG: 0),
            TripFrame(relativeTime: 4_229.5, speed: 0, accel: 0,
                      gForce: 0, lateralG: 0, longitudinalG: 0)
        ]
        let chart = ChartsView(
            frames: frames,
            trip: makeTrip(trajectory: []),
            selectedTime: nil,
            onScrub: { _ in }
        )

        #expect(chart.totalDuration == 4_229.5)
        #expect(chart.timeAxisValues.last == 4_229.5)
        #expect(chart.axisTimeLabel(4_229.5) == "70:30")
    }

    @Test @MainActor func longTripChartSamplingAlwaysIncludesTail() {
        let frames = (0...6_005).map { second in
            TripFrame(relativeTime: Double(second), speed: Double(second % 60),
                      accel: 0, gForce: 0.1, lateralG: 0.1,
                      longitudinalG: 0)
        }

        let sampled = ChartsView.downsample(frames)

        #expect(sampled.count <= 802)
        #expect(sampled.first?.relativeTime == 0)
        #expect(sampled.last?.relativeTime == 6_005)
        #expect(sampled.contains { $0.relativeTime > 5_400 })
    }

    @Test func exportedGMeterRingsRemainVisible() {
        var style = HUDStyle.default
        style.speedo.show = false
        style.accelBar.show = false
        style.timer.show = false
        style.accelGraph.show = false
        let frame = TripFrame(relativeTime: 0, speed: 0, accel: 0,
                              gForce: 0, lateralG: 0, longitudinalG: 0)
        let renderer = HUDRenderer(width: 960, height: 540, fps: 30, style: style)
        guard let image = renderer.renderFrame(frame: frame),
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            Issue.record("无法读取 G 圆盘验证帧")
            return
        }
        let rowBytes = image.bytesPerRow
        func alpha(x: Int, y: Int) -> UInt8 {
            bytes[y * rowBytes + x * 4 + 3]
        }
        let centerX = Int(style.gMeter.positionX * 960)
        let centerY = Int(style.gMeter.positionY * 540)
        let radius = Int(540 * 0.15 * style.gMeter.scale)

        #expect(alpha(x: centerX, y: centerY - radius) > 150)
        #expect(alpha(x: centerX, y: centerY - radius * 2 / 3) > 80)
        #expect(alpha(x: centerX, y: centerY - radius / 3) > 60)
    }

    @Test func speedometerGapIsAtTheBottom() {
        var style = HUDStyle.default
        style.gMeter.show = false
        style.accelBar.show = false
        style.gLabel.show = false
        style.timer.show = false
        style.accelGraph.show = false
        let frame = TripFrame(relativeTime: 0, speed: 0, accel: 0,
                              gForce: 0, lateralG: 0, longitudinalG: 0)
        let renderer = HUDRenderer(width: 960, height: 540, fps: 30, style: style)
        guard let image = renderer.renderFrame(frame: frame),
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            Issue.record("无法读取速度表验证帧")
            return
        }
        let rowBytes = image.bytesPerRow
        func alpha(x: Int, y: Int) -> UInt8 {
            bytes[y * rowBytes + x * 4 + 3]
        }
        let centerX = Int(style.speedo.positionX * 960)
        let centerY = Int(style.speedo.positionY * 540)
        let radius = Int(540 * 0.18 * style.speedo.scale * 0.78)

        #expect(alpha(x: centerX, y: centerY - radius) > 20)
        #expect(alpha(x: centerX, y: centerY + radius) == 0)
    }

    @Test func speedometerProgressIsOneContinuousArc() {
        var style = HUDStyle.default
        style.gMeter.show = false
        style.accelBar.show = false
        style.gLabel.show = false
        style.timer.show = false
        style.accelGraph.show = false
        let frame = TripFrame(relativeTime: 0, speed: 40, accel: 0,
                              gForce: 0, lateralG: 0, longitudinalG: 0)
        let renderer = HUDRenderer(width: 960, height: 540, fps: 30, style: style)
        guard let image = renderer.renderFrame(frame: frame),
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            Issue.record("无法读取速度弧验证帧")
            return
        }
        let centerX = Int(style.speedo.positionX * 960)
        let centerY = Int(style.speedo.positionY * 540)
        let radius = Int(540 * 0.18 * style.speedo.scale * 0.78)
        let offset = centerY * image.bytesPerRow + (centerX - radius) * 4
        let blue = bytes[offset]
        let red = bytes[offset + 2]

        // 40/120 恰好覆盖左侧整段；中点必须是蓝色进度，而不是灰色轨道。
        #expect(Int(blue) > Int(red) + 20)
    }

    @Test(arguments: HUDVideoCodec.allCases)
    func exportedVideoKeepsTransparentAndVisiblePixels(
        codec: HUDVideoCodec
    ) async throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripHUD-test-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let metadata = Metadata(
            start_time: "2026-04-11T15:58:21.826971",
            distance_km: "0.01", duration_min: 1,
            avg_speed_kmh: "36.0", event_count: 0)
        let trajectory = [
            TrajectoryPoint(ts: 1_000, speed: 10, low_conf: false,
                            ax: 0, ay: 0, az: 9.8),
            TrajectoryPoint(ts: 1_001, speed: 10, low_conf: false,
                            ax: 0.2, ay: 0.1, az: 9.8)
        ]
        let trip = TripJSON(trip_id: "export-test", metadata: metadata,
                            trajectory: trajectory, events: [])
        let frames = [
            TripFrame(relativeTime: 0, speed: 36, accel: 0,
                      gForce: 0.1, lateralG: 0.05, longitudinalG: 0.08),
            TripFrame(relativeTime: 1, speed: 40, accel: 1,
                      gForce: 0.2, lateralG: 0.1, longitudinalG: 0.15)
        ]
        var style = HUDStyle.default
        style.accelGraph.show = false
        let renderer = HUDRenderer(width: 320, height: 180, fps: 10,
                                   style: style, codec: codec)

        let result = await withCheckedContinuation { continuation in
            renderer.exportVideo(
                frames: frames, trip: trip, outputURL: outputURL,
                progress: { _ in },
                completion: { success, cancelled in
                    continuation.resume(returning: (success, cancelled))
                })
        }
        #expect(result.0)
        #expect(!result.1)

        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        guard let track = tracks.first else { return }

        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        reader.add(trackOutput)
        #expect(reader.startReading())
        guard let sample = trackOutput.copyNextSampleBuffer(),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else {
            Issue.record("无法解码导出视频的首帧")
            return
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            Issue.record("解码后的首帧没有像素数据")
            return
        }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let pixelWidth = CVPixelBufferGetWidth(pixelBuffer)
        let pixelHeight = CVPixelBufferGetHeight(pixelBuffer)
        var minAlpha: UInt8 = 255
        var maxAlpha: UInt8 = 0
        for y in 0..<pixelHeight {
            for x in 0..<pixelWidth {
                let alpha = bytes[y * rowBytes + x * 4 + 3]
                minAlpha = min(minAlpha, alpha)
                maxAlpha = max(maxAlpha, alpha)
            }
        }
        #expect(minAlpha == 0)
        #expect(maxAlpha > 0)
    }

    @Test func zeroDurationExportFailsWithoutLeavingAFile() async {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripHUD-empty-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let metadata = Metadata(
            start_time: "2026-04-11T15:58:21",
            distance_km: "0", duration_min: 0,
            avg_speed_kmh: "0", event_count: 0)
        let point = TrajectoryPoint(ts: 1_000, speed: 0, low_conf: false,
                                    ax: nil, ay: nil, az: nil)
        let trip = TripJSON(trip_id: "empty", metadata: metadata,
                            trajectory: [point], events: [])
        let frame = TripFrame(relativeTime: 0, speed: 0, accel: 0,
                              gForce: 0, lateralG: 0, longitudinalG: 0)
        let renderer = HUDRenderer(width: 320, height: 180, fps: 10)

        let result = await withCheckedContinuation { continuation in
            renderer.exportVideo(
                frames: [frame], trip: trip, outputURL: outputURL,
                progress: { _ in },
                completion: { success, cancelled in
                    continuation.resume(returning: (success, cancelled))
                })
        }
        #expect(!result.0)
        #expect(!result.1)
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
    }

    private func makeTrip(trajectory: [TrajectoryPoint]) -> TripJSON {
        let metadata = Metadata(
            start_time: "2026-08-03T13:19:57",
            distance_km: "1", duration_min: 1,
            avg_speed_kmh: "36", event_count: 0
        )
        return TripJSON(
            trip_id: "processor-test",
            metadata: metadata,
            trajectory: trajectory,
            events: []
        )
    }

}
