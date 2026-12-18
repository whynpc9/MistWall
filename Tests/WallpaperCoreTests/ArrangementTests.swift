import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

private func panel(_ id: String, hardware: String? = nil, x: Int = 0) -> Monitor {
    Monitor(id: id, name: "Identical display", frame: CGRect(x: x, y: 0, width: 1920, height: 1080),
            pixels: CGSize(width: 1920, height: 1080), builtIn: false, hardwareID: hardware)
}

@Test func fiveScreenMapMatchesMacCoordinates() {
    let real = [
        CGRect(x: 0, y: 0, width: 1728, height: 1117),
        CGRect(x: -3840, y: -1043, width: 1920, height: 1080),
        CGRect(x: -3840, y: 37, width: 1920, height: 1080),
        CGRect(x: -1920, y: 37, width: 1920, height: 1080),
        CGRect(x: -5760, y: 37, width: 1920, height: 1080)
    ]
    let area = CGRect(x: 0, y: 0, width: 644, height: 196)
    let layout = ScreenLayout(displays: real, in: area.size)
    let frames = layout.frames
    #expect(frames.count == 5)
    #expect(frames[4].maxX < frames[2].minX && frames[2].maxX < frames[3].minX && frames[3].maxX < frames[0].minX)
    #expect(frames[1].minX == frames[2].minX && frames[1].minY > frames[2].maxY)
    #expect(frames[4].minY == frames[0].minY)
    for (index, frame) in frames.enumerated() {
        #expect(area.contains(frame))
        #expect(layout.target(at: CGPoint(x: frame.midX, y: frame.midY)) == index)
    }
    #expect(layout.target(at: .zero) == nil)
    #expect(layout.target(at: CGPoint(x: frames[0].midX, y: frames[1].midY)) == nil)
}

@Test func portraitAndAboveMainAreNotInverted() {
    let plan = ScreenLayout(displays: [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                       CGRect(x: 300, y: 1080, width: 1080, height: 1920)],
                            in: CGSize(width: 500, height: 200))
    #expect(plan.frames[1].maxY < plan.frames[0].minY)
    #expect(plan.frames[1].width < plan.frames[1].height)
    #expect(ScreenLayout(displays: [], in: .zero).frames.isEmpty)
}

@Test func legacyAssignmentsSurviveReorderAndChangedConnectorUUIDs() throws {
    let legacy = Data(#"{"assignments":{"A":{"source":{"sample":{}},"paused":true,"useProxy":false,"sizing":"适应"}},"allPaused":false,"pauseWhenCovered":true,"pauseOnLowPower":true}"#.utf8)
    var settings = try JSONDecoder().decode(Settings.self, from: legacy)
    let screens = [panel("A", hardware: "dell1"), panel("B", hardware: "dell2"), panel("C", hardware: "dell3"), panel("D")]
    #expect(settings.bind(screens).map(\.id) == ["A","B","C","D"])
    #expect(settings.bind([]).isEmpty)
    var reloaded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    let reconnected = [panel("D"), panel("B", hardware: "dell3"), panel("Z", hardware: "dell1"), panel("C", hardware: "dell2")]
    let ids = reloaded.bind(reconnected).map(\.id)
    #expect(ids == ["D","C","A","B"])
    #expect(reloaded.assignments[ids[2]]?.paused == true)
    #expect(reloaded.assignments[ids[2]]?.sizing == .fit)
}

@Test func duplicateSerialAndReusedUUIDDoNotCollapseSlots() {
    var settings = Settings()
    let first = settings.bind([panel("A", hardware: "1"), panel("B", hardware: "1")])
    #expect(first.map(\.id) == ["A","B"])
    #expect(settings.bind([panel("B", hardware: "1")]).first?.id == "B")
    #expect(settings.bind([panel("A", hardware: "1")]).first?.id == "A")
    #expect(settings.screenKeys == nil)
    settings = Settings()
    _ = settings.bind([panel("A", hardware: "1")])
    #expect(settings.bind([panel("A", hardware: "2")]).first?.id != "A")
    let moved = settings.bind([panel("A", hardware: "2"), panel("C", hardware: "1")])
    #expect(moved[0].id != moved[1].id)
    #expect(moved[1].id == "A")
}

@Test func transferMovesVideoAndCacheButNotDisplayPolicy() {
    let cached = UUID()
    let source = Assignment(source: .sample, sizing: .fit, paused: true, proxy: cached, useProxy: true)
    let destination = Assignment(source: .file(URL(filePath: "/example.mov")), sizing: .stretch)
    let moved = source.placed(on: destination)
    #expect(moved.proxy == cached && moved.useProxy && moved.source == .sample)
    #expect(moved.sizing == .stretch && !moved.paused)
    #expect(source.placed(on: nil).sizing == .fill)
    #expect(moved.placed(on: source) == source)
}

@Test func seriallessMonitorCanReturnOnAnotherPort() throws {
    var config = Settings()
    let id = try #require(Monitor.hardwareKey(vendor: 123, model: 45, serial: 0))
    _ = config.bind([panel("first-port", hardware: id)])
    _ = config.bind([])
    let attached = config.bind([panel("second-port", hardware: id)])
    #expect(attached.first?.id == "first-port")
    let duplicates = config.bind([panel("first-port", hardware: id), panel("other", hardware: id)])
    #expect(duplicates.map(\.id) == ["first-port", "other"])
    #expect(config.bind([panel("other", hardware: id)]).first?.id == "other")
}
