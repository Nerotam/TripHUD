import Foundation
import AppKit

struct GMeterStyle {
    var show: Bool = true
    var positionX: Double = 0.17
    var positionY: Double = 0.54
    var scale: Double = 1.0
    var ringColor: NSColor = .white
    var ringAlpha: Double = 0.85
    var dotColor: NSColor = NSColor(red: 0.15, green: 1.0, blue: 0.38, alpha: 1)
    var dotSize: Double = 1.0
    var backgroundAlpha: Double = 0.0
    var maxG: Double = 1.5
    var showComfortZone: Bool = true
    var comfortZoneG: Double = 0.3
    var comfortZoneColor: NSColor = NSColor(red: 0.15, green: 1.0, blue: 0.38, alpha: 1)
    var comfortZoneAlpha: Double = 0.18
    var showValue: Bool = true
    var valueColor: NSColor = .white
    var valueSize: Double = 1.0
}

struct SpeedoStyle {
    var show: Bool = true
    var positionX: Double = 0.83
    var positionY: Double = 0.27
    var scale: Double = 1.0
    var arcColor: NSColor = NSColor(red: 0.2, green: 0.5, blue: 1.0, alpha: 1)
    var trackColor: NSColor = .white
    var trackAlpha: Double = 0.35
    var numberColor: NSColor = NSColor(red: 0.2, green: 0.5, blue: 1.0, alpha: 1)
    var unitColor: NSColor = .white
    var maxSpeed: Double = 120
    var cornerRatio: Double = 0.35
    var numberOffsetX: Double = -0.3
    var unitOffsetX: Double = 0.3
    var strokeWidthRatio: Double = 0.25
}

struct AccelBarStyle {
    var show: Bool = true
    var positionX: Double = 0.81
    var positionY: Double = 0.66
    var scale: Double = 1.0
    var lateralColor: NSColor = NSColor(red: 0.2, green: 0.5, blue: 1.0, alpha: 1)
    var longitudinalColor: NSColor = NSColor(red: 0.2, green: 0.5, blue: 1.0, alpha: 1)
    var trackColor: NSColor = .white
    var trackAlpha: Double = 0.35
    var maxG: Double = 1.0
    var barGap: Double = 1.0
}

struct GLabelStyle {
    var show: Bool = false
    var positionX: Double = 0.12
    var positionY: Double = 0.92
    var fontSize: Double = 1.0
    var color: NSColor = .white
    var alpha: Double = 0.9
}

enum TimerDisplayMode: String, CaseIterable {
    case elapsed
    case recording
}

struct TimerStyle {
    var show: Bool = true
    var displayMode: TimerDisplayMode = .recording
    var positionX: Double = 0.5
    var positionY: Double = 0.92
    var fontSize: Double = 1.0
    var color: NSColor = .white
    var alpha: Double = 0.9
}

struct AccelGraphStyle {
    var show: Bool = true
    var positionX: Double = 0.47
    var positionY: Double = 0.68
    var width: Double = 0.28
    var height: Double = 0.16
    var backgroundAlpha: Double = 0.45
    var lateralColor: NSColor = NSColor(red: 0.2, green: 0.9, blue: 0.4, alpha: 1)
    var longitudinalColor: NSColor = NSColor(red: 0.9, green: 0.3, blue: 0.3, alpha: 1)
    var lineWidth: Double = 2.0
    var maxG: Double = 3.0
    var historySeconds: Double = 4.0
}

struct HUDStyle {
    var gMeter: GMeterStyle = GMeterStyle()
    var speedo: SpeedoStyle = SpeedoStyle()
    var accelBar: AccelBarStyle = AccelBarStyle()
    var gLabel: GLabelStyle = GLabelStyle()
    var timer: TimerStyle = TimerStyle()
    var accelGraph: AccelGraphStyle = AccelGraphStyle()

    static let `default` = HUDStyle()
}
