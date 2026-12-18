import Foundation

public enum Sizing: String, Codable, Sendable, CaseIterable {
    case fill = "填满", fit = "适应", stretch = "拉伸"
}

public enum PauseReason: String, Sendable {
    case user = "已暂停"
    case sleep = "屏幕休眠"
    case locked = "已锁屏"
    case session = "会话未激活"
    case covered = "桌面被遮挡"
    case battery = "电池供电"
    case power = "低电量模式"
    case thermal = "设备过热"
}

public struct PlaybackPolicy: Equatable, Sendable {
    public var allPaused = false
    public var pauseWhenCovered = true
    public var pauseOnLowPower = true
    public var pauseOnBattery = false
    public var sleeping = false
    public var locked = false
    public var inactive = false
    public var onBattery = false
    public var lowPower = false
    public var overheating = false

    public init() {}

    public func reason(paused: Bool, visible: Bool) -> PauseReason? {
        if allPaused || paused { return .user }
        if sleeping { return .sleep }
        if locked { return .locked }
        if inactive { return .session }
        if overheating { return .thermal }
        if onBattery && pauseOnBattery { return .battery }
        if lowPower && pauseOnLowPower { return .power }
        if !visible && pauseWhenCovered { return .covered }
        return nil
    }
}
