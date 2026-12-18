import WallpaperCore

// Keep the original raw values stable for settings saved by earlier versions.
@MainActor extension MultiScreenSyncMode {
    var title: String {
        switch self {
        case .independent: localized("Independent")
        case .linkedAdvance: localized("Linked Advance")
        case .sharedClip: localized("Shared Clip")
        }
    }
}

@MainActor extension Sizing {
    var title: String {
        switch self {
        case .fill: localized("Fill")
        case .fit: localized("Fit")
        case .stretch: localized("Stretch")
        }
    }
}

@MainActor extension PauseReason {
    var title: String {
        switch self {
        case .user: localized("Paused")
        case .sleep: localized("Display asleep")
        case .locked: localized("Screen locked")
        case .session: localized("Session inactive")
        case .covered: localized("Desktop covered")
        case .battery: localized("On battery")
        case .power: localized("Low Power Mode")
        case .thermal: localized("Overheating")
        }
    }
}

@MainActor extension EconomyPreset {
    var title: String {
        switch self {
        case .saver: localized("Saver")
        case .balanced: localized("Balanced")
        case .sharp: localized("Sharp")
        }
    }
}

@MainActor extension PlaybackGrade {
    var title: String {
        switch self {
        case .direct: localized("Efficient playback")
        case .recommendProxy: localized("Economy copy recommended")
        case .softwareWarning: localized("Software decoding · Try a copy")
        }
    }
}
